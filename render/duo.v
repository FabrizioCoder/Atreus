module render

// /duo (#78): 1200 wide, one row for each suggested partner with the reasons for it. The card is
// as tall as its rows.

pub const duo_rows = 5

// DuoReason is a cell: green when it speaks for the pair.
pub struct DuoReason {
pub:
	text string // '8V · 4D'
	note string // '67%', after it
	good bool
}

pub struct DuoRow {
pub:
	name     string
	sub      string // 'Soporte · Esmeralda II'
	square   string // files; '' draws an empty square, or no emblem
	emblem   string
	together DuoReason
	roles    DuoReason
	rank     DuoReason
	last     string // '3 h'
}

// DuoHeads names the columns.
pub struct DuoHeads {
pub:
	together string
	roles    string
	rank     string
	last     string
}

pub struct DuoCard {
pub:
	command string // '/dúo'
	meta    string // 'Solo/Dúo'
	title   string // 'Dúos para Ana'
	sub     string // 'Esmeralda II · ADC · 2 fuera de tu rango'
	heads   DuoHeads
	rows    []DuoRow // the best first; at most duo_rows
	empty   string   // why there are none
	hint    string   // what to do about it
	trace   string
}

const duo_top = 222.0
const duo_row_h = 96.0
const duo_row_pitch = 108.0
const duo_emblem_x = 420.0
const duo_emblem = 52.0
const duo_together_x = 500.0
const duo_roles_x = 690.0
const duo_rank_x = 912.0
const duo_last_x = 1132.0 // its right edge

// duo_height fits `n` rows; a card without any has room for the two lines that say why.
pub fn duo_height(n int) int {
	return if n == 0 { 440 } else { int(duo_top + n * duo_row_pitch) + 70 }
}

pub fn (c DuoCard) svg(r &Renderer) Svg {
	rows := c.rows#[..duo_rows]
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  duo_height(rows.len)
	}.draw(r)
	title := TextStyle{
		size:   48
		weight: 700
	}
	s.text(margin, 128, r.fonts.fit(c.title, title, width - 2 * margin), title)
	s.text(margin, 162, r.fonts.fit(c.sub, compare_label, width - 2 * margin), compare_label)
	if rows.len == 0 {
		empty := TextStyle{
			size:   28
			weight: 700
			anchor: .middle
		}
		s.text(width / 2, 270, r.fonts.fit(c.empty, empty, width - 2 * margin), empty)
		hint := TextStyle{
			size:   22
			color:  muted
			anchor: .middle
		}
		s.text(width / 2, 310, r.fonts.fit(c.hint, hint, width - 2 * margin), hint)
		return s
	}
	head := TextStyle{
		...compare_label
		color: dim
	}
	base := duo_top - 14
	s.text(duo_together_x, base, r.fonts.fit(c.heads.together, head, 170), head)
	s.text(duo_roles_x, base, r.fonts.fit(c.heads.roles, head, 200), head)
	s.text(duo_rank_x, base, r.fonts.fit(c.heads.rank, head, 140), head)
	s.text(duo_last_x, base, r.fonts.fit(c.heads.last, head, 90), TextStyle{
		...head
		anchor: .end
	})
	for i, row in rows {
		duo_row(mut s, r, duo_top + i * duo_row_pitch, row, i == 0)
	}
	return s
}

fn duo_row(mut s Svg, r &Renderer, top f64, row DuoRow, first bool) {
	w := width - 2.0 * margin
	s.rect(margin, top, w, duo_row_h, fill: surface, rx: 14)
	if first {
		s.rect(margin + 1.5, top + 1.5, w - 3, duo_row_h - 3,
			stroke:       violet
			stroke_width: 3
			rx:           13
		)
	}
	rounded_image(mut s, margin + 18, top + 16, 64, 10, row.square)
	x := margin + 98.0
	mut room := duo_together_x - x - 20
	if row.emblem != '' {
		s.image(duo_emblem_x, top + (duo_row_h - duo_emblem) / 2, duo_emblem, duo_emblem, row.emblem,
			'')
		room = duo_emblem_x - x - 14
	}
	name := TextStyle{
		size:   28
		weight: 700
	}
	s.text(x, top + 45, r.fonts.fit(row.name, name, room), name)
	s.text(x, top + 74, r.fonts.fit(row.sub, compare_label, room), compare_label)
	duo_cell(mut s, r, duo_together_x, top, 176, row.together)
	duo_cell(mut s, r, duo_roles_x, top, 210, row.roles)
	duo_cell(mut s, r, duo_rank_x, top, 150, row.rank)
	last := TextStyle{
		size:   22
		color:  muted
		anchor: .end
	}
	s.text(duo_last_x, top + 56, r.fonts.fit(row.last, last, 66), last)
}

fn duo_cell(mut s Svg, r &Renderer, x f64, top f64, w f64, c DuoReason) {
	st := TextStyle{
		size:   22
		weight: 700
		color:  if c.good { win } else { text_color }
	}
	base := top + if c.note == '' { 56.0 } else { 45.0 }
	s.text(x, base, r.fonts.fit(c.text, st, w), st)
	if c.note != '' {
		s.text(x, top + 72, r.fonts.fit(c.note, compare_label, w), compare_label)
	}
}

pub fn (c DuoCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
