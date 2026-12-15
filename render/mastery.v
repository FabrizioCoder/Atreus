module render

// The /mastery card (#34), 1200 × 675: the #1 champion over its splash on the left (left-side
// Atreus cut) with its level and points, #2–#10 as a table on the right, and the total mastery
// score under it. The /lastplayed card, 1200 × 480: one champion, how long ago it was played,
// and the last game with it.

pub struct MasteryRow {
pub:
	square   string
	name     string
	points   string // '198,402'
	level    string // 'M7'
	progress f64    // 0–1 toward the next level
	last     string // 'hace 3 h'
}

pub struct MasteryCard {
pub:
	command string = '/mastery' // in the reader's language
	trace   string
	splash  string       // the #1 champion's splash
	name    string       // the #1 champion
	level   string       // 'MAESTRÍA 10'
	points  string       // '412,368'
	unit    string       // 'PUNTOS'
	headers []string     // '#', 'CAMPEÓN', 'NIVEL', 'ÚLTIMA VEZ'
	rows    []MasteryRow // #2–#10
	total   string       // 'PUNTUACIÓN TOTAL 486 · 74 CAMPEONES CON MAESTRÍA'
}

const mastery_table_x = 500.0
const mastery_table_r = 1152.0
const mastery_row_top = 130.0
const mastery_row_pitch = 48.0

pub fn (c MasteryCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		trace:   c.trace
		splash:  c.splash
		cut_x:   145
		mirror:  true
	}.draw(r)
	big := TextStyle{
		size:   72
		weight: 700
	}
	s.text(margin, 450, r.fonts.fit(c.name, big, 400), big)
	level_pill := TextStyle{
		family:   mono
		size:     18
		weight:   700
		tracking: tracking
		upper:    true
		color:    text_color
	}
	pw := r.fonts.width(c.level, level_pill) + 36
	s.rect(margin, 470, pw, 37, fill: violet, rx: 18.5)
	s.text(margin + 18, 495, c.level, level_pill)
	points := TextStyle{
		size:   48
		weight: 700
	}
	s.text(margin, 562, c.points, points)
	s.text(margin + r.fonts.width(c.points, points) + 22, 556, c.unit, TextStyle{
		...footer_style
		size:  18
		color: muted
	})
	head := TextStyle{
		...footer_style
		color: muted
	}
	xs := [512.0, 560, 860, mastery_table_r]
	for i, h in c.headers#[..4] {
		s.text(xs[i], 118, h, if i == 3 { TextStyle{ ...head, anchor: .end } } else { head })
	}
	name := TextStyle{
		size:   19
		weight: 600
	}
	figure := TextStyle{
		family:   mono
		size:     min_mono
		color:    muted
		tracking: tracking
	}
	level := TextStyle{
		size:   19
		weight: 700
		color:  violet
	}
	last := TextStyle{
		size:   min_text
		color:  muted
		anchor: .end
	}
	for i, row in c.rows#[..9] {
		top := mastery_row_top + i * mastery_row_pitch
		if i % 2 == 0 {
			s.rect(mastery_table_x, top, mastery_table_r - mastery_table_x, 44,
				fill: surface
				rx:   10
			)
		}
		mid := top + 22
		s.text(512, mid + 6, (i + 2).str(), figure)
		rounded_image(mut s, 548, top + 4, 36, 8, row.square)
		s.text(596, mid + 7, r.fonts.fit(row.name, name, 120), name)
		s.text(720, mid + 6, row.points, figure)
		s.text(860, mid + 7, row.level, level)
		s.rect(910, mid - 3, 90, 6, fill: surface2, rx: 3)
		p := if row.progress < 0 {
			0.0
		} else if row.progress > 1 {
			1.0
		} else {
			row.progress
		}
		if p > 0 {
			s.rect(910, mid - 3, 90 * p, 6, fill: violet, rx: 3)
		}
		s.text(mastery_table_r - 17, mid + 7, r.fonts.fit(row.last, last, 130), last)
	}
	s.text(mastery_table_x, 590, r.fonts.fit(c.total, TextStyle{ ...footer_style, color: coral },
		mastery_table_r - mastery_table_x), TextStyle{
		...footer_style
		color: coral
	})
	return s
}

pub fn (c MasteryCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

pub const height_lastplayed = 480

pub struct LastPlayedCard {
pub:
	command string = '/lastplayed' // in the reader's language
	trace   string
	splash  string
	square  string
	name    string
	sub     string // 'MAESTRÍA 6 · 87,115 PTS'
	label   string // 'JUGADO POR ÚLTIMA VEZ'
	hero    string // 'hace 23 días' or 'Nunca jugado'
	never   bool   // never played: the hero is muted and there is no game
	// The last game with the champion, when it is among the games searched.
	has_game bool
	win      bool
	result   string // 'Derrota'
	game_sub string // 'SOLO/DÚO · 9 NOV'
	kda      string // '3/7/4'
	count    string // '40 CON SYLAS'
}

pub fn (c LastPlayedCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		trace:   c.trace
		splash:  c.splash
		cut_x:   782
		height:  height_lastplayed
	}.draw(r)
	rounded_image(mut s, margin, 100, 70, 12, c.square)
	title := TextStyle{
		size:   40
		weight: 700
	}
	s.text(137, 148, r.fonts.fit(c.name, title, 480), title)
	s.text(139, 172, r.fonts.fit(c.sub, footer_style, 480), TextStyle{
		...footer_style
		color: muted
	})
	s.text(margin, 223, c.label, TextStyle{
		...footer_style
		color: muted
	})
	hero := TextStyle{
		size:   64
		weight: 700
		color:  if c.never { muted } else { violet }
	}
	s.text(margin - 2, 292, r.fonts.fit(c.hero, hero, 620), hero)
	if c.has_game && !c.never {
		color := if c.win { win } else { loss }
		s.rect(margin, 330, 560, 68, fill: surface, rx: 12)
		s.rect(margin, 330, 6, 68, fill: color, rx: 3)
		s.text(72, 360, c.result, TextStyle{
			size:   19
			weight: 700
			color:  color
		})
		s.text(72, 386, r.fonts.fit(c.game_sub, footer_style, 220), TextStyle{
			...footer_style
			color: muted
		})
		s.text(margin + 548, 362, c.kda, TextStyle{
			family: mono
			size:   24
			weight: 700
			anchor: .end
		})
		s.text(margin + 548, 386, r.fonts.fit(c.count, footer_style, 300), TextStyle{
			...footer_style
			color:  muted
			anchor: .end
		})
	}
	return s
}

pub fn (c LastPlayedCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
