module render

// The /patchnotes card (#41), 1200 × 800: the patch number large in violet, a one-line headline
// and counts as pills, then three columns (buffs, nerfs, adjustments) of up to three rows: an
// icon, the name and the change as `before → after`. The patch-day post uses the same image.

pub struct PatchRow {
pub:
	icon string // champion square or item icon; '' draws a blank tile
	name string
	text string // 'Q cooldown 11–7 s → 12–8 s'
}

pub struct PatchColumn {
pub:
	title string // 'MEJORAS'
	rows  []PatchRow
	empty string // shown when there are no rows
}

pub struct PatchCard {
pub:
	command  string = '/patchnotes' // in the reader's language
	meta     string // '2 DIC 2026'
	trace    string
	label    string // 'PARCHE'
	patch    string // '16.23'
	headline string
	pills    []string // '12 CAMPEONES'
	buffs    PatchColumn
	nerfs    PatchColumn
	adjusted PatchColumn
}

const patch_col_w = 356.0
const patch_col_gap = 20.0
const patch_rows_top = 370.0
const patch_row_h = 93.0
const patch_row_pitch = 104.0

pub fn (c PatchCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_build
	}.draw(r)
	s.text(margin, 120, c.label, TextStyle{
		...footer_style
		size:  18
		color: muted
	})
	big := TextStyle{
		size:     140
		weight:   700
		color:    violet
		tracking: -0.04
	}
	number := r.fonts.fit(c.patch, big, 380)
	s.text(margin - 6, 256, number, big)
	x := 440.0
	head := TextStyle{
		size:   30
		weight: 700
	}
	lines := r.fonts.face(head).wrap(c.headline, head.size, width - margin - x, 2)
	for i, line in lines {
		s.text(x, 170 + i * 36, line, head)
	}
	mut px := x
	pill_style := TextStyle{
		family:   mono
		size:     18
		weight:   700
		tracking: tracking
		upper:    true
	}
	for p in c.pills {
		w := r.fonts.width(p, pill_style) + 36
		if px + w > width - margin {
			break
		}
		s.rect(px, 226, w, 40, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 20)
		s.text(px + 18, 252, p, pill_style)
		px += w + 14
	}
	for i, col in [c.buffs, c.nerfs, c.adjusted] {
		color := match i {
			0 { win }
			1 { loss }
			else { muted }
		}
		patch_column(mut s, r, margin + i * (patch_col_w + patch_col_gap), col, color, i)
	}
	return s
}

fn patch_column(mut s Svg, r &Renderer, x f64, col PatchColumn, color string, kind int) {
	s.rect(x, 311, patch_col_w, 4, fill: color, rx: 2)
	mut tx := x
	if kind < 2 {
		chevron(mut s, x + 11, if kind == 0 { 327.0 } else { 329.0 }, 22, color, kind == 0)
		tx += 32
	}
	s.text(tx, 346, col.title, TextStyle{
		family:   mono
		size:     18
		weight:   700
		color:    color
		tracking: tracking
		upper:    true
	})
	name := TextStyle{
		size:   20
		weight: 600
	}
	body := TextStyle{
		size:  min_text
		color: muted
	}
	if col.rows.len == 0 {
		s.rect(x, patch_rows_top, patch_col_w, patch_row_h, fill: surface, rx: 14)
		s.text(x + 20, patch_rows_top + 54, r.fonts.fit(col.empty, body, patch_col_w - 40), body)
		return
	}
	for i, row in col.rows#[..3] {
		top := patch_rows_top + i * patch_row_pitch
		s.rect(x, top, patch_col_w, patch_row_h, fill: surface, rx: 14)
		rounded_image(mut s, x + 14, top + 18, 56, 8, row.icon)
		tx2 := x + 84
		room := patch_col_w - 84 - 14
		s.text(tx2, top + 35, r.fonts.fit(row.name, name, room), name)
		for j, line in r.fonts.face(body).wrap(row.text, body.size, room, 2) {
			s.text(tx2, top + 62 + j * 21, line, body)
		}
	}
}

pub fn (c PatchCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
