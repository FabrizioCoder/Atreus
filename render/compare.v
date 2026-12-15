module render

import math

// The /compare card (#39): two players face to face over two splashes, 1200 × 675. Page 1
// compares their numbers and their games together; page 2 their champions and roles.

pub struct CompareSide {
pub:
	name   string
	rank   string // 'MAESTRO · 287 LP'
	splash string
}

// CompareStat is one mirrored bar row; `a` and `b` are the raw values, `fill_*` 0..1.
pub struct CompareStat {
pub:
	label  string
	a      string
	b      string
	fill_a f64
	fill_b f64
	lead   int // 0 left leads, 1 right, -1 tie
}

// HeadToHeadView is the panel. When `available` is false, `note` explains why.
pub struct HeadToHeadView {
pub:
	available     bool
	note          string
	against_label string // 'Cara a cara'
	against       string // '3 – 1'
	against_sub   string // 'Enfrentados'
	together_lbl  string // 'Juntos'
	together      string // '8V 4D'
	together_sub  string // '12 partidas'
	together_good bool
}

pub struct CompareTabs {
pub:
	command string = '/compare' // in the reader's language
	labels  []string
	trace   string
	left    CompareSide
	right   CompareSide
}

pub struct CompareStats {
pub:
	tabs  CompareTabs
	vs    string
	stats []CompareStat
	h2h   HeadToHeadView
}

pub struct CompareChampion {
pub:
	square string
	rate   string // '58%'
	good   bool   // 55% or more
	games  string // '92 partidas'
}

pub struct CompareRole {
pub:
	label string
	a     f64 // share 0..1
	b     f64
	a_pct string
	b_pct string
}

pub struct CompareGame {
pub:
	win      bool
	result   string
	square_a string
	square_b string
	meta     string // 'SOLO/DÚO · AYER'
}

pub struct CompareChampions {
pub:
	tabs           CompareTabs
	top_label      string // 'Más jugados'
	left           []CompareChampion
	right          []CompareChampion
	roles_label    string
	roles          []CompareRole
	together_label string // 'Partidas juntos'
	record         string // '8V 4D'
	record_good    bool
	games          []CompareGame
	note           string // shown instead of the games: unavailable, or none together
}

const compare_label = TextStyle{
	family:   mono
	size:     min_mono
	weight:   500
	color:    muted
	tracking: tracking
	upper:    true
}

// compare_frame draws both splashes, then the header and footer over them. Each side has its
// own cut; page 2 keeps the splashes narrower to leave room for the lists.
fn (t CompareTabs) frame(r &Renderer, active int, left_x f64, right_x f64) Svg {
	f := Frame{
		command: t.command
		tabs:    t.labels
		active:  active
		trace:   t.trace
	}
	mut s := new_svg(width, f.height)
	s.rect(0, 0, width, f.height, fill: ink, rx: radius)
	if t.left.splash != '' {
		cut(mut s, t.left.splash, left_x, f.height, f.height, true)
	}
	if t.right.splash != '' {
		cut(mut s, t.right.splash, right_x, f.height, f.height, false)
	}
	f.header(mut s, r)
	f.footer(mut s, r)
	return s
}

fn compare_names(mut s Svg, r &Renderer, t CompareTabs, y f64, ranks bool) {
	name := TextStyle{
		size:   34
		weight: 700
	}
	s.text(margin, y, r.fonts.fit(t.left.name, name, 330), name)
	s.text(width - margin, y, r.fonts.fit(t.right.name, name, 330), TextStyle{
		...name
		anchor: .end
	})
	if ranks {
		s.text(margin, y + 30, r.fonts.fit(t.left.rank, compare_label, 330), compare_label)
		s.text(width - margin, y + 30, r.fonts.fit(t.right.rank, compare_label, 330),
			TextStyle{
				...compare_label
				anchor: .end
			})
	}
}

pub fn (c CompareStats) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(r, 0, 85, 1112)
	s.text(600, 116, c.vs, TextStyle{
		size:   30
		weight: 700
		color:  violet
		anchor: .middle
	})
	for i, st in c.stats#[..5] {
		y := 150.0 + f64(i) * 64
		s.text(600, y, st.label, TextStyle{
			...compare_label
			anchor: .middle
		})
		mid := y + 25
		value := TextStyle{
			size:   28
			weight: 700
		}
		s.text(407, mid + 10, st.a, TextStyle{
			...value
			color:  if st.lead == 1 { muted } else { text_color }
			anchor: .end
		})
		s.text(792, mid + 10, st.b, TextStyle{
			...value
			color: if st.lead == 0 { muted } else { text_color }
		})
		s.rect(420, mid - 5, 170, 10, fill: surface2, rx: 5)
		s.rect(610, mid - 5, 170, 10, fill: surface2, rx: 5)
		wa := 170 * math.max(0.0, math.min(1.0, st.fill_a))
		wb := 170 * math.max(0.0, math.min(1.0, st.fill_b))
		if wa > 0 {
			s.rect(590 - wa, mid - 5, wa, 10,
				fill: if st.lead == 0 { violet } else { line_color }
				rx:   5
			)
		}
		if wb > 0 {
			s.rect(610, mid - 5, wb, 10, fill: if st.lead == 1 { coral } else { line_color }, rx: 5)
		}
	}
	compare_names(mut s, r, c.tabs, 478, true)
	// The head-to-head panel.
	s.rect(420, 473, 360, 110, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 16)
	h := c.h2h
	if !h.available {
		note := TextStyle{
			size:  18
			color: muted
		}
		lines := r.fonts.face(note).wrap(h.note, note.size, 316, 3)
		top := 528 - (lines.len - 1) * 12
		for li, line in lines {
			s.text(442, top + li * 24, line, note)
		}
		return s
	}
	big := TextStyle{
		size:   40
		weight: 700
	}
	s.text(444, 503, h.against_label, compare_label)
	s.text(444, 551, h.against, big)
	s.text(444, 574, r.fonts.fit(h.against_sub, compare_label, 160), compare_label)
	s.text(620, 503, h.together_lbl, compare_label)
	s.text(620, 551, h.together, TextStyle{
		...big
		color: if h.together_good { win } else { text_color }
	})
	s.text(620, 574, r.fonts.fit(h.together_sub, compare_label, 150), compare_label)
	return s
}

pub fn (c CompareChampions) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(r, 1, 10, 1190)
	center := TextStyle{
		...compare_label
		anchor: .middle
	}
	s.text(600, 112, c.top_label, center)
	rate := TextStyle{
		size:   24
		weight: 700
	}
	sub := TextStyle{
		...compare_label
		size: min_mono
	}
	for i in 0 .. 3 {
		y := 126.0 + f64(i) * 58
		if a := c.left[i] {
			rounded_image(mut s, 330, y, 44, 8, a.square)
			s.text(388, y + 22, a.rate, TextStyle{
				...rate
				color: if a.good { win } else { text_color }
			})
			s.text(388, y + 42, a.games, sub)
		}
		if b := c.right[i] {
			rounded_image(mut s, 826, y, 44, 8, b.square)
			s.text(812, y + 22, b.rate, TextStyle{
				...rate
				color:  if b.good { win } else { text_color }
				anchor: .end
			})
			s.text(812, y + 42, b.games, TextStyle{
				...sub
				anchor: .end
			})
		}
	}
	s.text(600, 318, c.roles_label, center)
	pct := TextStyle{
		size:   18
		weight: 500
		color:  muted
	}
	for i, role in c.roles#[..4] {
		y := 345.0 + f64(i) * 30
		s.text(600, y + 6, role.label, center)
		wa := math.max(4.0, 200 * role.a)
		wb := math.max(4.0, 200 * role.b)
		s.rect(550 - wa, y - 4, wa, 9, fill: violet, rx: 4.5)
		s.text(538 - wa, y + 6, role.a_pct, TextStyle{
			...pct
			anchor: .end
		})
		s.rect(650, y - 4, wb, 9, fill: coral, rx: 4.5)
		s.text(662 + wb, y + 6, role.b_pct, pct)
	}
	compare_names(mut s, r, c.tabs, 545, false)
	s.text(330, 484, c.together_label, compare_label)
	if c.record != '' {
		s.text(870, 484, c.record, TextStyle{
			...compare_label
			weight: 700
			color:  if c.record_good { win } else { muted }
			anchor: .end
		})
	}
	if c.games.len == 0 {
		note := TextStyle{
			size:  18
			color: muted
		}
		for li, line in r.fonts.face(note).wrap(c.note, note.size, 540, 3) {
			s.text(330, 530 + li * 24, line, note)
		}
		return s
	}
	result := TextStyle{
		size:   18
		weight: 700
	}
	for i, g in c.games#[..3] {
		y := 496.0 + f64(i) * 38
		color := if g.win { win } else { loss }
		s.rect(330, y, 540, 32, fill: surface, rx: 8)
		s.rect(330, y, 4, 32, fill: color, rx: 2)
		s.text(344, y + 22, r.fonts.fit(g.result, result, 90), TextStyle{
			...result
			color: color
		})
		rounded_image(mut s, 440, y + 5, 22, 5, g.square_a)
		rounded_image(mut s, 468, y + 5, 22, 5, g.square_b)
		s.text(858, y + 21, r.fonts.fit(g.meta, compare_label, 340), TextStyle{
			...compare_label
			anchor: .end
		})
	}
	return s
}

pub fn (c CompareStats) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

pub fn (c CompareChampions) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
