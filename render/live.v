module render

import math

// The /live card (#33): the teams of a game being played, and their runes and bans. Two pages of
// 1200 × 780 that share the tab bar. Texts arrive translated; images are files, '' when missing.

pub struct LiveTabs {
pub:
	command string = '/live' // in the reader's language
	labels  []string // 'Equipos', 'Runas y bans'
	meta    string   // 'GRIETA · SOLO/DÚO'
	trace   string
}

fn (t LiveTabs) frame(active int) Frame {
	return Frame{
		command: t.command
		tabs:    t.labels
		active:  active
		meta:    t.meta
		trace:   t.trace
		height:  height_live
	}
}

// LivePlayer is one participant, as both pages draw them.
pub struct LivePlayer {
pub:
	square   string
	name     string // the player's game name
	sub      string // page 1: the role, or the champion when the role is unknown
	champion string // page 2
	emblem   string
	rank     string // 'E2 · 67 LP'; '' hides it
	wr       string // '58% · 141'; '' hides it
	wr_good  bool   // 55% or more: green
	keystone string
	tree     string // the secondary tree
	spell1   string
	spell2   string
	form     []bool // newest first; empty hides the pills
	me       bool
}

pub struct LiveTeam {
pub:
	title   string // 'Equipo azul'
	color   string
	players []LivePlayer
	bans    []string // files; '' for a missing ban
	average string   // 'Esmeralda II'; '' when no one is ranked
}

pub struct LiveTeams {
pub:
	tabs      LiveTabs
	status    string // 'EN PARTIDA'
	clock     string // '12:40'
	playing   string // 'Sombra Arcana está jugando Ahri'
	wr_label  string // 'WR campeón · partidas'
	avg_label string // 'Promedio'
	vs        string
	note      string // under the teams, when there are no ranks: '' hides it
	teams     []LiveTeam
}

pub struct LiveRunes {
pub:
	tabs        LiveTabs
	bans_label  string
	runes_label string // 'Runa clave · hechizos'
	form_label  string // 'Últimas 5'
	teams       []LiveTeam
	insight     string // coral line; '' hides it
}

const live_col_w = 535.0
const live_gap = 24.0

fn live_col_x(i int) f64 {
	return f64(margin) + f64(i) * (live_col_w + live_gap)
}

// live_one_line is the height under which a row has room for one line of text only.
const live_one_line = 46.0

// live_rows fits the longest team between `top` and `bottom`: 5 rows keep the design's 68 px,
// Arena's longer lists get smaller rows.
fn live_rows(teams []LiveTeam, top f64, bottom f64) (f64, f64) {
	mut n := 5
	for t in teams {
		n = math.max(n, t.players.len)
	}
	pitch := math.min(77.5, (bottom - top) / f64(n))
	return pitch, pitch - if pitch < 60 { 6 } else { 10 }
}

fn live_row_box(mut s Svg, x f64, top f64, h f64, me bool) {
	if me {
		s.rect(x, top, live_col_w, h, fill: violet, opacity: 0.14, rx: 12)
		s.rect(x + 1, top + 1, live_col_w - 2, h - 2, stroke: violet, stroke_width: 2, rx: 12)
	} else {
		s.rect(x, top, live_col_w, h, fill: surface, rx: 12)
	}
}

const live_name = TextStyle{
	size:   20
	weight: 700
}
const live_sub = TextStyle{
	family:   mono
	size:     min_mono
	weight:   500
	color:    muted
	tracking: tracking
	upper:    true
}
const live_head = TextStyle{
	family:   mono
	size:     min_mono
	weight:   500
	color:    dim
	tracking: tracking
	upper:    true
}

pub fn (c LiveTeams) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(0).draw(r)
	s.raw('<circle cx="${num(f64(margin) + 7)}" cy="105" r="7" fill="${coral}"/>')
	s.text(margin + 24, 112, c.status, TextStyle{
		family:   mono
		size:     20
		weight:   700
		color:    coral
		tracking: tracking
		upper:    true
	})
	hero := TextStyle{
		size:   72
		weight: 700
	}
	s.text(margin - 2, 180, c.clock, hero)
	px := f64(margin) + r.fonts.width(c.clock, hero) + 40
	sub := TextStyle{
		size:   26
		weight: 500
		color:  muted
	}
	s.text(px, 166, r.fonts.fit(c.playing, sub, width - margin - px), sub)
	pitch, h := live_rows(c.teams, 270, 660)
	for i, t in c.teams#[..2] {
		x := live_col_x(i)
		s.rect(x, 218, live_col_w, 4, fill: t.color, rx: 2)
		title := TextStyle{
			...live_head
			size:   20
			weight: 700
			color:  t.color
		}
		s.text(x, 255, r.fonts.fit(t.title, title, 250), title)
		s.text(x + live_col_w, 251, r.fonts.fit(c.wr_label, live_head, 270), TextStyle{
			...live_head
			anchor: .end
		})
		mut top := 270.0
		for p in t.players {
			live_team_row(mut s, r, x, top, h, p)
			top += pitch
		}
	}
	if c.note != '' {
		s.text(margin, 699, r.fonts.fit(c.note, live_head, width - 2 * margin), live_head)
	}
	// The average rank of each team, when someone in it is ranked.
	if c.teams.len >= 2 && (c.teams[0].average != '' || c.teams[1].average != '') {
		s.line(margin, 667, width - margin, 667, line_color, 1)
		s.text(margin, 699, c.avg_label, live_head)
		mut x := f64(margin) + r.fonts.width(c.avg_label, live_head) + 40
		for i, t in c.teams#[..2] {
			if i == 1 {
				vs := TextStyle{
					size:  20
					color: muted
				}
				s.text(x, 700, c.vs, vs)
				x += r.fonts.width(c.vs, vs) + 16
			}
			avg := TextStyle{
				size:   24
				weight: 700
				color:  t.color
			}
			text := if t.average == '' { '—' } else { t.average }
			s.text(x, 701, text, avg)
			x += r.fonts.width(text, avg) + 30
		}
	}
	return s
}

fn live_team_row(mut s Svg, r &Renderer, x f64, top f64, h f64, p LivePlayer) {
	live_row_box(mut s, x, top, h, p.me)
	mid := top + h / 2
	one_line := h < live_one_line
	sq := math.min(50.0, h - if one_line { 6 } else { 14 })
	rounded_image(mut s, x + 10, mid - sq / 2, sq, 8, p.square)
	nx := x + sq + 25
	right := x + live_col_w - 14
	// The rank sits at a fixed column; the name stops before it.
	rank_x := x + 285
	if one_line {
		s.text(nx, mid + 7, r.fonts.fit(p.name, live_name, rank_x - nx - 10), live_name)
		s.text(rank_x, mid + 6, r.fonts.fit(p.sub, live_sub, 150), live_sub)
	} else {
		s.text(nx, mid - 2, r.fonts.fit(p.name, live_name, rank_x - nx - 10), live_name)
		s.text(nx, mid + 22, r.fonts.fit(p.sub, live_sub, rank_x - nx - 10), live_sub)
	}
	num_style := TextStyle{
		size:   19
		weight: 500
	}
	if p.rank != '' {
		if p.emblem != '' {
			s.image(rank_x, mid - 22, 44, 44, p.emblem, '')
		}
		s.text(rank_x + 50, mid + 7, r.fonts.fit(p.rank, num_style, 120), num_style)
	}
	if p.wr != '' {
		s.text(right, mid + 7, p.wr, TextStyle{
			...num_style
			weight: 700
			color:  if p.wr_good { win } else { text_color }
			anchor: .end
		})
	}
}

pub fn (c LiveRunes) svg(r &Renderer) Svg {
	mut s := c.tabs.frame(1).draw(r)
	pitch, h := live_rows(c.teams, 244, 640)
	for i, t in c.teams#[..2] {
		x := live_col_x(i)
		// Modes without bans (ARAM, Arena) leave the row empty.
		if t.bans.len > 0 {
			s.text(x, 112, c.bans_label, TextStyle{
				...live_head
				weight: 700
				color:  t.color
			})
		}
		for bi, ban in t.bans#[..5] {
			bx := x + f64(bi) * 62
			if ban == '' {
				s.rect(bx, 126, 48, 48, fill: surface2, rx: 8)
				continue
			}
			s.raw('<g opacity="0.45">')
			rounded_image(mut s, bx, 126, 48, 8, ban)
			s.raw('</g>')
			s.line(bx + 4, 170, bx + 44, 130, loss, 3)
		}
		s.rect(x, 202, live_col_w, 4, fill: t.color, rx: 2)
		s.text(x + 75, 228, r.fonts.fit(c.runes_label, live_head, 300), live_head)
		s.text(x + live_col_w - 14, 228, c.form_label, TextStyle{
			...live_head
			anchor: .end
		})
		mut top := 244.0
		for p in t.players {
			live_rune_row(mut s, r, x, top, h, p)
			top += pitch
		}
	}
	if c.insight != '' {
		st := TextStyle{
			...live_head
			color: coral
		}
		s.text(margin, 666, r.fonts.fit(c.insight, st, width - 2 * margin), st)
	}
	return s
}

fn live_rune_row(mut s Svg, r &Renderer, x f64, top f64, h f64, p LivePlayer) {
	live_row_box(mut s, x, top, h, p.me)
	mid := top + h / 2
	sq := math.min(50.0, h - 14)
	rounded_image(mut s, x + 10, mid - sq / 2, sq, 8, p.square)
	// Keystone, round, with the secondary tree in its corner.
	ks := math.min(40.0, h - 24)
	if p.keystone != '' {
		s.image(x + 72, mid - ks / 2 - 4, ks, ks, p.keystone, '')
	}
	if p.tree != '' {
		s.image(x + 72 + ks - 12, mid + ks / 2 - 16, 20, 20, p.tree, '')
	}
	sp := math.min(36.0, h - 28)
	rounded_image(mut s, x + 138, mid - sp / 2, sp, 6, p.spell1)
	rounded_image(mut s, x + 178, mid - sp / 2, sp, 6, p.spell2)
	nx := x + 230
	pills_w := 90.0 // five pills of 14 and their gaps
	right := x + live_col_w - 20
	room := right - pills_w - nx - 12
	s.text(nx, mid - 2, r.fonts.fit(p.name, live_name, room), live_name)
	s.text(nx, mid + 22, r.fonts.fit(p.champion, live_sub, room), live_sub)
	if p.form.len > 0 {
		mut px := right - pills_w
		// Oldest on the left, newest on the right.
		for i := p.form.len - 1; i >= 0; i-- {
			s.rect(px, mid - 13, 14, 26, fill: if p.form[i] { win } else { loss }, rx: 4)
			px += 19
		}
	}
}

pub fn (c LiveTeams) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

pub fn (c LiveRunes) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
