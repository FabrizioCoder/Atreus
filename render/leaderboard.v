module render

// The server leaderboard (#45): 1200 × 920. The first page has the podium (2-1-3, first taller
// with a violet edge) over rows 4 to 8; the next pages are rows only.

pub enum Move {
	no // the board does not compare weeks
	up
	down
	same
	new
}

pub struct BoardEntry {
pub:
	position int
	name     string
	tier     string // 'Maestro'; the podium's label
	value    string // the podium's big number: '287 LP', '61%', '15 partidas'
	detail   string // the row's middle column: 'Diamante IV · 0 LP'
	side     string // the row's mono column: 'WR 61%'
	move     Move
	moved    string // '+3', '-1'; the label for `same` and `new`
	emblem   string // files; '' draws nothing
	splash   string
	square   string
}

pub struct LeaderboardCard {
pub:
	command string       // '/leaderboard'
	meta    string       // 'Solo/Dúo · semana 48'
	title   string       // the server name
	sub     string       // '24 jugadores rastreados · cambio vs semana anterior'
	podium  []BoardEntry // the first page: the top three, in order
	rows    []BoardEntry
	empty   string // shown when nobody has a place
	trace   string
}

pub const board_first_rows = 5 // rows under the podium
pub const board_page_rows = 11 // rows on the next pages

const board_row_h = 48.0
const board_row_pitch = 56.0

pub fn (c LeaderboardCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_leaderboard
	}.draw(r)
	title := TextStyle{
		size:   48
		weight: 700
	}
	s.text(margin, 128, r.fonts.fit(c.title, title, width - 2 * margin), title)
	sub := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
	}
	s.text(margin, 160, r.fonts.fit(c.sub, sub, width - 2 * margin), sub)
	if c.podium.len == 0 && c.rows.len == 0 {
		empty := TextStyle{
			size:   28
			color:  muted
			anchor: .middle
		}
		s.text(width / 2, 460, r.fonts.fit(c.empty, empty, width - 2 * margin), empty)
		return s
	}
	// Second, first, third: first in the middle, the tallest.
	slots := [[1.0, 48, 237, 330], [0.0, 414, 207, 373], [2.0, 822, 256, 330]]
	for slot in slots {
		i := int(slot[0])
		if i < c.podium.len {
			podium_card(mut s, r, slot[1], slot[2], slot[3], 545, c.podium[i], i == 0)
		}
	}
	top := if c.podium.len > 0 { 564.0 } else { 196.0 }
	for k, e in c.rows {
		board_row(mut s, r, top + k * board_row_pitch, e, k % 2 == 0)
	}
	return s
}

fn podium_card(mut s Svg, r &Renderer, x f64, top f64, w f64, bottom f64, e BoardEntry, first bool) {
	h := bottom - top
	clip := s.id('podium')
	s.def('<clipPath id="${clip}"><rect x="${num(x)}" y="${num(top)}" width="${num(w)}" height="${num(h)}" rx="18"/></clipPath>')
	s.rect(x, top, w, h, fill: surface, rx: 18)
	if e.splash != '' {
		s.image(x, top, w, h, e.splash, 'clip-path="url(#${clip})"')
		shade := s.id('shade')
		s.def('<linearGradient id="${shade}" x1="0" x2="0" y1="0" y2="1"><stop offset="0" stop-color="${ink}" stop-opacity="0.35"/><stop offset="0.45" stop-color="${ink}" stop-opacity="0.45"/><stop offset="1" stop-color="${ink}" stop-opacity="0.96"/></linearGradient>')
		s.rect(x, top, w, h, fill: 'url(#${shade})', rx: 18)
	}
	if first {
		s.rect(x + 1.5, top + 1.5, w - 3, h - 3, stroke: violet, stroke_width: 3, rx: 17)
	}
	s.text(x + 24, top + 82, e.position.str(), TextStyle{
		size:   72
		weight: 700
	})
	if e.emblem != '' {
		s.image(x + w - 24 - 80, top + 18, 80, 80, e.emblem, '')
	}
	room := w - 48
	name := TextStyle{
		size:   28
		weight: 700
	}
	s.text(x + 24, bottom - 110, r.fonts.fit(e.name, name, room), name)
	tier := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
	}
	s.text(x + 24, bottom - 83, r.fonts.fit(e.tier, tier, room), tier)
	value := TextStyle{
		size:   36
		weight: 700
		color:  if first { violet } else { text_color }
	}
	mark_w := move_mark(mut s, r, x + w - 24, bottom - 41, e, true)
	s.text(x + 24, bottom - 41, r.fonts.fit(e.value, value, room - mark_w - 12), value)
}

fn board_row(mut s Svg, r &Renderer, top f64, e BoardEntry, shaded bool) {
	if shaded {
		s.rect(margin, top, width - 2 * margin, board_row_h, fill: surface, rx: 12)
	}
	base := top + board_row_h / 2 + 8
	s.text(80, base, e.position.str(), TextStyle{
		size:   22
		weight: 700
		color:  muted
		anchor: .middle
	})
	rounded_image(mut s, 112, top + 7, 34, 8, e.square)
	name := TextStyle{
		size:   22
		weight: 700
	}
	s.text(164, base, r.fonts.fit(e.name, name, 250), name)
	detail := TextStyle{
		size:  20
		color: muted
	}
	s.text(430, base - 1, r.fonts.fit(e.detail, detail, 320), detail)
	side := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    dim
		tracking: tracking
		upper:    true
	}
	s.text(780, base - 2, r.fonts.fit(e.side, side, 180), side)
	move_mark(mut s, r, 1060, base, e, false)
}

// move_mark draws the weekly movement ending at `right` and returns its width: a green up
// chevron and +n, a red down chevron and -n, or a muted label.
fn move_mark(mut s Svg, r &Renderer, right f64, base f64, e BoardEntry, big bool) f64 {
	match e.move {
		.no {
			return 0
		}
		.same, .new {
			st := TextStyle{
				family:   mono
				size:     min_mono
				weight:   500
				color:    if e.move == .new { violet } else { muted }
				tracking: tracking
				upper:    true
				anchor:   .end
			}
			s.text(right, base - 2, e.moved, st)
			return r.fonts.width(e.moved, st)
		}
		.up, .down {
			color := if e.move == .up { win } else { loss }
			st := TextStyle{
				size:   if big { 26 } else { 22 }
				weight: 700
				color:  color
				anchor: .end
			}
			s.text(right, base, e.moved, st)
			tw := r.fonts.width(e.moved, st)
			cw := if big { 24.0 } else { 20.0 }
			chevron(mut s, right - tw - 10 - cw / 2, base - st.size * 0.72, cw, color,
				e.move == .up)
			return tw + 10 + cw
		}
	}
}

pub fn (c LeaderboardCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
