module render

import encoding.base64
import os

pub const emblem_size = 600

// prepare_image is the static data sync's image hook (#20): it turns a downloaded image into
// the file the cards read. Rank emblems from CommunityDragon come as 1280 × 720 with the emblem
// in a small part of it: they are cropped to what is drawn and stored as a 600 px square.
// Anything else is stored as downloaded.
pub fn (r &Renderer) prepare_image(kind string, data []u8, dst string) ! {
	out := match kind {
		'emblem' { r.crop_emblem(data)! }
		else { data }
	}
	tmp := dst + '.tmp'
	os.write_file(tmp, out.bytestr())!
	os.rename(tmp, dst)!
}

// crop_emblem draws `data` at its own size, finds the box around every pixel that is not
// transparent, and draws that box, made square and centered, at emblem_size.
pub fn (r &Renderer) crop_emblem(data []u8) ![]u8 {
	w, h := png_size(data)
	if w <= 0 || h <= 0 {
		return error('emblem: not a PNG')
	}
	href := 'data:image/png;base64,' + base64.encode(data)
	full := '<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><image width="${w}" height="${h}" href="${href}"/></svg>'
	px, pw, ph := rasterize(r.opt, full, 1)!
	mut x0, mut y0, mut x1, mut y1 := pw, ph, -1, -1
	for y in 0 .. ph {
		for x in 0 .. pw {
			if px[(y * pw + x) * 4 + 3] > 8 {
				if x < x0 {
					x0 = x
				}
				if x > x1 {
					x1 = x
				}
				if y < y0 {
					y0 = y
				}
				if y > y1 {
					y1 = y
				}
			}
		}
	}
	if x1 < 0 {
		return error('emblem: the image is empty')
	}
	side := if x1 - x0 > y1 - y0 { x1 - x0 + 1 } else { y1 - y0 + 1 }
	cx := f64(x0 + x1 + 1) / 2
	cy := f64(y0 + y1 + 1) / 2
	view := '${num(cx - f64(side) / 2)} ${num(cy - f64(side) / 2)} ${side} ${side}'
	square := '<svg xmlns="http://www.w3.org/2000/svg" width="${emblem_size}" height="${emblem_size}" viewBox="${view}"><image width="${w}" height="${h}" href="${href}"/></svg>'
	out, ow, oh := rasterize(r.opt, square, 1)!
	return encode_png(out, ow, oh)!
}
