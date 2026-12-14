module render

// A server moment (#77): 1200 × 560. The members who met in a game, over the splash of the first
// of each side, with their record in the middle. Members on one team are split between the sides.

pub enum MomentTone {
	versus // they faced each other: the winners are on the left
	win    // they won together
	loss
}

pub struct MomentRow {
pub:
	name   string
	detail string // '9 / 2 / 7 · Ahri'
	square string
}

pub struct MomentSide {
pub:
	splash string
	result string // 'Victoria'; '' when the pill says it for everyone
	won    bool
	rows   []MomentRow // at most five
}

pub struct MomentCard {
pub:
	server string
	meta   string // 'Solo/Dúo · 32:10'
	tone   MomentTone
	label  string // the pill: 'Duelo en mid'
	left   MomentSide
	right  MomentSide
	score  string // '5 – 3', '8V · 3D'
	under  string // what the score is: 'Cara a cara'
	note   string // '3.ª victoria esta semana'; '' draws nothing
	trace  string
}

pub const height_moment = 560

const moment_row_w = 330.0
const moment_row_h = 64.0
const moment_row_pitch = 72.0
const moment_rows_bottom = 472.0

fn (c MomentCard) frame(r &Renderer) Svg {
	f := Frame{
		command: c.server
		meta:    c.meta
		trace:   c.trace
		height:  height_moment
	}
	mut s := new_svg(width, f.height)
	s.rect(0, 0, width, f.height, fill: ink, rx: radius)
	if c.left.splash != '' {
		cut(mut s, c.left.splash, 130, f.height, f.height, true)
	}
	if c.right.splash != '' {
		cut(mut s, c.right.splash, 1070, f.height, f.height, false)
	}
	f.header(mut s, r)
	f.footer(mut s, r)
	return s
}

pub fn (c MomentCard) svg(r &Renderer) Svg {
	mut s := c.frame(r)
	moment_side(mut s, r, c.left, false)
	moment_side(mut s, r, c.right, true)
	center := width / 2.0
	p := Pill{
		text: r.fonts.fit(c.label, pill_text, 310)
		kind: match c.tone {
			.versus { .accent }
			.win { .win }
			.loss { .neutral }
		}
	}
	pill(mut s, r, center - pill_width(r, p) / 2, 152, p)
	mut score := TextStyle{
		size:   100
		weight: 700
		anchor: .middle
	}
	for score.size > 48 && r.fonts.width(c.score, score) > 360 {
		score = TextStyle{
			...score
			size: score.size - 4
		}
	}
	s.text(center, 304, r.fonts.fit(c.score, score, 360), score)
	under := TextStyle{
		...compare_label
		anchor: .middle
	}
	s.text(center, 348, r.fonts.fit(c.under, under, 360), under)
	if c.note != '' {
		note := TextStyle{
			size:   24
			weight: 700
			color:  violet
			anchor: .middle
		}
		s.text(center, 404, r.fonts.fit(c.note, note, 360), note)
	}
	return s
}

// moment_side stacks a side's rows up from the bottom; the right one is mirrored.
fn moment_side(mut s Svg, r &Renderer, side MomentSide, mirror bool) {
	rows := side.rows#[..5]
	x := if mirror { width - margin - moment_row_w } else { f64(margin) }
	first := moment_rows_bottom - moment_row_h - (rows.len - 1) * moment_row_pitch
	inner := if mirror { x + moment_row_w - 10 } else { x + 10 }
	anchor := if mirror { Anchor.end } else { Anchor.start }
	if side.result != '' {
		label := TextStyle{
			...compare_label
			weight: 700
			color:  if side.won { win } else { loss }
		}
		w := r.fonts.width(side.result, label) + 24
		lx := if mirror { x + moment_row_w - w } else { x }
		s.rect(lx, first - 36, w, 30, fill: ink, opacity: 0.82, rx: 8)
		s.text(lx + 12, first - 15, side.result, label)
	}
	for i, row in rows {
		top := first + i * moment_row_pitch
		// Dark enough to read over any splash.
		s.rect(x, top, moment_row_w, moment_row_h, fill: ink, opacity: 0.82, rx: 12)
		if side.result != '' {
			s.rect(if mirror { x + moment_row_w - 4 } else { x }, top + 12, 4, moment_row_h - 24,
				fill: if side.won { win } else { loss }
				rx:   2
			)
		}
		rounded_image(mut s, if mirror { inner - 44 } else { inner }, top + 10, 44, 8, row.square)
		tx := if mirror { inner - 56 } else { inner + 56 }
		name := TextStyle{
			size:   22
			weight: 700
			anchor: anchor
		}
		s.text(tx, top + 29, r.fonts.fit(row.name, name, 250), name)
		detail := TextStyle{
			...compare_label
			anchor: anchor
		}
		s.text(tx, top + 52, r.fonts.fit(row.detail, detail, 250), detail)
	}
}

pub fn (c MomentCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
