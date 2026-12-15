module render

import math

// The /champion card (#35): summary, skins and lore, 1200 × 675, all from Data Dragon. And the
// /abilities card, 1200 × 800: one row per ability.

pub struct ChampionTabs {
pub:
	command string = '/champion' // in the reader's language
	labels  []string // 'Resumen', 'Aspectos', 'Historia'
	meta    string   // page 1: 'PARCHE 16.24'
	trace   string
	splash  string // the default skin, for the summary and the lore
}

fn (t ChampionTabs) frame(active int, splash string, cut_x f64) Frame {
	return Frame{
		command: t.command
		tabs:    t.labels
		active:  active
		meta:    if active == 0 { t.meta } else { '' }
		trace:   t.trace
		splash:  splash
		cut_x:   cut_x
	}
}

const champion_cut = 756.0
const champion_left = 640.0 // the width left of the cut that text may use

pub struct ChampionSummary {
pub:
	tabs             ChampionTabs
	name             string
	title            string   // 'la Vastaya de Nueve Colas'
	tags             []string // 'Maga', 'Asesina'
	difficulty_label string
	difficulty       int         // 0..10
	stats            []MatchStat // six: HP, mana, armor, MR, move speed, range
	strip            string      // 'MID · 53.4% WR · 9.2% PICK' from our stats (#55); hidden when ''
}

pub fn (c ChampionSummary) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(0, c.tabs.splash, champion_cut).draw(r)
	name := TextStyle{
		size:   96
		weight: 700
	}
	s.text(margin, 192, r.fonts.fit(c.name, name, champion_left - margin), name)
	title := TextStyle{
		size:  26
		color: muted
	}
	s.text(margin + 4, 230, r.fonts.fit(c.title, title, champion_left - margin), title)
	mut x := f64(margin)
	for tag in c.tags {
		x = pill(mut s, r, x, 258, Pill{
			text: tag
			kind: .neutral
		}) + 12
	}
	s.text(margin, 334, c.difficulty_label, profile_label)
	for i in 0 .. 10 {
		s.rect(margin + i * 26, 349, 20, 10,
			fill: if i < c.difficulty { coral } else { surface2 }
			rx:   3
		)
	}
	s.text(margin + 270, 360, '${c.difficulty} / 10', TextStyle{
		size:   22
		weight: 500
	})
	tile_w := 138.0
	for i, st in c.stats {
		if i >= 6 {
			break
		}
		tx := margin + (i % 3) * (tile_w + 12)
		ty := 392.0 + (i / 3) * 78
		s.rect(tx, ty, tile_w, 66, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 12)
		label := TextStyle{
			...profile_label
			tracking: 0.05
		}
		s.text(tx + 13, ty + 24, r.fonts.fit(st.label, label, tile_w - 20), label)
		value := TextStyle{
			size:   24
			weight: 700
		}
		s.text(tx + 13, ty + 55, r.fonts.fit(st.value, value, tile_w - 20), value)
	}
	if c.strip != '' {
		s.rect(margin, 557, 437, 44, fill: surface2, stroke: violet, stroke_width: 2, rx: 12)
		strip := TextStyle{
			family:   mono
			size:     18
			weight:   700
			tracking: tracking
			upper:    true
		}
		s.text(margin + 18, 586, r.fonts.fit(c.strip, strip, 400), strip)
	}
	return s
}

pub struct ChampionSkins {
pub:
	tabs   ChampionTabs
	splash string // the selected skin
	name   string // 'Ahri Dinástica'
	count  string // 'Aspecto 2 de 18'
}

pub fn (c ChampionSkins) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(1, c.splash, 430).draw(r)
	name := TextStyle{
		size:   56
		weight: 700
	}
	s.text(margin, 520, r.fonts.fit(c.name, name, 760), name)
	s.text(margin, 560, c.count, profile_label)
	return s
}

pub struct ChampionLore {
pub:
	tabs  ChampionTabs
	name  string
	title string
	blurb string // plain text, cut to six lines
}

pub fn (c ChampionLore) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(2, c.tabs.splash, champion_cut).draw(r)
	name := TextStyle{
		size:   64
		weight: 700
	}
	s.text(margin, 168, r.fonts.fit(c.name, name, champion_left - margin), name)
	title := TextStyle{
		size:  24
		color: muted
	}
	s.text(margin + 2, 206, r.fonts.fit(c.title, title, champion_left - margin), title)
	body := TextStyle{
		size: 22
	}
	lines := r.fonts.face(body).wrap(c.blurb, body.size, 600, 6)
	for i, line in lines {
		s.text(margin, 270 + i * 36, line, body)
	}
	return s
}

pub fn (c ChampionSummary) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

pub fn (c ChampionSkins) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

pub fn (c ChampionLore) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

pub const height_abilities = 800

pub struct Ability {
pub:
	icon    string
	key     string // 'P', 'Q', 'W', 'E', 'R'
	name    string
	desc    string // one or two lines
	cost    string // 'CD 7 S · 55–95 MANÁ', or 'PASIVA'
	passive bool
}

pub struct AbilitiesCard {
pub:
	command     string = '/abilities' // in the reader's language
	meta        string // 'AHRI · PARCHE 16.24'
	trace       string
	name        string
	square      string
	order_label string // 'Orden recomendado'
	order       string // 'Q › W › E' from our stats (#57); hidden when ''
	rows        []Ability
}

pub fn (c AbilitiesCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_abilities
	}.draw(r)
	rounded_image(mut s, margin, 94, 62, 10, c.square)
	name := TextStyle{
		size:   38
		weight: 700
	}
	name_y := if c.order == '' { 138.0 } else { 132.0 }
	s.text(130, name_y, r.fonts.fit(c.name, name, 700), name)
	if c.order != '' {
		order := TextStyle{
			family:   mono
			size:     min_mono
			weight:   500
			color:    coral
			tracking: tracking
			upper:    true
		}
		label := c.order_label + '   '
		s.text(130, 157, label, order)
		s.text(130 + r.fonts.width(label, order), 157, c.order, order)
	}
	for i, a in c.rows {
		if i >= 5 {
			break
		}
		ability_row(mut s, r, 186 + i * 104, a)
	}
	return s
}

fn ability_row(mut s Svg, r &Renderer, top f64, a Ability) {
	w := f64(width - 2 * margin)
	ult := a.key == 'R'
	s.rect(margin, top, w, 94,
		fill:         surface
		stroke:       if ult { coral } else { 'none' }
		stroke_width: if ult {
			2
		} else {
			0
		}
		rx:           12
	)
	rounded_image(mut s, margin + 16, top + 14, 66, 10, a.icon)
	badge := if ult { coral } else { violet }
	s.rect(margin + 62, top + 56, 28, 28, fill: badge, rx: 7)
	s.text(margin + 76, top + 77, a.key, TextStyle{
		family: mono
		size:   min_mono
		weight: 700
		anchor: .middle
	})
	cost := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    if a.passive { dim } else { text_color }
		tracking: tracking
		upper:    true
		anchor:   .end
	}
	right := margin + w - 20
	shown_cost := r.fonts.fit(a.cost, cost, 420)
	s.text(right, top + 34, shown_cost, cost)
	x := margin + 112.0
	title := TextStyle{
		size:   24
		weight: 700
	}
	room := right - r.fonts.width(shown_cost, cost) - 24 - x
	s.text(x, top + 36, r.fonts.fit(a.name, title, room), title)
	body := TextStyle{
		size:  min_text
		color: muted
	}
	lines := r.fonts.face(body).wrap(a.desc, body.size, math.min(720, w - 140), 2)
	for i, line in lines {
		s.text(x, top + 64 + i * 22, line, body)
	}
}

pub fn (c AbilitiesCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
