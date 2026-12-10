module render

// resvg is built by tools/bootstrap.sh into $ATREUS_RESVG (tools/env.sh sets it); ADR-003.
#flag -I $env('ATREUS_RESVG')/include
#flag $env('ATREUS_RESVG')/lib/libresvg.a
#flag -lpthread -ldl -lm
#include "resvg.h"

@[typedef]
struct C.resvg_options {}

@[typedef]
struct C.resvg_render_tree {}

@[typedef]
struct C.resvg_transform {
	a f32
	b f32
	c f32
	d f32
	e f32
	f f32
}

@[typedef]
struct C.resvg_size {
	width  f32
	height f32
}

fn C.resvg_options_create() &C.resvg_options
fn C.resvg_options_destroy(opt &C.resvg_options)
fn C.resvg_options_load_font_data(opt &C.resvg_options, data &char, len uint)
fn C.resvg_options_set_font_family(opt &C.resvg_options, family &char)
fn C.resvg_options_set_sans_serif_family(opt &C.resvg_options, family &char)
fn C.resvg_options_set_monospace_family(opt &C.resvg_options, family &char)
fn C.resvg_options_set_languages(opt &C.resvg_options, languages &char)
fn C.resvg_options_set_resources_dir(opt &C.resvg_options, path &char)
fn C.resvg_parse_tree_from_data(data &char, len uint, opt &C.resvg_options, tree &&C.resvg_render_tree) i32
fn C.resvg_get_image_size(tree &C.resvg_render_tree) C.resvg_size
fn C.resvg_transform_identity() C.resvg_transform
fn C.resvg_render(tree &C.resvg_render_tree, transform C.resvg_transform, width u32, height u32, pixmap &char)
fn C.resvg_tree_destroy(tree &C.resvg_render_tree)

fn resvg_error(code i32) string {
	return match code {
		1 { 'not UTF-8' }
		2 { 'file open failed' }
		3 { 'malformed gzip' }
		4 { 'too many elements' }
		5 { 'invalid size' }
		6 { 'parsing failed' }
		else { 'error ${code}' }
	}
}

// rasterize parses `svg` and returns its pixels as straight (not premultiplied) RGBA.
fn rasterize(opt &C.resvg_options, svg string, scale f64) !([]u8, int, int) {
	mut tree := &C.resvg_render_tree(unsafe { nil })
	code := C.resvg_parse_tree_from_data(&char(svg.str), uint(svg.len), opt, &tree)
	if code != 0 {
		return error('svg: ${resvg_error(code)}')
	}
	defer {
		C.resvg_tree_destroy(tree)
	}
	size := C.resvg_get_image_size(tree)
	w := int(f64(size.width) * scale + 0.5)
	h := int(f64(size.height) * scale + 0.5)
	if w <= 0 || h <= 0 || w > 4096 || h > 4096 {
		return error('svg: size ${w}x${h} out of range')
	}
	mut px := []u8{len: w * h * 4}
	mut t := C.resvg_transform_identity()
	t.a = f32(scale)
	t.d = f32(scale)
	C.resvg_render(tree, t, u32(w), u32(h), &char(px.data))
	// resvg draws premultiplied alpha; PNG stores it straight. Only the rounded corners and
	// anti-aliased edges are partly transparent.
	for i := 0; i < px.len; i += 4 {
		a := px[i + 3]
		if a != 0 && a != 255 {
			px[i] = u8(u32(px[i]) * 255 / a)
			px[i + 1] = u8(u32(px[i + 1]) * 255 / a)
			px[i + 2] = u8(u32(px[i + 2]) * 255 / a)
		}
	}
	return px, w, h
}
