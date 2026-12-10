module render

// /scout (#50): 1200 × 800. A team header, one row per player (role, name, rank, three most
// played champions with their games, a tag), then the suggested bans in a coral strip.

pub const height_scout = 800

pub enum TagTone {
	coral  // one-trick
	green  // on a streak
	violet // aggressive
}

pub struct ScoutRow {
pub:
	role    string // 'Jungla'; '' when unknown
	name    string
	emblem  string
	rank    string // 'M · 120 LP'
	squares []string
	games   string // '140 · 22 · 9'
	tag     string // '' draws none
	tone    TagTone
	missing string // 'Sin datos': the lookups failed; the rest of the row is left out
}

pub struct ScoutBan {
pub:
	square string
	reason string // '140 partidas, 62%'
}

pub struct ScoutCard {
pub:
	command   string   // '/scout'
	meta      string   // '5 jugadores · LAN'
	title     string   // the team
	sub       string   // 'Promedio Diamante IV · 58% WR últimas 20'
	headers   []string // role · player, rank, most played, tag
	rows      []ScoutRow
	ban_label string
	bans      []ScoutBan
	trace     string
}

const scout_row_top = 220.0
const scout_row_h = 68.0
const scout_row_pitch = 78.0

fn mono_label(color string) TextStyle {
	return TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    color
		tracking: tracking
		upper:    true
	}
}

pub fn (c ScoutCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_scout
	}.draw(r)
	title := TextStyle{
		size:   48
		weight: 700
	}
	s.text(margin, 132, r.fonts.fit(c.title, title, width - 2 * margin), title)
	sub := mono_label(muted)
	s.text(margin + 2, 164, r.fonts.fit(c.sub, sub, width - 2 * margin), sub)
	head := mono_label(muted)
	xs := [margin, 412.0, 628.0]
	for i, h in c.headers {
		if i < 3 {
			s.text(xs[i], 206, h, head)
		} else {
			s.text(width - margin, 206, h, TextStyle{ ...head, anchor: .end })
		}
	}
	for i, row in c.rows {
		scout_row(mut s, r, scout_row_top + i * scout_row_pitch, row)
	}
	// The bans strip.
	top := 620.0
	s.rect(margin, top, width - 2 * margin, scout_row_h, fill: coral, opacity: 0.1, rx: 16)
	s.rect(margin + 1, top + 1, width - 2 * margin - 2, scout_row_h - 2,
		stroke:       coral
		stroke_width: 2
		rx:           15
	)
	label := TextStyle{
		...mono_label(coral)
		weight: 700
	}
	s.text(66, top + 41, r.fonts.fit(c.ban_label, label, 220), label)
	reason := TextStyle{
		size:  18
		color: text_color
	}
	for i, b in c.bans {
		x := 296 + i * 285.0
		rounded_image(mut s, x, top + 11, 46, 8, b.square)
		s.text(x + 58, top + 41, r.fonts.fit(b.reason, reason, 215), reason)
	}
	return s
}

fn scout_row(mut s Svg, r &Renderer, top f64, row ScoutRow) {
	s.rect(margin, top, width - 2 * margin, scout_row_h, fill: surface, rx: 14)
	mid := top + scout_row_h / 2
	role := TextStyle{
		...mono_label(violet)
		weight: 700
	}
	s.text(64, mid + 6, r.fonts.fit(row.role, role, 100), role)
	name := TextStyle{
		size:   22
		weight: 700
	}
	s.text(176, mid + 8, r.fonts.fit(row.name, name, 220), name)
	if row.missing != '' {
		missing := TextStyle{
			size:  18
			color: dim
		}
		s.text(412, mid + 7, row.missing, missing)
		return
	}
	if row.emblem != '' {
		s.image(404, mid - 25, 50, 50, row.emblem, '')
	}
	rank := TextStyle{
		size:   18
		weight: 500
	}
	s.text(460, mid + 7, r.fonts.fit(row.rank, rank, 160), rank)
	for i, sq in row.squares {
		rounded_image(mut s, 628 + i * 58.0, mid - 23, 46, 8, sq)
	}
	games := mono_label(muted)
	s.text(812, mid + 6, r.fonts.fit(row.games, games, 140), games)
	if row.tag == '' {
		return
	}
	pill := TextStyle{
		...mono_label(if row.tone == .violet { text_color } else { ink })
		weight: 700
		anchor: .middle
	}
	w := r.fonts.width(row.tag, pill) + 36
	x := width - margin - 16 - w
	fill := match row.tone {
		.coral { coral }
		.green { win }
		.violet { violet }
	}
	s.rect(x, mid - 18, w, 36, fill: fill, rx: 18)
	s.text(x + w / 2, mid + 6, row.tag, pill)
}

pub fn (c ScoutCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
