module render

import math

// The /rank card (#30): 1200 × 480, one queue as the hero and the other queues as compact rows.
// With a queue filter the rows are left out.

pub const height_rank = 480

pub struct RankCard {
pub:
	command string = '/rank' // in the reader's language
	meta    string // 'TODAS LAS COLAS · LAN'
	trace   string
	splash  string
	hero    RankView
	others  []RankView // drawn as rows below the hero; at most two
	none    string     // the win rate of an unranked queue: '—'
}

const rank_hero_x = 310.0
const rank_bar_w = 420.0

pub fn (c RankCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_rank
		splash:  c.splash
		cut_x:   1101
	}.draw(r)
	v := c.hero
	if v.emblem != '' {
		s.image(35, 92, 250, 250, v.emblem, '')
	} else {
		s.raw('<circle cx="160" cy="217" r="76" fill="none" stroke="${surface2}" stroke-width="12"/>')
	}
	x := rank_hero_x
	room := 1101 - 120 - x
	s.text(x, 120, r.fonts.fit(v.queue, profile_label, room), profile_label)
	tier := TextStyle{
		size:   60
		weight: 700
		color:  if v.unranked { muted } else { text_color }
	}
	s.text(x, 187, r.fonts.fit(v.tier, tier, room), tier)
	if !v.unranked {
		lp := TextStyle{
			size:   60
			weight: 700
			color:  violet
		}
		s.text(x, 259, v.lp, lp)
		s.text(x + r.fonts.width(v.lp, lp) + 8, 259, v.lp_unit, TextStyle{
			size:   24
			weight: 500
		})
		wl_bar(mut s, x, 287, rank_bar_w, 11, v.wins, v.losses)
		rate := TextStyle{
			size:   28
			weight: 700
			color:  rate_color(win_rate(v.wins, v.losses))
			anchor: .end
		}
		s.text(x + rank_bar_w, 326, v.winrate, rate)
		rec := TextStyle{
			...profile_label
			size: 18
		}
		s.text(x, 325, r.fonts.fit(v.record, rec, rank_bar_w - r.fonts.width(v.winrate, rate) - 16),
			rec)
	}
	for i, o in c.others {
		if i >= 2 {
			break
		}
		rank_row(mut s, r, 48 + i * 401, 356, 379, 56, o, c.none)
	}
	return s
}

// rank_row is a compact queue: emblem, queue, tier and LP, win rate.
fn rank_row(mut s Svg, r &Renderer, x f64, y f64, w f64, h f64, v RankView, none_text string) {
	s.rect(x, y, w, h, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 12)
	if v.emblem != '' && !v.unranked {
		s.image(x + 7, y + 5, 46, 46, v.emblem, '')
	}
	mid := y + h / 2
	label := r.fonts.fit(v.queue, profile_label, 120)
	s.text(x + 66, mid + 6, label, profile_label)
	value_x := math.max(x + 150, x + 66 + r.fonts.width(label, profile_label) + 18)
	rate := TextStyle{
		size:   20
		weight: 700
		color:  if v.unranked { muted } else { rate_color(win_rate(v.wins, v.losses)) }
		anchor: .end
	}
	shown_rate := if v.unranked { none_text } else { v.winrate }
	s.text(x + w - 16, mid + 7, shown_rate, rate)
	value := TextStyle{
		size:   20
		weight: 700
		color:  if v.unranked { muted } else { text_color }
	}
	text := if v.unranked || v.lp == '' { v.tier } else { '${v.tier} · ${v.lp} ${v.lp_unit}' }
	room := x + w - 16 - r.fonts.width(shown_rate, rate) - 12 - value_x
	s.text(value_x, mid + 7, r.fonts.fit(text, value, room), value)
}

pub fn (c RankCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
