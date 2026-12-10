module render

import strings

// Svg builds an SVG document. Every text it receives is escaped, so user data (Riot IDs, server
// names) cannot inject markup.
pub struct Svg {
pub:
	w int
	h int
pub mut:
	// The smallest sizes drawn, so tests can hold every card to min_mono and min_text.
	smallest_mono f64 = 1000
	smallest_sans f64 = 1000
mut:
	b    strings.Builder = strings.new_builder(8192)
	defs strings.Builder = strings.new_builder(1024)
	ids  int
}

pub fn new_svg(w int, h int) Svg {
	return Svg{
		w: w
		h: h
	}
}

// esc escapes text for XML content and attribute values.
pub fn esc(s string) string {
	mut b := strings.new_builder(s.len + 8)
	for r in s.runes() {
		match r {
			`&` { b.write_string('&amp;') }
			`<` { b.write_string('&lt;') }
			`>` { b.write_string('&gt;') }
			`"` { b.write_string('&quot;') }
			`'` { b.write_string('&apos;') }
			else {
				// XML 1.0 forbids most control characters; drop them.
				if r < 0x20 && r !in [`\t`, `\n`, `\r`] {
					continue
				}
				b.write_string(r.str())
			}
		}
	}
	return b.str()
}

fn num(v f64) string {
	r := f64(int(v * 100.0)) / 100.0
	if r == f64(int(r)) {
		return int(r).str()
	}
	return r.str()
}

// id returns a fresh id for defs (gradients, clip paths).
pub fn (mut s Svg) id(prefix string) string {
	s.ids++
	return '${prefix}${s.ids}'
}

pub fn (mut s Svg) def(markup string) {
	s.defs.write_string(markup)
}

pub fn (mut s Svg) raw(markup string) {
	s.b.write_string(markup)
}

@[params]
pub struct Paint {
pub:
	fill         string = 'none'
	stroke       string
	stroke_width f64 = 1
	opacity      f64 = 1
	rx           f64
	extra        string // more attributes, already escaped
}

fn (p Paint) attrs() string {
	mut a := ' fill="${p.fill}"'
	if p.stroke != '' {
		a += ' stroke="${p.stroke}" stroke-width="${num(p.stroke_width)}"'
	}
	if p.opacity < 1 {
		a += ' opacity="${num(p.opacity)}"'
	}
	if p.extra != '' {
		a += ' ' + p.extra
	}
	return a
}

pub fn (mut s Svg) rect(x f64, y f64, w f64, h f64, p Paint) {
	rx := if p.rx > 0 { ' rx="${num(p.rx)}"' } else { '' }
	s.b.write_string('<rect x="${num(x)}" y="${num(y)}" width="${num(w)}" height="${num(h)}"${rx}${p.attrs()}/>')
}

pub fn (mut s Svg) line(x1 f64, y1 f64, x2 f64, y2 f64, color string, w f64) {
	s.b.write_string('<line x1="${num(x1)}" y1="${num(y1)}" x2="${num(x2)}" y2="${num(y2)}" stroke="${color}" stroke-width="${num(w)}"/>')
}

pub fn (mut s Svg) path(d string, p Paint) {
	s.b.write_string('<path d="${d}"${p.attrs()}/>')
}

pub enum Anchor {
	start
	middle
	end
}

@[params]
pub struct TextStyle {
pub:
	family   string = sans
	size     f64    = 24
	weight   int    = 400
	color    string = text_color
	anchor   Anchor = .start
	tracking f64 // extra em between characters
	upper    bool
}

// text writes one line at baseline `y`. Fit it first with Fonts.fit: SVG does not truncate.
pub fn (mut s Svg) text(x f64, y f64, content string, st TextStyle) {
	body := if st.upper { content.to_upper() } else { content }
	if st.family == mono {
		s.smallest_mono = if st.size < s.smallest_mono { st.size } else { s.smallest_mono }
	} else {
		s.smallest_sans = if st.size < s.smallest_sans { st.size } else { s.smallest_sans }
	}
	ls := if st.tracking != 0 { ' letter-spacing="${num(st.tracking * st.size)}"' } else { '' }
	anchor := match st.anchor {
		.start { '' }
		.middle { ' text-anchor="middle"' }
		.end { ' text-anchor="end"' }
	}
	s.b.write_string('<text x="${num(x)}" y="${num(y)}" font-family="${st.family}" font-size="${num(st.size)}" font-weight="${st.weight}" fill="${st.color}"${ls}${anchor} xml:space="preserve">${esc(body)}</text>')
}

// image places a local file or data URI. Cards never point at the network: resvg would not
// fetch it, and images come from the local Data Dragon store (#20).
pub fn (mut s Svg) image(x f64, y f64, w f64, h f64, href string, extra string) {
	s.b.write_string('<image x="${num(x)}" y="${num(y)}" width="${num(w)}" height="${num(h)}" href="${esc(href)}" preserveAspectRatio="xMidYMid slice" ${extra}/>')
}

pub fn (s &Svg) str() string {
	mut d := s.defs
	mut b := s.b
	return '<svg xmlns="http://www.w3.org/2000/svg" width="${s.w}" height="${s.h}" viewBox="0 0 ${s.w} ${s.h}"><defs>${d.bytestr()}</defs>${b.bytestr()}</svg>'
}
