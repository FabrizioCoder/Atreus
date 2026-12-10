module render

import encoding.binary

// Face is the part of a TrueType font that layout needs: how wide each character is. Kerning is
// ignored, so widths are a little generous, which is the safe side for truncation.
pub struct Face {
pub:
	family string
	weight int
mut:
	units    f64
	advances []u16        // by glyph id
	glyphs   map[rune]u16 // character -> glyph id
	fallback u16          // advance of a missing character
}

fn be16(b []u8, at int) u16 {
	return binary.big_endian_u16_at(b, at)
}

fn be32(b []u8, at int) u32 {
	return binary.big_endian_u32_at(b, at)
}

// parse_face reads the head, hhea, hmtx and cmap tables of a TrueType font.
pub fn parse_face(data []u8, family string, weight int) !Face {
	if data.len < 12 {
		return error('font too short')
	}
	mut tables := map[string]int{}
	count := int(be16(data, 4))
	for i in 0 .. count {
		rec := 12 + 16 * i
		if rec + 16 > data.len {
			return error('font table directory is cut short')
		}
		tables[data[rec..rec + 4].bytestr()] = int(be32(data, rec + 8))
	}
	for t in ['head', 'hhea', 'hmtx', 'cmap'] {
		if t !in tables {
			return error('font has no ${t} table')
		}
	}
	mut f := Face{
		family: family
		weight: weight
		units:  f64(be16(data, tables['head'] + 18))
	}
	metrics := int(be16(data, tables['hhea'] + 34))
	hmtx := tables['hmtx']
	for i in 0 .. metrics {
		f.advances << be16(data, hmtx + 4 * i)
	}
	f.read_cmap(data, tables['cmap'])!
	f.fallback = f.advance_of(`?`)
	return f
}

fn (mut f Face) read_cmap(data []u8, at int) ! {
	n := int(be16(data, at + 2))
	mut best := -1
	mut best_format := 0
	for i in 0 .. n {
		rec := at + 4 + 8 * i
		platform := be16(data, rec)
		encoding := be16(data, rec + 2)
		offset := at + int(be32(data, rec + 4))
		format := int(be16(data, offset))
		unicode := platform == 0 || (platform == 3 && encoding in [u16(1), 10])
		if unicode && (format == 12 || (format == 4 && best_format != 12)) {
			best = offset
			best_format = format
		}
	}
	if best < 0 {
		return error('font has no Unicode cmap')
	}
	if best_format == 12 {
		groups := int(be32(data, best + 12))
		for g in 0 .. groups {
			rec := best + 16 + 12 * g
			start := be32(data, rec)
			end := be32(data, rec + 4)
			glyph := be32(data, rec + 8)
			if end - start > 0x10000 {
				continue
			}
			for c in start .. end + 1 {
				f.glyphs[rune(c)] = u16(glyph + c - start)
			}
		}
		return
	}
	segs := int(be16(data, best + 6)) / 2
	ends := best + 14
	starts := ends + 2 * segs + 2
	deltas := starts + 2 * segs
	ranges := deltas + 2 * segs
	for s in 0 .. segs {
		end := be16(data, ends + 2 * s)
		start := be16(data, starts + 2 * s)
		delta := be16(data, deltas + 2 * s)
		range_off := be16(data, ranges + 2 * s)
		if start == 0xFFFF {
			continue
		}
		for c in u32(start) .. u32(end) + 1 {
			mut glyph := u16(0)
			if range_off == 0 {
				glyph = u16((c + delta) & 0xFFFF)
			} else {
				at_glyph := ranges + 2 * s + int(range_off) + 2 * int(c - start)
				if at_glyph + 2 > data.len {
					continue
				}
				glyph = be16(data, at_glyph)
				if glyph != 0 {
					glyph = u16((u32(glyph) + delta) & 0xFFFF)
				}
			}
			if glyph != 0 {
				f.glyphs[rune(c)] = glyph
			}
		}
	}
}

fn (f &Face) advance_of(r rune) u16 {
	glyph := f.glyphs[r] or { return f.fallback }
	if f.advances.len == 0 {
		return 0
	}
	i := if int(glyph) < f.advances.len { int(glyph) } else { f.advances.len - 1 }
	return f.advances[i]
}

// has reports whether the font draws `r`; resvg falls back to another face for the rest.
pub fn (f &Face) has(r rune) bool {
	return r in f.glyphs
}

// width is how wide `text` is at `size` px with `tracking` extra em between characters.
pub fn (f &Face) width(text string, size f64, tracking f64) f64 {
	mut units := 0.0
	mut n := 0
	for r in text.runes() {
		units += f64(f.advance_of(r))
		n++
	}
	return units * size / f.units + tracking * size * f64(n)
}

// fit returns `text`, cut with an ellipsis when it is wider than `max` px.
pub fn (f &Face) fit(text string, size f64, tracking f64, max f64) string {
	if f.width(text, size, tracking) <= max {
		return text
	}
	runes := text.runes()
	ellipsis := '…'
	room := max - f.width(ellipsis, size, tracking)
	mut used := 0.0
	mut keep := 0
	for i, r in runes {
		w := f64(f.advance_of(r)) * size / f.units + tracking * size
		if used + w > room {
			break
		}
		used += w
		keep = i + 1
	}
	return runes[..keep].string().trim_right(' ') + ellipsis
}

// wrap breaks `text` into at most `lines` lines no wider than `max`; the last one is cut with an
// ellipsis when the text does not fit.
pub fn (f &Face) wrap(text string, size f64, max f64, lines int) []string {
	mut out := []string{}
	mut line := ''
	words := text.split(' ')
	for i, word in words {
		candidate := if line == '' { word } else { '${line} ${word}' }
		if f.width(candidate, size, 0) <= max {
			line = candidate
			continue
		}
		alone := line == '' // one word wider than a line: fit cuts it
		if alone {
			line = word
		}
		if out.len == lines - 1 {
			tail := words[i..].join(' ')
			rest := if alone { tail } else { '${line} ${tail}' }
			out << f.fit(rest, size, 0, max)
			return out
		}
		out << f.fit(line, size, 0, max)
		line = if alone { '' } else { word }
	}
	if line != '' {
		if out.len == lines {
			out[lines - 1] = f.fit(out[lines - 1] + ' ' + line, size, 0, max)
		} else {
			out << f.fit(line, size, 0, max)
		}
	}
	return out
}
