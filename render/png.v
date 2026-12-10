module render

import encoding.binary
import hash.crc32

// PNGs are encoded here instead of with stb_image_write: zlib at level 3 with the Up filter is
// about 5 times faster on cards (17 ms against 86 ms for 1200 × 675) and the files are smaller.
// zlib is in every Debian image; building needs its headers (zlib1g-dev).
#flag -lz
#include <zlib.h>

fn C.compressBound(n u64) u64
fn C.compress2(dst &u8, dst_len &u64, src &u8, src_len u64, level int) int

const png_level = 3

fn zlib_compress(raw []u8) ![]u8 {
	mut n := C.compressBound(u64(raw.len))
	mut out := []u8{len: int(n)}
	code := C.compress2(out.data, &n, raw.data, u64(raw.len), png_level)
	if code != 0 {
		return error('png: zlib error ${code}')
	}
	return out[..int(n)]
}

fn png_chunk(mut out []u8, kind string, data []u8) {
	mut word := []u8{len: 4}
	binary.big_endian_put_u32(mut word, u32(data.len))
	out << word
	start := out.len
	out << kind.bytes()
	out << data
	binary.big_endian_put_u32(mut word, crc32.sum(out[start..]))
	out << word
}

// encode_png writes 8-bit RGBA pixels as a PNG.
fn encode_png(px []u8, w int, h int) ![]u8 {
	stride := w * 4
	if px.len != stride * h {
		return error('png: ${px.len} bytes for ${w}x${h}')
	}
	// Each row starts with its filter: Up (2), the difference with the row above, which turns
	// the cards' flat areas into zeros.
	mut raw := []u8{len: (stride + 1) * h}
	for y in 0 .. h {
		at := y * (stride + 1)
		raw[at] = 2
		row := y * stride
		if y == 0 {
			for i in 0 .. stride {
				raw[at + 1 + i] = px[i]
			}
			continue
		}
		for i in 0 .. stride {
			raw[at + 1 + i] = px[row + i] - px[row - stride + i]
		}
	}
	mut out := [u8(0x89), `P`, `N`, `G`, `\r`, `\n`, 0x1a, `\n`]
	mut ihdr := []u8{len: 13}
	binary.big_endian_put_u32(mut ihdr, u32(w))
	binary.big_endian_put_u32(mut ihdr[4..], u32(h))
	ihdr[8] = 8 // bits per channel
	ihdr[9] = 6 // RGBA
	png_chunk(mut out, 'IHDR', ihdr)
	png_chunk(mut out, 'IDAT', zlib_compress(raw)!)
	png_chunk(mut out, 'IEND', [])
	return out
}

// png_size reads the width and height of a PNG from its header.
pub fn png_size(data []u8) (int, int) {
	if data.len < 24 || data[12..16].bytestr() != 'IHDR' {
		return 0, 0
	}
	return int(binary.big_endian_u32_at(data, 16)), int(binary.big_endian_u32_at(data, 20))
}
