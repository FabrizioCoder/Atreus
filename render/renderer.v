module render

import time

// Fonts are embedded in the binaries: the cards look the same on every machine (#15).
const font_files = [
	$embed_file('fonts/SpaceGrotesk-Bold.ttf'),
	$embed_file('fonts/SpaceGrotesk-Medium.ttf'),
	$embed_file('fonts/SpaceGrotesk-Regular.ttf'),
	$embed_file('fonts/JetBrainsMono-Bold.ttf'),
	$embed_file('fonts/JetBrainsMono-Medium.ttf'),
]

// Fonts measures text with the same faces resvg draws with.
pub struct Fonts {
pub:
	sans_bold    Face
	sans_medium  Face
	sans_regular Face
	mono_bold    Face
	mono_medium  Face
}

// face picks the measured face for a style.
pub fn (f &Fonts) face(st TextStyle) &Face {
	if st.family == mono {
		return if st.weight >= 600 { &f.mono_bold } else { &f.mono_medium }
	}
	return match true {
		st.weight >= 600 { &f.sans_bold }
		st.weight >= 500 { &f.sans_medium }
		else { &f.sans_regular }
	}
}

// fit cuts `s` with an ellipsis so that, drawn in `st`, it is at most `max` px wide.
pub fn (f &Fonts) fit(s string, st TextStyle, max f64) string {
	body := if st.upper { s.to_upper() } else { s }
	return f.face(st).fit(body, st.size, st.tracking, max)
}

pub fn (f &Fonts) width(s string, st TextStyle) f64 {
	body := if st.upper { s.to_upper() } else { s }
	return f.face(st).width(body, st.size, st.tracking)
}

// Renderer turns SVG into PNG. One per process: it is safe to use from several threads, since
// resvg only reads the options while parsing.
@[heap]
pub struct Renderer {
pub:
	fonts Fonts
	// scale renders above 1200 px wide so text stays sharp when Discord scales it down.
	scale f64 = 1.0
mut:
	opt &C.resvg_options = unsafe { nil }
}

@[params]
pub struct RendererOptions {
pub:
	scale f64 = 1.0
}

pub fn new_renderer(o RendererOptions) !&Renderer {
	opt := C.resvg_options_create()
	for f in font_files {
		C.resvg_options_load_font_data(opt, &char(f.data()), uint(f.len))
	}
	C.resvg_options_set_font_family(opt, c'Space Grotesk')
	C.resvg_options_set_sans_serif_family(opt, c'Space Grotesk')
	C.resvg_options_set_monospace_family(opt, c'JetBrains Mono')
	C.resvg_options_set_languages(opt, c'en,es')
	return &Renderer{
		opt:   opt
		scale: o.scale
		fonts: Fonts{
			sans_bold:    parse_face(font_files[0].to_bytes(), sans, 700)!
			sans_medium:  parse_face(font_files[1].to_bytes(), sans, 500)!
			sans_regular: parse_face(font_files[2].to_bytes(), sans, 400)!
			mono_bold:    parse_face(font_files[3].to_bytes(), mono, 700)!
			mono_medium:  parse_face(font_files[4].to_bytes(), mono, 500)!
		}
	}
}

// Image is a rendered card.
pub struct Image {
pub:
	png     []u8
	width   int
	height  int
	elapsed time.Duration
}

pub fn (r &Renderer) png(svg string) !Image {
	start := time.now()
	px, w, h := rasterize(r.opt, svg, r.scale)!
	data := encode_png(px, w, h)!
	return Image{
		png:     data
		width:   w
		height:  h
		elapsed: time.since(start)
	}
}

pub fn (mut r Renderer) free() {
	if r.opt != unsafe { nil } {
		C.resvg_options_destroy(r.opt)
		r.opt = unsafe { nil }
	}
}
