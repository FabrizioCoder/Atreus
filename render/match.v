module render

import math

// The /match card (#32): summary, scoreboard and timeline, 1200 × 675 each.

pub struct MatchTabs {
pub:
	command string = '/match' // in the reader's language
	labels  []string
	meta    string // page 1: 'FLEX · 31:24 · HACE 4 MIN'
	short   string // pages 2 and 3: 'FLEX · 31:24'
	trace   string
}

fn (t MatchTabs) frame(active int) Frame {
	return Frame{
		command: t.command
		tabs:    t.labels
		active:  active
		meta:    if active == 0 { t.meta } else { t.short }
		trace:   t.trace
	}
}

pub struct MatchStat {
pub:
	label string
	value string
	sub   string
}

pub struct MatchSummary {
pub:
	tabs        MatchTabs
	splash      string
	result      string // 'Victoria'
	outcome     RowResult
	remake      bool // a neutral pill, no LP
	champion    string
	role        string // 'Support · vs Nautilus'
	lp          string // '+20 LP'; '' when unknown
	lp_up       bool
	kda_label   string
	kda         string // '2 / 3 / 24'
	ratio       string // '8.67 KDA'
	stats       []MatchStat
	items_label string
	items       []string
	spells      []string
	// Arena: the player's augments. They take the room of a smaller K / D / A.
	augments_label string
	augments       []AugmentTile
	score          string // 'MVP · 83/100'
	mvp            bool   // coral when the player was the best in the game
	highlight      string
}

const match_right = 600.0

// SummaryLayout is where the right column's parts start, from top to bottom.
struct SummaryLayout {
	label     f64 = 122
	hero      f64 = 211
	hero_size f64 = 84
	ratio     f64 = 257 // 0 puts it to the right of the K / D / A
	tiles     f64 = 291
	items     f64 = 456
	augments  f64
}

// layout makes room for the augments: up to three rows of two. With fewer rows, the space left
// goes between the parts.
fn (m MatchSummary) layout() SummaryLayout {
	if m.augments.len == 0 {
		return SummaryLayout{}
	}
	gap := f64(3 - math.min(3, (m.augments.len + 1) / 2)) * 9
	return SummaryLayout{
		label:     106
		hero:      166
		hero_size: 64
		ratio:     0
		tiles:     189 + gap
		items:     335 + 2 * gap
		augments:  426 + 3 * gap
	}
}

// summary_augments lists up to six augments by name, two per row, in the order they were picked.
fn summary_augments(mut s Svg, r &Renderer, x f64, y f64, label string, augments []AugmentTile) {
	s.text(x, y - 9, label, profile_label)
	name := TextStyle{
		size:   18
		weight: 500
	}
	for i, a in augments#[..6] {
		cx := x + f64(i % 2) * 280
		cy := y + f64(i / 2) * 35
		augment_icon(mut s, cx, cy, 30, a)
		s.text(cx + 40, cy + 21, r.fonts.fit(a.name, name, 228), name)
	}
}

pub fn (m MatchSummary) svg(r &Renderer) Svg {
	mut f := m.tabs.frame(0)
	f = Frame{
		...f
		splash: m.splash
		cut_x:  246
		mirror: true
	}
	mut s := f.draw(r)
	pill_kind := if m.remake {
		PillKind.neutral
	} else if m.outcome == .loss {
		PillKind.neutral
	} else {
		PillKind.win
	}
	if m.outcome == .loss && !m.remake {
		// A loss pill is red; pill() has no red kind, so it is drawn here.
		st := TextStyle{
			family:   mono
			size:     min_mono
			weight:   700
			tracking: tracking
			upper:    true
			color:    ink
		}
		w := r.fonts.width(m.result, st) + 36
		s.rect(margin, 96, w, 35, fill: loss, rx: 17.5)
		s.text(margin + 18, 119, m.result, st)
	} else {
		pill(mut s, r, margin, 96, Pill{m.result, if m.outcome == .arena {
			.accent
		} else {
			pill_kind
		}})
	}
	name := TextStyle{
		size:   64
		weight: 700
	}
	s.text(margin, 461, r.fonts.fit(m.champion, name, 500), name)
	role := TextStyle{
		...profile_label
		size:  18
		color: muted
	}
	s.text(margin + 4, 496, r.fonts.fit(m.role, role, 480), role)
	if m.lp != '' && !m.remake {
		color := if m.lp_up { win } else { loss }
		chevron(mut s, 65, 540, 36, color, m.lp_up)
		s.text(99, 561, m.lp, TextStyle{
			size:   56
			weight: 700
			color:  color
		})
	}
	x := match_right
	at := m.layout()
	s.text(x, at.label, m.kda_label, TextStyle{
		...profile_label
		color: muted
	})
	hero := TextStyle{
		size:   at.hero_size
		weight: 700
	}
	ratio := TextStyle{
		size:   26
		weight: 500
		color:  violet
	}
	if at.ratio > 0 {
		s.text(x - 2, at.hero, r.fonts.fit(m.kda, hero, width - margin - x), hero)
		s.text(x, at.ratio, m.ratio, ratio)
	} else {
		kda := r.fonts.fit(m.kda, hero, width - margin - x - r.fonts.width(m.ratio, ratio) - 24)
		s.text(x - 2, at.hero, kda, hero)
		s.text(width - margin, at.hero, m.ratio, TextStyle{
			...ratio
			anchor: .end
		})
	}
	for i, st in m.stats {
		if i >= 4 {
			break
		}
		tx := x + i * 141
		s.rect(tx, at.tiles, 129, 110, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 14)
		s.text(tx + 16, at.tiles + 23, r.fonts.fit(st.label, profile_label, 100), profile_label)
		value := TextStyle{
			size:   30
			weight: 700
		}
		s.text(tx + 16, at.tiles + 68, r.fonts.fit(st.value, value, 100), value)
		sub := TextStyle{
			size:  18
			color: muted
		}
		s.text(tx + 16, at.tiles + 94, r.fonts.fit(st.sub, sub, 106), sub)
	}
	s.text(x, at.items - 9, m.items_label, profile_label)
	for i in 0 .. 6 {
		rounded_image(mut s, x + i * 62, at.items, 54, 8, if i < m.items.len {
			m.items[i]
		} else {
			''
		})
	}
	for i, sp in m.spells {
		if i >= 2 {
			break
		}
		rounded_image(mut s, 996 + i * 62, at.items, 54, 8, sp)
	}
	if m.augments.len > 0 {
		summary_augments(mut s, r, x, at.augments, m.augments_label, m.augments)
	}
	if m.score != '' {
		color := if m.mvp { coral } else { violet }
		s.rect(x, 535, width - margin - x, 62, fill: color, opacity: 0.12, rx: 14)
		s.rect(x, 535, width - margin - x, 62, stroke: color, stroke_width: 2, rx: 14)
		chevron(mut s, 635, 553, 30, color, true)
		score := TextStyle{
			size:   26
			weight: 700
			color:  color
		}
		s.text(664, 575, m.score, score)
		hx := math.max(850.0, 664 + r.fonts.width(m.score, score) + 24)
		hl := TextStyle{
			size: 20
		}
		s.text(hx, 574, r.fonts.fit(m.highlight, hl, width - margin - 20 - hx), hl)
	}
	return s
}

pub struct ScoreRow {
pub:
	square   string
	name     string
	kda      string
	cs       string
	damage   f64 // 0..1 of the game's highest
	dmg      string
	items    []string
	me       bool
	note     string        // 'TÚ · MVP 83'
	augments []AugmentTile // Arena
}

pub struct TeamBlock {
pub:
	title  string // 'Victoria · equipo azul'
	win    bool
	color  string // the team color
	totals string // '37 / 21 / 61 · 58.2K oro'
	rows   []ScoreRow
}

pub struct MatchScoreboard {
pub:
	tabs         MatchTabs
	damage_label string
	items_label  string
	grid         bool // Arena: many small teams, two per line, by placement
	augments     bool // the third page of Arena: augments in place of damage and items
	teams        []TeamBlock
}

pub fn (b MatchScoreboard) svg(r &Renderer) Svg {
	mut s := b.tabs.frame(if b.augments { 2 } else { 1 }).draw(r)
	if b.grid {
		b.draw_grid(mut s, r)
		return s
	}
	mut y := 110.0
	pitch := 42.0
	row_h := pitch - 4
	for ti, t in b.teams {
		head := TextStyle{
			...profile_label
			weight: 700
			color:  if t.win { win } else { loss }
		}
		s.text(margin, y, r.fonts.fit(t.title, head, 320), head)
		totals := TextStyle{
			...profile_label
			tracking: 0
		}
		s.text(379, y, r.fonts.fit(t.totals, totals, 210), totals)
		s.text(600, y, r.fonts.fit(b.damage_label, TextStyle{ ...profile_label, color: dim }, 240),
			TextStyle{
				...profile_label
				color: dim
			})
		if ti == 0 {
			s.text(845, y, b.items_label, TextStyle{
				...profile_label
				color: dim
			})
		}
		mut top := y + 12
		for row in t.rows {
			score_row(mut s, r, top, row_h, row, t.color)
			top += pitch
		}
		y = top + 17
	}
	return s
}

const grid_gap = 20.0
const grid_col_w = (f64(width) - 2 * margin - grid_gap) / 2
const grid_top = 88.0
const grid_bottom = 604.0
const grid_head = 30.0 // a team's title line
const grid_space = 12.0 // between two lines of teams

// draw_grid fits the teams two per line, first and second place on top, whatever their number
// and size: six teams of three and eight duos take the same space.
fn (b MatchScoreboard) draw_grid(mut s Svg, r &Renderer) {
	mut players := 1
	for t in b.teams {
		players = math.max(players, t.rows.len)
	}
	lines := math.max(1, (b.teams.len + 1) / 2)
	block := (grid_bottom - grid_top - grid_space * (lines - 1)) / f64(lines)
	pitch := math.min(50.0, (block - grid_head) / f64(players))
	head := TextStyle{
		...profile_label
		weight: 700
	}
	for i, t in b.teams {
		x := margin + f64(i % 2) * (grid_col_w + grid_gap)
		y := grid_top + f64(i / 2) * (block + grid_space)
		base := y + 20
		title := TextStyle{
			...head
			color: t.color
		}
		s.text(x, base, r.fonts.fit(t.title, title, 150), title)
		for row in t.rows {
			if row.note != '' {
				note := TextStyle{
					...head
					color:    violet
					tracking: 0
				}
				nx := x + r.fonts.width(r.fonts.fit(t.title, title, 150), title) + 14
				s.text(nx, base, r.fonts.fit(row.note, note, x + 302 - nx), note)
			}
		}
		if i < 2 && !b.augments {
			label := TextStyle{
				...profile_label
				color: dim
			}
			s.text(x + 312, base, r.fonts.fit(b.damage_label, label, 90), label)
		}
		s.text(x + grid_col_w, base, t.totals, TextStyle{
			...profile_label
			tracking: 0
			anchor:   .end
		})
		for ri, row in t.rows {
			grid_row(mut s, r, x, y + grid_head + f64(ri) * pitch, pitch - 5, row, t.color, b.augments)
		}
	}
}

fn grid_row(mut s Svg, r &Renderer, x f64, top f64, h f64, row ScoreRow, color string, augments bool) {
	if row.me {
		s.rect(x, top, grid_col_w, h, fill: violet, opacity: 0.14, rx: 10)
		s.rect(x + 1, top, grid_col_w - 2, h, stroke: violet, stroke_width: 2, rx: 10)
	} else {
		s.rect(x, top, grid_col_w, h, fill: surface, rx: 10)
	}
	s.rect(x, top, 4, h, fill: color, rx: 2)
	mid := top + h / 2
	sq := math.min(32.0, h - 6)
	rounded_image(mut s, x + 12, mid - sq / 2, sq, 6, row.square)
	name := TextStyle{
		size:   18
		weight: 700
	}
	if augments {
		s.text(x + 52, mid + 6, r.fonts.fit(row.name, name, 220), name)
		size := math.min(36.0, h - 4)
		for i, a in row.augments#[..6] {
			augment_icon(mut s, x + 290 + i * 41, mid - size / 2, size, a)
		}
		return
	}
	s.text(x + 52, mid + 6, r.fonts.fit(row.name, name, 150), name)
	kda := TextStyle{
		size:   18
		weight: 500
	}
	s.text(x + 210, mid + 6, r.fonts.fit(row.kda, kda, 98), kda)
	s.text(x + 312, mid + 3, row.dmg, TextStyle{
		size:   18
		weight: 700
	})
	s.rect(x + 312, mid + 9, 50, 5, fill: surface2, rx: 2.5)
	if row.damage > 0 {
		s.rect(x + 312, mid + 9, 50 * math.min(1.0, row.damage), 5, fill: color, rx: 2.5)
	}
	for i in 0 .. 6 {
		rounded_image(mut s, x + 374 + i * 27, mid - 12, 24, 5, if i < row.items.len {
			row.items[i]
		} else {
			''
		})
	}
}

fn score_row(mut s Svg, r &Renderer, top f64, h f64, row ScoreRow, color string) {
	if row.me {
		s.rect(margin, top, width - 2 * margin, h, fill: violet, opacity: 0.14, rx: 10)
		s.rect(margin + 1, top, width - 2 * margin - 2, h, stroke: violet, stroke_width: 2, rx: 10)
	} else {
		s.rect(margin, top, width - 2 * margin, h, fill: surface, rx: 10)
	}
	s.rect(margin, top, 4, h, fill: color, rx: 2)
	mid := top + h / 2
	nx := 100.0
	rounded_image(mut s, 61, mid - 14, 28, 6, row.square)
	name := TextStyle{
		size:   20
		weight: 700
	}
	s.text(nx, mid + 7, r.fonts.fit(row.name, name, 262 - nx), name)
	s.text(270, mid + 7, row.kda, TextStyle{
		size:   20
		weight: 500
	})
	s.text(410, mid + 6, row.cs, profile_label)
	s.rect(600, mid - 3, 170, 7, fill: surface2, rx: 3.5)
	if row.damage > 0 {
		s.rect(600, mid - 3, 170 * math.min(1.0, row.damage), 7, fill: color, rx: 3.5)
	}
	s.text(780, mid + 7, row.dmg, TextStyle{
		size:   20
		weight: 700
	})
	for i in 0 .. 6 {
		rounded_image(mut s, 845 + i * 29, mid - 13, 26, 5, if i < row.items.len {
			row.items[i]
		} else {
			''
		})
	}
	if row.note != '' {
		s.text(1128, mid + 6, row.note, TextStyle{
			...profile_label
			weight:   700
			color:    violet
			anchor:   .end
			tracking: 0
		})
	}
}

pub struct LaneMark {
pub:
	minute f64
	color  string
	letter string
}

pub struct FactTile {
pub:
	label string
	value string
	side  string
	you   bool
}

pub struct MatchTimeline {
pub:
	tabs        MatchTabs
	lead_label  string // 'Ventaja de oro · equipo azul'
	max_label   string // 'Máx. +6.8k (min 27)'
	lead        []int  // blue minus red, one per minute
	minute_mark string // "5′": the tick format, with {n}
	marks_label string
	marks       []LaneMark
	legend      string
	tiles       []FactTile
}

const tl_x0 = 72.0
const tl_x1 = 1128.0

pub fn (t MatchTimeline) svg(r &Renderer) Svg {
	mut s := t.tabs.frame(2).draw(r)
	s.text(margin, 114, r.fonts.fit(t.lead_label, profile_label, 600), profile_label)
	max_style := TextStyle{
		size:   20
		weight: 700
		color:  blue_team
		anchor: .end
	}
	s.text(width - margin, 110, t.max_label, max_style)
	s.rect(margin, 130, width - 2 * margin, 249, fill: surface, rx: 20)
	minutes := math.max(1, t.lead.len - 1)
	xpos := fn [minutes] (m f64) f64 {
		return tl_x0 + (tl_x1 - tl_x0) * m / f64(minutes)
	}
	zero := 255.0
	if t.lead.len >= 2 {
		mut peak := 1.0
		for v in t.lead {
			peak = math.max(peak, math.abs(f64(v)))
		}
		half := 105.0 // px from the zero line to the panel edge, less a margin
		mut pts := []string{}
		for i, v in t.lead {
			pts << '${num(xpos(i))} ${num(zero - f64(v) / peak * half)}'
		}
		line := 'M${pts.join(' L')}'
		area := '${line} L${num(xpos(t.lead.len - 1))} ${num(zero)} L${num(tl_x0)} ${num(zero)} Z'
		above := s.id('above')
		below := s.id('below')
		s.def('<clipPath id="${above}"><rect x="0" y="130" width="${width}" height="${num(zero - 130)}"/></clipPath>')
		s.def('<clipPath id="${below}"><rect x="0" y="${num(zero)}" width="${width}" height="${num(379 - zero)}"/></clipPath>')
		s.path(area, fill: blue_team, opacity: 0.45, extra: 'clip-path="url(#${above})"')
		s.path(area, fill: red_team, opacity: 0.4, extra: 'clip-path="url(#${below})"')
		s.line(tl_x0, zero, tl_x1, zero, line_color, 1)
		s.path(line,
			stroke:       text_color
			stroke_width: 2.5
			extra:        'stroke-linejoin="round"'
		)
	}
	tick := TextStyle{
		...profile_label
		color:  dim
		anchor: .middle
		upper:  false
	}
	for m := 5; m <= minutes; m += 5 {
		s.text(xpos(m), 401, t.minute_mark.replace('{n}', m.str()), tick)
	}
	s.text(margin, 430, t.marks_label, profile_label)
	s.line(tl_x0, 453, tl_x1, 453, line_color, 2)
	mut last_x := -100.0
	for mk in t.marks {
		// Objectives a few seconds apart would cover each other: the later one moves right.
		x := math.max(xpos(mk.minute), last_x + 30)
		last_x = x
		s.raw('<circle cx="${num(x)}" cy="453" r="14.5" fill="${ink}" stroke="${mk.color}" stroke-width="2.5"/>')
		s.text(x, 459, mk.letter, TextStyle{
			family: mono
			size:   min_mono
			weight: 700
			color:  mk.color
			anchor: .middle
		})
	}
	s.text(margin, 494, r.fonts.fit(t.legend, TextStyle{ ...profile_label, color: dim },
		width - 2 * margin), TextStyle{
		...profile_label
		color: dim
	})
	for i, tile in t.tiles {
		if i >= 4 {
			break
		}
		tx := margin + i * 280.0
		if tile.you {
			s.rect(tx, 514, 268, 83, fill: violet, opacity: 0.14, rx: 14)
			s.rect(tx, 514, 268, 83, stroke: violet, stroke_width: 2, rx: 14)
		} else {
			s.rect(tx, 514, 268, 83, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 14)
		}
		s.text(tx + 16, 536, r.fonts.fit(tile.label, profile_label, 236), profile_label)
		value := TextStyle{
			size:   30
			weight: 700
		}
		s.text(tx + 16, 575, r.fonts.fit(tile.value, value, 140), value)
		sx := tx + 16 + r.fonts.width(tile.value, value) + 18
		side := TextStyle{
			size:  18
			color: muted
		}
		s.text(sx, 573, r.fonts.fit(tile.side, side, tx + 256 - sx), side)
	}
	return s
}

pub fn (m MatchSummary) render(r &Renderer) !Image {
	return r.png(m.svg(r).str())
}

pub fn (b MatchScoreboard) render(r &Renderer) !Image {
	return r.png(b.svg(r).str())
}

pub fn (t MatchTimeline) render(r &Renderer) !Image {
	return r.png(t.svg(r).str())
}
