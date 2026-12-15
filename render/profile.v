module render

// The /profile card (#29): three pages of 1200 × 675 that share the tab bar. Every text arrives
// translated and every number formatted; images are files from the Data Dragon store, '' when
// missing (a blank tile is drawn).

// RankView is one ranked queue as the cards show it.
pub struct RankView {
pub:
	queue    string // 'Solo/Dúo'
	tier     string // 'Esmeralda II', 'Maestro', or the unranked text
	lp       string // '67'
	lp_unit  string // 'LP'
	record   string // '142V · 118D'
	winrate  string // '54.6%'
	wins     int
	losses   int
	emblem   string // file; '' draws nothing
	unranked bool
}

// ChampionStat is a champion square with its numbers: page 1 shows the square and the points,
// page 3 the whole row.
pub struct ChampionStat {
pub:
	name     string
	square   string // file
	points   string // '412k'
	games    string
	winrate  f64 // 0..1
	wr_label string
	kda      string
	cs_min   string
	mastery  string // 'M10'
	main     bool
}

pub struct ProfileTabs {
pub:
	command string = '/profile' // in the reader's language
	labels  []string // the three page names
	meta    string   // drawn on page 1 only: 'LAN · PARCHE 16.23'
	trace   string
	splash  string
}

// ProfileSummary is page 1.
pub struct ProfileSummary {
pub:
	tabs          ProfileTabs
	icon          string
	level         string // 'NV 412'
	name          string
	tag           string // '#LAN'
	sub           string // 'MID · HACE 2 H'
	rank          RankView
	mastery_label string
	mastery       []ChampionStat // the first three are drawn
	form_label    string         // 'Forma · últimas 10'
	form          []bool         // newest first; true = win
	form_record   string         // '7V 3D'
	form_streak   string         // '· racha de 2'
	no_games      string         // shown when form is empty
}

// ProfileRanked is page 2.
pub struct ProfileRanked {
pub:
	tabs          ProfileTabs
	solo          RankView
	flex          RankView
	graph_label   string
	graph         LpGraph
	seasons_label string
	seasons       []Season
}

pub struct Season {
pub:
	label string // '2024 · S3'
	tier  string // 'Oro I'
}

// LpGraph is the ranked LP over time on one scale where each division is 100 points, so a
// promotion draws as a continuous line.
pub struct LpGraph {
pub:
	values []f64   // oldest first
	guides []Guide // horizontal lines with their label
	peak   string  // 'Pico: Esmeralda I · 34 LP'
	empty  string  // shown instead when there are fewer than 2 points
}

pub struct Guide {
pub:
	value f64
	label string // 'E2'
}

// ProfileChampions is page 3.
pub struct ProfileChampions {
pub:
	tabs    ProfileTabs
	headers []string // champion, games, win rate, KDA, CS/min, mastery
	main    string   // 'MAIN'
	rows    []ChampionStat
	empty   string
}

const profile_label = TextStyle{
	family:   mono
	size:     min_mono
	weight:   500
	color:    muted
	tracking: tracking
	upper:    true
}

fn profile_frame(r &Renderer, t ProfileTabs, active int, cut_x f64) Svg {
	return Frame{
		command: t.command
		tabs:    t.labels
		active:  active
		meta:    if active == 0 { t.meta } else { '' }
		trace:   t.trace
		splash:  t.splash
		cut_x:   cut_x
	}.draw(r)
}

// rounded_image draws a file clipped to a rounded square, or a blank tile.
fn rounded_image(mut s Svg, x f64, y f64, size f64, rx f64, file string) {
	if file == '' {
		s.rect(x, y, size, size, fill: surface2, rx: rx)
		return
	}
	clip := s.id('clip')
	s.def('<clipPath id="${clip}"><rect x="${num(x)}" y="${num(y)}" width="${num(size)}" height="${num(size)}" rx="${num(rx)}"/></clipPath>')
	s.image(x, y, size, size, file, 'clip-path="url(#${clip})"')
}

// wl_bar is the win/loss bar: wins in green over losses in red.
fn wl_bar(mut s Svg, x f64, y f64, w f64, h f64, wins int, losses int) {
	total := wins + losses
	s.rect(x, y, w, h, fill: if total == 0 { surface2 } else { loss }, rx: h / 2)
	if total > 0 && wins > 0 {
		s.rect(x, y, w * f64(wins) / f64(total), h, fill: win, rx: h / 2)
	}
}

fn rate_color(rate f64) string {
	return if rate >= 0.5 { win } else { loss }
}

fn win_rate(wins int, losses int) f64 {
	return if wins + losses == 0 { 0 } else { f64(wins) / f64(wins + losses) }
}

// rank_block draws a queue: emblem, label, tier, LP, bar and record. `big` is page 1's panel.
fn rank_block(mut s Svg, r &Renderer, x f64, y f64, w f64, h f64, v RankView, big bool) {
	s.rect(x, y, w, h, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 20)
	emblem := if big { 180.0 } else { 110.0 }
	ex := x + if big { 14.0 } else { 11.0 }
	if v.emblem != '' {
		s.image(ex, y + (h - emblem) / 2, emblem, emblem, v.emblem, '')
	} else {
		// Unranked, or the emblem is missing: an empty ring where it would be.
		s.raw('<circle cx="${num(ex + emblem / 2)}" cy="${num(y + h / 2)}" r="${num(emblem * 0.3)}" fill="none" stroke="${surface2}" stroke-width="${num(emblem / 18)}"/>')
	}
	tx := x + if big { 208.0 } else { 131.0 }
	room := x + w - 24 - tx
	s.text(tx, y + if big { 45.0 } else { 31.0 }, r.fonts.fit(v.queue, profile_label, room),
		profile_label)
	tier := TextStyle{
		size:   if big { 40 } else { 32 }
		weight: 700
		color:  if v.unranked { muted } else { text_color }
	}
	s.text(tx, y + if big { 93.0 } else { 64.0 }, r.fonts.fit(v.tier, tier, room), tier)
	if v.unranked {
		return
	}
	if big {
		lp := TextStyle{
			size:   56
			weight: 700
			color:  violet
		}
		s.text(tx, y + 143, v.lp, lp)
		s.text(tx + r.fonts.width(v.lp, lp) + 8, y + 143, v.lp_unit, TextStyle{
			size:   22
			weight: 500
		})
	} else {
		s.text(tx, y + 95, '${v.lp} ${v.lp_unit}', TextStyle{
			size:   26
			weight: 700
			color:  violet
		})
	}
	bar_y := y + if big { 164.0 } else { 108.0 }
	wl_bar(mut s, tx, bar_y, room, if big { 9 } else { 7 }, v.wins, v.losses)
	rec_y := y + if big { 196.0 } else { 136.0 }
	rate := TextStyle{
		size:   if big { 22 } else { 18 }
		weight: 700
		color:  rate_color(win_rate(v.wins, v.losses))
		anchor: .end
	}
	rate_w := r.fonts.width(v.winrate, rate)
	s.text(tx, rec_y, r.fonts.fit(v.record, profile_label, room - rate_w - 12), profile_label)
	s.text(tx + room, rec_y, v.winrate, rate)
}

pub fn (p ProfileSummary) svg(r &Renderer) Svg {
	mut s := profile_frame(r, p.tabs, 0, 834)
	// Identity: the icon with the level pill over its bottom edge, then Riot ID, tag and role.
	rounded_image(mut s, 49, 105, 104, 20, p.icon)
	s.rect(49, 105, 104, 104, fill: 'none', stroke: violet, stroke_width: 3, rx: 20)
	pill := TextStyle{
		family:   mono
		size:     min_mono
		weight:   700
		tracking: tracking
		anchor:   .middle
		upper:    true
	}
	pill_w := r.fonts.width(p.level, pill) + 26
	s.rect(101 - pill_w / 2, 195, pill_w, 33, fill: violet, rx: 16.5)
	s.text(101, 217, p.level, pill)
	name := TextStyle{
		size:   52
		weight: 700
	}
	s.text(177, 161, r.fonts.fit(p.name, name, 834 - 60 - 177), name)
	tag := TextStyle{
		size:  26
		color: muted
	}
	s.text(177, 196, p.tag, tag)
	sub_x := 177 + r.fonts.width(p.tag, tag) + 24
	s.text(sub_x, 195, r.fonts.fit(p.sub, profile_label, 834 - 60 - sub_x), profile_label)
	rank_block(mut s, r, 49, 239, 518, 210, p.rank, true)
	// Mastery: the top three champions.
	s.text(49, 493, r.fonts.fit(p.mastery_label, profile_label, 260), profile_label)
	for i, c in p.mastery {
		if i >= 3 {
			break
		}
		x := 49 + i * 80
		rounded_image(mut s, x, 506, 64, 10, c.square)
		s.text(x, 596, c.points, TextStyle{
			size:   20
			weight: 700
		})
	}
	// Form: the last ten results, the oldest on the left.
	s.text(340, 493, r.fonts.fit(p.form_label, profile_label, 834 - 60 - 340), profile_label)
	if p.form.len == 0 {
		s.text(340, 540, r.fonts.fit(p.no_games, TextStyle{ size: 20, color: muted }, 400),
			TextStyle{ size: 20, color: muted })
		return s
	}
	shown := if p.form.len > 10 { p.form[..10] } else { p.form }
	for i, won in shown.reverse() {
		s.rect(340 + i * 24, 506, 18, 46, fill: if won { win } else { loss }, rx: 4)
	}
	rec := TextStyle{
		size:   26
		weight: 700
	}
	s.text(340, 594, p.form_record, rec)
	streak := TextStyle{
		size:  20
		color: muted
	}
	sx := 340 + r.fonts.width(p.form_record, rec) + 12
	s.text(sx, 594, r.fonts.fit(p.form_streak, streak, 834 - 60 - sx), streak)
	return s
}

pub fn (p ProfileRanked) svg(r &Renderer) Svg {
	mut s := profile_frame(r, p.tabs, 1, 1206)
	rank_block(mut s, r, 49, 101, 394, 148, p.solo, false)
	rank_block(mut s, r, 461, 101, 394, 148, p.flex, false)
	s.text(49, 292, r.fonts.fit(p.graph_label, profile_label, 810), profile_label)
	s.rect(49, 307, 810, 208, fill: surface, rx: 20)
	p.graph.draw(mut s, r, 72, 330, 764, 168)
	if p.seasons.len == 0 {
		return s
	}
	s.text(49, 556, r.fonts.fit(p.seasons_label, profile_label, 810), profile_label)
	lbl := TextStyle{
		...profile_label
		color:    dim
		tracking: 0 // the chips are narrow; the tier must fit
	}
	tier := TextStyle{
		size:   18
		weight: 700
	}
	for i, season in p.seasons {
		if i >= 4 {
			break
		}
		x := 49 + i * 206
		s.rect(x, 566, 192, 40, fill: surface, rx: 8)
		s.text(x + 12, 591, season.label, lbl)
		lx := x + 12 + r.fonts.width(season.label, lbl) + 10
		s.text(lx, 592, r.fonts.fit(season.tier, tier, x + 182 - lx), tier)
	}
	return s
}

// draw puts the graph in the box at (x, top) of w × h: guides, the area under the line, the
// line, the peak in coral and today in white.
fn (g LpGraph) draw(mut s Svg, r &Renderer, x f64, top f64, w f64, h f64) {
	if g.values.len < 2 {
		st := TextStyle{
			size:   20
			color:  muted
			anchor: .middle
		}
		s.text(x + w / 2, top + h / 2, r.fonts.fit(g.empty, st, w), st)
		return
	}
	mut lo := g.values[0]
	mut hi := g.values[0]
	for v in g.values {
		lo = if v < lo { v } else { lo }
		hi = if v > hi { v } else { hi }
	}
	for gd in g.guides {
		lo = if gd.value < lo { gd.value } else { lo }
		hi = if gd.value > hi { gd.value } else { hi }
	}
	if hi - lo < 1 {
		hi = lo + 1
	}
	plot_top := top + 26 // room for the peak label
	plot_h := h - 26
	step := w / f64(g.values.len - 1)
	guide := TextStyle{
		...profile_label
		color:  dim
		anchor: .end
	}
	for gd in g.guides {
		gy := lp_y(gd.value, lo, hi, plot_top, plot_h)
		s.line(x, gy, x + w, gy, line_color, 1)
		s.text(x + w - 34, gy - 12, gd.label, guide)
	}
	mut pts := []string{}
	mut peak := 0
	for i, v in g.values {
		pts << '${num(x + i * step)} ${num(lp_y(v, lo, hi, plot_top, plot_h))}'
		if v >= g.values[peak] {
			peak = i
		}
	}
	area := s.id('area')
	s.def('<linearGradient id="${area}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${violet}" stop-opacity="0.4"/><stop offset="1" stop-color="${violet}" stop-opacity="0"/></linearGradient>')
	bottom := plot_top + plot_h
	s.path('M${num(x)} ${num(bottom)} L${pts.join(' L')} L${num(x + (g.values.len - 1) * step)} ${num(bottom)} Z',
		fill: 'url(#${area})'
	)
	s.path('M${pts.join(' L')}',
		stroke:       violet
		stroke_width: 3.5
		extra:        'stroke-linejoin="round" stroke-linecap="round"'
	)
	s.raw('<circle cx="${num(x + peak * step)}" cy="${num(lp_y(g.values[peak], lo, hi, plot_top, plot_h))}" r="8" fill="${coral}"/>')
	last := g.values.len - 1
	s.raw('<circle cx="${num(x + last * step)}" cy="${num(lp_y(g.values[last], lo, hi, plot_top, plot_h))}" r="7" fill="${text_color}" stroke="${ink}" stroke-width="3"/>')
	peak_style := TextStyle{
		size:   20
		weight: 700
		color:  coral
		anchor: .end
	}
	s.text(x + w, top + 4, r.fonts.fit(g.peak, peak_style, w), peak_style)
}

fn lp_y(v f64, lo f64, hi f64, top f64, h f64) f64 {
	return top + h - (v - lo) / (hi - lo) * h
}

pub fn (p ProfileChampions) svg(r &Renderer) Svg {
	mut s := profile_frame(r, p.tabs, 2, 1272)
	cols := [49.0, 356, 470, 660, 760, 860]
	head := TextStyle{
		...profile_label
		color: dim
	}
	for i, h in p.headers {
		if i < cols.len {
			s.text(cols[i] + if i == 0 { 10.0 } else { 0.0 }, 117, h, head)
		}
	}
	if p.rows.len == 0 {
		s.text(59, 190, p.empty, TextStyle{
			size:  22
			color: muted
		})
		return s
	}
	name := TextStyle{
		size:   23
		weight: 700
	}
	main := TextStyle{
		...profile_label
		weight: 700
		color:  coral
	}
	value := TextStyle{
		size:   22
		weight: 500
	}
	for i, c in p.rows {
		if i >= 7 {
			break
		}
		top := 132.0 + i * 64
		mid := top + 28
		if i % 2 == 0 {
			s.rect(49, top, 899, 56, fill: surface, rx: 12)
		}
		rounded_image(mut s, 59, mid - 21, 42, 8, c.square)
		main_w := if c.main { r.fonts.width(p.main, main) + 12 } else { 0.0 }
		shown := r.fonts.fit(c.name, name, 356 - 16 - 116 - main_w)
		s.text(116, mid + 8, shown, name)
		if c.main {
			s.text(116 + r.fonts.width(shown, name) + 12, mid + 7, p.main, main)
		}
		s.text(356, mid + 8, c.games, value)
		s.rect(470, mid - 3, 100, 7, fill: surface2, rx: 3.5)
		rate := if c.winrate < 0 {
			0.0
		} else if c.winrate > 1 {
			1.0
		} else {
			c.winrate
		}
		if rate > 0 {
			s.rect(470, mid - 3, 100 * rate, 7, fill: rate_color(rate), rx: 3.5)
		}
		s.text(582, mid + 7, c.wr_label, TextStyle{
			size:   20
			weight: 700
			color:  rate_color(rate)
		})
		s.text(660, mid + 8, c.kda, value)
		s.text(760, mid + 8, c.cs_min, value)
		s.text(860, mid + 1, c.mastery, TextStyle{
			size:   20
			weight: 700
			color:  violet
		})
		s.text(860, mid + 21, c.points, TextStyle{
			...profile_label
			color: muted
		})
	}
	return s
}

pub fn (p ProfileSummary) render(r &Renderer) !Image {
	return r.png(p.svg(r).str())
}

pub fn (p ProfileRanked) render(r &Renderer) !Image {
	return r.png(p.svg(r).str())
}

pub fn (p ProfileChampions) render(r &Renderer) !Image {
	return r.png(p.svg(r).str())
}
