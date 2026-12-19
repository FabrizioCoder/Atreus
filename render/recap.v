module render

import math

// The recaps (#48): 1200 × 800 for a week with six rows of the LP race, shorter with fewer
// rows (the daily recap). Four award tiles, then the race: diverging bars from a zero axis,
// gains to the right (the leader in coral), losses to the left in red.

pub enum AwardTone {
	climb // green
	plain // violet
	tilt  // red
}

pub struct RecapTile {
pub:
	label  string // 'Más subió'
	value  string // '+142 LP'; '—' when nobody won it
	name   string
	square string
	tone   AwardTone
}

pub struct RaceBar {
pub:
	name   string
	lp     int
	square string
}

// RecapPair is the pair of the week (#77), in a strip under the race.
pub struct RecapPair {
pub:
	label    string // 'Rivalidad de la semana'
	left     string
	right    string
	square_l string
	square_r string
	score    string // '4 – 3', '8V · 3D'
}

pub struct RecapCard {
pub:
	command    string // the server
	meta       string // 'Semana 48 · 23 – 29 nov'
	title      string // 'La semana en la Grieta'
	tiles      []RecapTile
	race_label string // 'Carrera de LP · ganados esta semana'
	race       []RaceBar
	empty      string // when the race has no rows
	pair       ?RecapPair
	trace      string
}

pub const recap_week_rows = 6
pub const recap_day_rows = 4

const recap_tile_w = 264.0 // four of them and their gaps reach both margins
const race_center = 393.0 // the first row's middle
const race_pitch = 51.0
const race_axis = 608.0
const race_right = 475.0 // the longest gain
const race_left = 210.0 // the longest loss: the names keep the rest

// recap_height fits `rows` rows of the race: 800 for six.
pub fn recap_height(rows int) int {
	n := math.max(rows, 2)
	return int(race_center + (n - 1) * race_pitch + 28 + 124)
}

const recap_pair_room = 88 // what the strip adds to the card

fn (c RecapCard) height() int {
	return recap_height(c.race.len) + if c.pair == none { 0 } else { recap_pair_room }
}

fn tone_color(t AwardTone) string {
	return match t {
		.climb { win }
		.plain { violet }
		.tilt { loss }
	}
}

pub fn (c RecapCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  c.height()
	}.draw(r)
	title := TextStyle{
		size:   48
		weight: 700
	}
	s.text(margin, 136, r.fonts.fit(c.title, title, width - 2 * margin), title)
	for i, t in c.tiles {
		recap_tile(mut s, r, margin + i * (recap_tile_w + 16), t)
	}
	if p := c.pair {
		recap_pair(mut s, r, f64(c.height()) - 156, p)
	}
	s.text(margin, 357, c.race_label, TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
	})
	if c.race.len == 0 {
		empty := TextStyle{
			size:  20
			color: muted
		}
		s.text(margin, race_center + 8, r.fonts.fit(c.empty, empty, width - 2 * margin), empty)
		return s
	}
	mut most := 1
	mut least := 1
	for b in c.race {
		if b.lp > most {
			most = b.lp
		}
		if -b.lp > least {
			least = -b.lp
		}
	}
	scale := math.min(race_right / most, race_left / least)
	bottom := race_center + (c.race.len - 1) * race_pitch + 28
	s.line(race_axis, race_center - 24, race_axis, bottom, line_color, 2)
	for i, b in c.race {
		race_row(mut s, r, race_center + i * race_pitch, b, scale, i == 0 && b.lp > 0)
	}
	return s
}

fn recap_tile(mut s Svg, r &Renderer, x f64, t RecapTile) {
	top := 166.0
	w := recap_tile_w
	s.rect(x, top, w, 145, fill: surface, stroke: line_color, stroke_width: 2, rx: 16)
	rounded_image(mut s, x + 16, top + 16, 46, 8, t.square)
	color := tone_color(t.tone)
	label := TextStyle{
		family:   mono
		size:     min_mono
		weight:   700
		color:    color
		tracking: tracking
		upper:    true
	}
	s.text(x + 74, top + 45, r.fonts.fit(t.label, label, w - 90), label)
	value := TextStyle{
		size:   32
		weight: 700
		color:  color
	}
	s.text(x + 16, top + 101, r.fonts.fit(t.value, value, w - 32), value)
	name := TextStyle{
		size:  18
		color: muted
	}
	s.text(x + 16, top + 128, r.fonts.fit(t.name, name, w - 32), name)
}

fn recap_pair(mut s Svg, r &Renderer, top f64, p RecapPair) {
	mid := 800.0
	s.rect(margin, top, width - 2 * margin, 72,
		fill:         surface
		stroke:       line_color
		stroke_width: 2
		rx:           16
	)
	label := TextStyle{
		family:   mono
		size:     min_mono
		weight:   700
		color:    violet
		tracking: tracking
		upper:    true
	}
	s.text(margin + 24, top + 42, r.fonts.fit(p.label, label, 330), label)
	score := TextStyle{
		size:   30
		weight: 700
		anchor: .middle
	}
	s.text(mid, top + 46, r.fonts.fit(p.score, score, 130), score)
	rounded_image(mut s, mid - 122, top + 14, 44, 8, p.square_l)
	rounded_image(mut s, mid + 78, top + 14, 44, 8, p.square_r)
	name := TextStyle{
		size:   20
		weight: 700
	}
	s.text(mid - 136, top + 43, r.fonts.fit(p.left, name, 220), TextStyle{ ...name, anchor: .end })
	s.text(mid + 136, top + 43, r.fonts.fit(p.right, name, 196), name)
}

fn race_row(mut s Svg, r &Renderer, mid f64, b RaceBar, scale f64, leader bool) {
	rounded_image(mut s, margin, mid - 19, 38, 8, b.square)
	name := TextStyle{
		size:   20
		weight: 700
	}
	s.text(100, mid + 7, r.fonts.fit(b.name, name, 230), name)
	length := math.abs(b.lp) * scale
	value := TextStyle{
		size:   20
		weight: 700
		color:  if b.lp < 0 { loss } else { text_color }
	}
	if b.lp >= 0 {
		if length > 0 {
			s.rect(race_axis + 2, mid - 12, length, 24,
				fill: if leader { coral } else { violet }
				rx:   6
			)
		}
		s.text(race_axis + 2 + length + 12, mid + 7, if b.lp > 0 { '+${b.lp}' } else { '0' }, value)
	} else {
		s.rect(race_axis - 2 - length, mid - 12, length, 24, fill: loss, rx: 6)
		s.text(race_axis - 2 - length - 12, mid + 7, '${b.lp}', TextStyle{ ...value, anchor: .end })
	}
}

pub fn (c RecapCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
