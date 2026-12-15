module render

import math

// The statistics cards (#56, #57, #58): /tierlist (1200 × 800), /bans and /best (1200 × 480),
// the three /build pages (1200 × 800, the third shared with /counters and /synergies) and the
// Lane Check DM (1200 × 675). Texts arrive translated and numbers formatted; images are files,
// '' when missing. Every card names the patch and bracket in the header and the sample in the
// footer.

pub const height_tierlist = 800
pub const height_bans = 480

// percent_color is green for a win rate above 50%, red below, white at 50%.
pub fn percent_color(rate f64) string {
	return if rate > 50.0 {
		win
	} else if rate < 50.0 {
		loss
	} else {
		text_color
	}
}

fn tier_fill(tier int) (string, string) {
	return match tier {
		0 { coral, '#FFFFFF' }
		1 { violet, '#FFFFFF' }
		2 { '#22305C', blue_team }
		else { '#2A2C48', muted }
	}
}

// tier_badge is a tier's square: S+ coral, S violet, A blue, B muted.
fn tier_badge(mut s Svg, x f64, y f64, w f64, h f64, tier int, label string, size f64) {
	fill, color := tier_fill(tier)
	s.rect(x, y, w, h, fill: fill, rx: 16)
	s.text(x + w / 2, y + h / 2 + size * 0.36, label, TextStyle{
		size:   size
		weight: 700
		color:  color
		anchor: .middle
	})
}

fn empty_note(mut s Svg, r &Renderer, y f64, note string) {
	st := TextStyle{
		size:   24
		color:  muted
		anchor: .middle
	}
	s.text(width / 2, y, r.fonts.fit(note, st, width - 2 * margin), st)
}

// TierChamp is one champion in a tier row.
pub struct TierChamp {
pub:
	square string
	rate   string // '53.4%'
	value  f64    // the win rate, for its color
}

pub struct TierRow {
pub:
	tier   int    // 0 S+ … 3 B
	label  string // 'S+'
	champs []TierChamp
}

pub struct TierListCard {
pub:
	command string = '/tierlist' // in the reader's language
	tabs    []string // the roles
	active  int
	meta    string // 'ESMERALDA+ · 16.23'
	rows    []TierRow
	more    string // '+{n}' on the last square of a full row
	empty   string // shown when no champion has enough games
	trace   string // the sample
}

const tier_row_top = 100.0
const tier_row_h = 136.0
const tier_row_pitch = 150.0
const tier_per_row = 6

pub fn (c TierListCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		tabs:    c.tabs
		active:  c.active
		meta:    c.meta
		trace:   c.trace
		height:  height_tierlist
	}.draw(r)
	if c.rows.all(it.champs.len == 0) {
		empty_note(mut s, r, 400, c.empty)
		return s
	}
	for i, row in c.rows#[..4] {
		top := tier_row_top + f64(i) * tier_row_pitch
		s.rect(margin, top, width - 2 * margin, tier_row_h, fill: surface, rx: 16)
		tier_badge(mut s, margin, top, 110, tier_row_h, row.tier, row.label, 52)
		mut shown := row.champs.clone()
		mut rest := 0
		if shown.len > tier_per_row {
			rest = shown.len - (tier_per_row - 1)
			shown = shown[..tier_per_row - 1].clone()
		}
		for j, ch in shown {
			x := 190.0 + f64(j) * 150
			rounded_image(mut s, x, top + 18, 72, 10, ch.square)
			s.text(x, top + 116, ch.rate, TextStyle{
				size:   20
				weight: 700
				color:  percent_color(ch.value)
			})
		}
		if rest > 0 {
			x := 190.0 + f64(tier_per_row - 1) * 150
			s.rect(x, top + 18, 72, 72, fill: surface2, rx: 10)
			s.text(x + 36, top + 62, c.more.replace('{n}', rest.str()), TextStyle{
				size:   22
				weight: 700
				color:  muted
				anchor: .middle
			})
		}
	}
	return s
}

pub fn (c TierListCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

// BanTile is one of the most banned champions.
pub struct BanTile {
pub:
	square string
	rate   string // '38%'
}

pub struct BansCard {
pub:
	command string = '/bans' // in the reader's language
	meta    string
	title   string // 'Most banned'
	tiles   []BanTile
	empty   string
	trace   string
}

const stat_tile_gap = 12.0
const stat_tile_w = (width - 2 * margin - 4 * stat_tile_gap) / 5

pub fn (c BansCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_bans
	}.draw(r)
	title := TextStyle{
		size:   44
		weight: 700
	}
	s.text(margin, 138, r.fonts.fit(c.title, title, width - 2 * margin), title)
	if c.tiles.len == 0 {
		empty_note(mut s, r, 290, c.empty)
		return s
	}
	for i, t in c.tiles#[..10] {
		x := margin + f64(i % 5) * (stat_tile_w + stat_tile_gap)
		y := 168.0 + f64(i / 5) * 122
		top3 := i < 3
		s.rect(x, y, stat_tile_w, 110, fill: surface, rx: 14)
		s.text(x + 16, y + 30, '#${i + 1}', TextStyle{
			...mono_label(if top3 { coral } else { dim })
			weight: 700
		})
		rounded_image(mut s, x + 16, y + 42, 54, 8, t.square)
		s.text(x + 84, y + 84, t.rate, TextStyle{
			size:   40
			weight: 700
			color:  if top3 { coral } else { text_color }
		})
	}
	return s
}

pub fn (c BansCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

// BestTile is one of the strongest champions of a role.
pub struct BestTile {
pub:
	square string
	name   string
	tier   int
	label  string // 'S+'
	rate   string // '53.4%'
	value  f64
	pick   string // 'PICK 12.1%'
	games  string // '4.1K GAMES'
}

pub struct BestCard {
pub:
	command string = '/best' // in the reader's language
	meta    string
	title   string // 'Strongest mid laners'
	tiles   []BestTile
	empty   string
	trace   string
}

pub fn (c BestCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_bans
	}.draw(r)
	title := TextStyle{
		size:   44
		weight: 700
	}
	s.text(margin, 138, r.fonts.fit(c.title, title, width - 2 * margin), title)
	if c.tiles.len == 0 {
		empty_note(mut s, r, 290, c.empty)
		return s
	}
	for i, t in c.tiles#[..5] {
		x := margin + f64(i) * (stat_tile_w + stat_tile_gap)
		y := 168.0
		s.rect(x, y, stat_tile_w, 232, fill: surface, rx: 14)
		rounded_image(mut s, x + 16, y + 16, 72, 10, t.square)
		tier_badge(mut s, x + stat_tile_w - 60, y + 16, 44, 44, t.tier, t.label, 22)
		name := TextStyle{
			size:   22
			weight: 700
		}
		s.text(x + 16, y + 118, r.fonts.fit(t.name, name, stat_tile_w - 32), name)
		s.text(x + 16, y + 166, t.rate, TextStyle{
			size:   40
			weight: 700
			color:  percent_color(t.value)
		})
		sub := mono_label(muted)
		s.text(x + 16, y + 194, r.fonts.fit(t.pick, sub, stat_tile_w - 32), sub)
		s.text(x + 16, y + 216, r.fonts.fit(t.games, sub, stat_tile_w - 32), sub)
	}
	return s
}

pub fn (c BestCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

// BuildTabs are what the three /build pages share.
pub struct BuildTabs {
pub:
	command string = '/build'
	labels  []string // 'Summary', 'Runes', 'Matchups'; empty for /counters and /synergies
	meta    string   // 'PATCH 16.23 · EMERALD+'
	splash  string
	trace   string
}

fn (t BuildTabs) frame(active int, cut_x f64, band int) Frame {
	return Frame{
		command: t.command
		tabs:    t.labels
		active:  active
		meta:    t.meta
		trace:   t.trace
		height:  height_build
		splash:  if cut_x > 0 { t.splash } else { '' }
		cut_x:   cut_x
		band:    band
	}
}

// BuildItem is an item with its place in the path.
pub struct BuildItem {
pub:
	icon  string
	order string // '1.º'
	name  string
}

pub struct BuildStat {
pub:
	label string
	value string
	color string
}

pub struct BuildSummary {
pub:
	tabs        BuildTabs
	name        string // 'Jinx'
	sub         string // 'ADC · 41.2K GAMES'
	tier        int
	tier_label  string      // 'S'; '' hides the badge (not ranked)
	stats       []BuildStat // win, pick, ban
	path_label  string      // 'CORE PATH'
	path        []BuildItem // three, or none
	path_note   string      // 'WIN RATE WITH THIS PATH · 56.8%'
	skill_label string      // 'SKILL ORDER'
	skills      string      // 'QWEQQRQEQEREEWW'; '' when unknown
	priority    string      // 'Q > W > E'
	prio_label  string      // 'PRIORITY'
	hard_label  string      // 'HARD AGAINST'
	hard        []string    // squares
	missing     string      // shown where the path or the skills have too few games
}

const skill_rows = [u8(`Q`), `W`, `E`, `R`]

fn section_label(mut s Svg, x f64, y f64, label string) {
	s.text(x, y, label, TextStyle{
		...mono_label(muted)
		size: 20
	})
}

fn missing_note(mut s Svg, r &Renderer, x f64, y f64, w f64, note string) {
	st := TextStyle{
		size:  20
		color: muted
	}
	s.text(x, y, r.fonts.fit(note, st, w), st)
}

pub fn (c BuildSummary) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(0, 620, 400).draw(r)
	name := TextStyle{
		size:   96
		weight: 700
	}
	s.text(margin, 185, r.fonts.fit(c.name, name, 560), name)
	sub := mono_label(muted)
	s.text(margin + 4, 222, r.fonts.fit(c.sub, sub, 520), sub)
	mut x := f64(margin)
	if c.tier_label != '' {
		tier_badge(mut s, margin, 250, 84, 84, c.tier, c.tier_label, 48)
		x += 108
	}
	for st in c.stats {
		s.text(x, 272, st.label, mono_label(muted))
		s.text(x, 315, st.value, TextStyle{
			size:   34
			weight: 700
			color:  if st.color != '' { st.color } else { text_color }
		})
		x += 150
	}
	// The core path.
	section_label(mut s, margin, 448, c.path_label)
	if c.path.len == 0 {
		missing_note(mut s, r, margin, 520, 520, c.missing)
	}
	for i, it in c.path#[..3] {
		ix := margin + f64(i) * 190
		rounded_image(mut s, ix, 462, 96, 12, it.icon)
		if i < 2 {
			s.path('M${num(ix + 106)} 498 L${num(ix + 120)} 510 L${num(ix + 106)} 522',
				stroke:       line_color
				stroke_width: 4
			)
		}
		s.text(ix, 584, it.order, mono_label(violet))
		item := TextStyle{
			size:   20
			weight: 500
		}
		s.text(ix, 612, r.fonts.fit(it.name, item, 176), item)
	}
	if c.path_note != '' && c.path.len > 0 {
		s.text(margin, 652, c.path_note, mono_label(win))
	}
	// The skill order: 15 levels.
	sx := 640.0
	section_label(mut s, sx, 448, c.skill_label)
	if c.skills == '' {
		missing_note(mut s, r, sx, 520, 500, c.missing)
	} else {
		pitch := (width - margin - (sx + 48)) / 15
		for k, key in skill_rows {
			y := 466.0 + f64(k) * 44
			color := if key == `R` { coral } else { violet }
			s.rect(sx, y, 36, 36, fill: color, rx: 8)
			s.text(sx + 18, y + 25, key.ascii_str(), TextStyle{
				size:   18
				weight: 700
				color:  '#FFFFFF'
				anchor: .middle
			})
			for lv in 0 .. 15 {
				cx := sx + 48 + f64(lv) * pitch
				on := lv < c.skills.len && c.skills[lv] == key
				s.rect(cx, y + 6, pitch - 4, 24, fill: if on { color } else { surface }, rx: 4)
			}
		}
		s.text(sx, 680, c.priority, TextStyle{
			size:   28
			weight: 700
		})
		s.text(sx + 144, 676, c.prio_label, mono_label(muted))
	}
	if c.hard.len > 0 {
		hx := 970.0
		s.text(hx, 652, c.hard_label, TextStyle{
			...mono_label(loss)
			weight: 700
		})
		for i, sq in c.hard#[..3] {
			rounded_image(mut s, hx + f64(i) * 40, 664, 32, 6, sq)
		}
	}
	return s
}

pub fn (c BuildSummary) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

// RuneChoice is one rune of a row: the chosen one is ringed, the others faded.
pub struct RuneChoice {
pub:
	icon   string
	chosen bool
}

pub struct RuneRow {
pub:
	runes []RuneChoice
	name  string // the chosen rune
}

pub struct RuneTreeView {
pub:
	icon string
	name string
	rows []RuneRow // primary: the keystones, then three rows; secondary: two rows
}

pub struct BuildRunes {
pub:
	tabs         BuildTabs
	name         string
	headline     string // 'MOST WINNING PAGE · 53.1% · USED IN 41%'
	primary      RuneTreeView
	secondary    RuneTreeView
	shards_label string
	shards       []string // short names: 'AS', 'ADP', 'HP'
	spells_label string   // 'SPELLS · 92%'
	spells       []string
	start_label  string
	start        []string
	boots_label  string
	boots        string
	alt_label    string // 'ALTERNATIVE'
	alt          string // '' hides the strip
	missing      string // shown when no page has enough games
}

pub fn (c BuildRunes) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(1, 1180, 0).draw(r)
	name := TextStyle{
		size:   44
		weight: 700
	}
	shown := r.fonts.fit(c.name, name, 360)
	s.text(margin, 136, shown, name)
	s.text(margin + r.fonts.width(shown, name) + 24, 132, r.fonts.fit(c.headline, mono_label(win),
		700), mono_label(win))
	if c.primary.rows.len == 0 {
		empty_note(mut s, r, 400, c.missing)
		return s
	}
	panel := Paint{
		fill:         surface
		stroke:       line_color
		stroke_width: 2
		rx:           18
	}
	s.rect(margin, 166, 420, 470, panel)
	rune_tree(mut s, r, margin + 24, 166, c.primary, true)
	s.rect(488, 166, 412, 300, panel)
	rune_tree(mut s, r, 512, 166, c.secondary, false)
	// Shards, spells, start and boots.
	s.rect(488, 486, 412, 150, panel)
	head := mono_label(muted)
	s.text(512, 518, c.shards_label, head)
	for i, sh in c.shards#[..3] {
		cx := 512.0 + f64(i) * 46
		s.rect(cx, 530, 40, 40, stroke: violet, stroke_width: 2, rx: 20)
		s.text(cx + 20, 555, sh, TextStyle{
			family: mono
			size:   11
			weight: 700
			anchor: .middle
		})
	}
	s.text(680, 518, c.spells_label, head)
	for i, sp in c.spells#[..2] {
		rounded_image(mut s, 680 + f64(i) * 50, 530, 44, 8, sp)
	}
	s.text(512, 604, c.start_label, head)
	for i, it in c.start#[..3] {
		rounded_image(mut s, 590 + f64(i) * 40, 584, 36, 6, it)
	}
	s.text(680, 604, c.boots_label, head)
	if c.boots != '' {
		rounded_image(mut s, 760, 584, 36, 6, c.boots)
	}
	if c.alt != '' {
		s.rect(margin, 656, 852, 56, fill: '#2A1620', stroke: coral, stroke_width: 2, rx: 14)
		label := TextStyle{
			...mono_label(coral)
			weight: 700
		}
		s.text(margin + 20, 690, c.alt_label, label)
		alt := TextStyle{
			size: 20
		}
		s.text(margin + 152, 691, r.fonts.fit(c.alt, alt, 680), alt)
	}
	return s
}

fn rune_tree(mut s Svg, r &Renderer, x f64, top f64, t RuneTreeView, primary bool) {
	if t.icon != '' {
		s.image(x, top + 22, 34, 34, t.icon, '')
	}
	s.text(x + 46, top + 48, t.name, TextStyle{
		size:   24
		weight: 700
	})
	mut y := top + 76
	for i, row in t.rows {
		big := primary && i == 0
		size := if big { 72.0 } else { 52.0 }
		faded := if big { 44.0 } else { 52.0 }
		pitch := if big { 84.0 } else { 64.0 }
		mut rx := x
		for rn in row.runes {
			if rn.chosen {
				if rn.icon != '' {
					s.image(rx, y, size, size, rn.icon, '')
				}
				s.rect(rx - 2, y - 2, size + 4, size + 4,
					stroke:       violet
					stroke_width: 3
					rx:           size / 2 + 2
				)
				rx += size + 8
			} else {
				if rn.icon != '' {
					s.image(rx + 4, y + (size - faded) / 2 + 4, faded - 8, faded - 8, rn.icon,
						'opacity="0.3"')
				}
				rx += faded + 8
			}
		}
		label := TextStyle{
			size:   20
			weight: 500
		}
		lx := x + if primary { 244.0 } else { 76.0 }
		two_lines(mut s, r, lx, y + size / 2 + 7, row.name, label, if primary { 150 } else { 290 })
		y += pitch + if big { 12.0 } else { 26.0 }
	}
}

// two_lines writes `text` on one line, or on two around the space that balances them best when
// it is too wide; the second line is fitted.
fn two_lines(mut s Svg, r &Renderer, x f64, y f64, text string, st TextStyle, w f64) {
	if r.fonts.width(text, st) <= w || !text.contains(' ') {
		s.text(x, y, r.fonts.fit(text, st, w), st)
		return
	}
	words := text.split(' ')
	mut best := 1
	mut best_gap := 1e9
	for k in 1 .. words.len {
		a := r.fonts.width(words[..k].join(' '), st)
		b := r.fonts.width(words[k..].join(' '), st)
		gap := math.abs(a - b)
		if a <= w && gap < best_gap {
			best, best_gap = k, gap
		}
	}
	s.text(x, y - 12, r.fonts.fit(words[..best].join(' '), st, w), st)
	s.text(x, y + 13, r.fonts.fit(words[best..].join(' '), st, w), st)
}

pub fn (c BuildRunes) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

// MatchRow is one matchup or duo.
pub struct MatchRow {
pub:
	square string
	name   string
	role   string
	rate   string // '46.1%'
	games  string // '1.9K GAMES'
}

pub struct MatchColumn {
pub:
	label string // 'HARD AGAINST'
	color string
	rows  []MatchRow
}

pub struct MatchupsCard {
pub:
	tabs       BuildTabs
	active     int // 2 on /build; /counters and /synergies have no tabs
	square     string
	name       string
	sub        string // 'ADC · WIN RATE BY LANE OPPONENT'
	head       string // 'WR · GAMES'
	columns    []MatchColumn
	empty      string // in a column with no rows
	note_label string // 'SAMPLE'
	note       string // '12 matchups under 400 games are hidden'
}

pub fn (c MatchupsCard) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(c.active, 0, 0).draw(r)
	rounded_image(mut s, margin, 96, 72, 12, c.square)
	name := TextStyle{
		size:   40
		weight: 700
	}
	s.text(136, 136, r.fonts.fit(c.name, name, 600), name)
	s.text(136, 162, r.fonts.fit(c.sub, mono_label(muted), 900), mono_label(muted))
	n := math.max(1, c.columns.len)
	gap := 20.0
	col_w := (width - 2 * margin - f64(n - 1) * gap) / f64(n)
	for i, col in c.columns {
		x := margin + f64(i) * (col_w + gap)
		s.rect(x, 190, col_w, 4, fill: col.color, rx: 2)
		label := TextStyle{
			...mono_label(col.color)
			weight: 700
		}
		s.text(x, 222, r.fonts.fit(col.label, label, col_w - 130), label)
		s.text(x + col_w, 222, c.head, TextStyle{
			...mono_label(dim)
			anchor: .end
		})
		if col.rows.len == 0 {
			s.rect(x, 236, col_w, 72, fill: surface, rx: 12)
			st := TextStyle{
				size:  18
				color: muted
			}
			s.text(x + 16, 279, r.fonts.fit(c.empty, st, col_w - 32), st)
		}
		for j, row in col.rows#[..5] {
			y := 236.0 + f64(j) * 84
			s.rect(x, y, col_w, 72, fill: surface, rx: 12)
			rounded_image(mut s, x + 12, y + 12, 48, 8, row.square)
			nm := TextStyle{
				size:   22
				weight: 700
			}
			s.text(x + 76, y + 33, r.fonts.fit(row.name, nm, col_w - 210), nm)
			s.text(x + 76, y + 58, row.role, mono_label(muted))
			s.text(x + col_w - 16, y + 38, row.rate, TextStyle{
				size:   28
				weight: 700
				color:  col.color
				anchor: .end
			})
			s.text(x + col_w - 16, y + 61, row.games, TextStyle{
				...mono_label(muted)
				size:   13
				anchor: .end
			})
		}
	}
	if c.note != '' {
		s.rect(margin, 672, width - 2 * margin, 52, fill: surface, rx: 12)
		label := TextStyle{
			...mono_label(coral)
			weight: 700
		}
		s.text(margin + 20, 704, c.note_label, label)
		note := TextStyle{
			size:  20
			color: muted
		}
		s.text(margin + 160, 705, r.fonts.fit(c.note, note, width - 2 * margin - 180), note)
	}
	return s
}

pub fn (c MatchupsCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

// LaneCheckCard is the DM sent when a game of a player who opted in starts (#58). Only what is
// known before the game: the public match history and the aggregates.
pub struct LaneCheckCard {
pub:
	title       string // 'Your game started'
	sub         string // 'SOLO/DUO · MID'
	mine        string // squares
	theirs      string
	vs          string // 'VS'
	opponent    string // the opponent's name
	line        string // 'D3 · SYLAS 48 GAMES 57%'
	rate_label  string // 'AHRI AGAINST SYLAS'
	rate        string // '53.2%'; '' when the matchup has too few games
	value       f64
	missing     string // instead of the rate
	runes_label string
	runes       []string // keystone, then the spells
	items_label string
	items       []string
	tip         string
	splash      string
	trace       string
}

pub fn (c LaneCheckCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: 'Lane Check · DM'
		trace:   c.trace
		splash:  c.splash
		cut_x:   960
	}.draw(r)
	title := TextStyle{
		size:   48
		weight: 700
	}
	s.text(margin, 136, r.fonts.fit(c.title, title, 760), title)
	s.text(margin + 2, 166, r.fonts.fit(c.sub, mono_label(muted), 760), mono_label(muted))
	rounded_image(mut s, margin, 192, 92, 12, c.mine)
	s.text(184, 254, c.vs, TextStyle{
		size:   32
		weight: 700
		color:  violet
		anchor: .middle
	})
	rounded_image(mut s, 224, 192, 92, 12, c.theirs)
	opp := TextStyle{
		size:   24
		weight: 700
	}
	s.text(340, 222, r.fonts.fit(c.opponent, opp, 420), opp)
	s.text(340, 252, r.fonts.fit(c.line, mono_label(muted), 420), mono_label(muted))
	s.text(margin, 330, r.fonts.fit(c.rate_label, mono_label(muted), 560), mono_label(muted))
	if c.rate == '' {
		st := TextStyle{
			size:  22
			color: muted
		}
		s.text(margin, 376, r.fonts.fit(c.missing, st, 600), st)
	} else {
		s.text(margin, 382, c.rate, TextStyle{
			size:   48
			weight: 700
			color:  percent_color(c.value)
		})
		bw := 330.0
		s.rect(230, 356, bw, 10, fill: loss, rx: 5)
		s.rect(230, 356, bw * math.max(0.0, math.min(1.0, c.value / 100)), 10, fill: win, rx: 5)
	}
	s.text(margin, 432, c.runes_label, mono_label(muted))
	for i, ic in c.runes#[..3] {
		rounded_image(mut s, margin + f64(i) * 56, 448, 48, 8, ic)
	}
	s.text(300, 432, c.items_label, mono_label(muted))
	for i, ic in c.items#[..3] {
		rounded_image(mut s, 300 + f64(i) * 56, 448, 48, 8, ic)
	}
	if c.tip != '' {
		s.rect(margin, 524, 600, 76, fill: '#2A1620', stroke: coral, stroke_width: 2, rx: 14)
		tip := TextStyle{
			size: 20
		}
		s.text(margin + 20, 569, r.fonts.fit(c.tip, tip, 560), tip)
	}
	return s
}

pub fn (c LaneCheckCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
