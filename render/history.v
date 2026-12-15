module render

// The /history card (#31): 1200 × 900, a header band with the player and summary pills, then
// up to seven matches as rows.

pub enum PillKind {
	win     // green, filled
	neutral // outlined
	accent  // violet, filled
	hot     // coral, filled: /ultimatebravery's mode
}

pub struct Pill {
pub:
	text string
	kind PillKind
}

pub enum RowResult {
	win
	loss
	arena
}

pub struct HistoryRow {
pub:
	result   RowResult
	square   string   // file
	title    string   // 'Victoria', 'Arena'
	sub      string   // 'SOLO/DÚO · 28:10'
	main     string   // '8 / 2 / 11', '3.º lugar'
	main_sub string   // '9.5 KDA'; Arena: '8 / 6 / 5'
	detail   string   // '212 CS · 7.5'; Arena: 'con'
	mates    []string // Arena: the squares of the rest of the team, after `detail`
	items    []string
	lp       string // '+21'; '' when unknown
	lp_up    bool
	ago      string
}

pub struct HistoryCard {
pub:
	command string = '/history' // in the reader's language
	meta    string
	trace   string
	splash  string
	name    string
	tag     string
	pills   []Pill
	rows    []HistoryRow
	show_lp bool // false hides the LP column on every row
	empty   string
}

const history_band = 235
const history_row_top = 256.0
const history_row_pitch = 80.0
const history_row_h = 68.0

pub fn (c HistoryCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_history
		splash:  c.splash
		cut_x:   729
		band:    history_band
	}.draw(r)
	name := TextStyle{
		size:   52
		weight: 700
	}
	shown := r.fonts.fit(c.name, name, 560)
	s.text(margin, 137, shown, name)
	s.text(margin + r.fonts.width(shown, name) + 12, 134, c.tag, TextStyle{
		size:  26
		color: muted
	})
	mut px := f64(margin)
	for p in c.pills {
		px = pill(mut s, r, px, 160, p) + 22
	}
	if c.rows.len == 0 {
		s.text(margin, history_row_top + 40, c.empty, TextStyle{
			size:  22
			color: muted
		})
		return s
	}
	for i, row in c.rows {
		if i >= 7 {
			break
		}
		history_row(mut s, r, history_row_top + i * history_row_pitch, row, c.show_lp)
	}
	return s
}

const pill_text = TextStyle{
	family:   mono
	size:     min_mono
	weight:   700
	tracking: tracking
	upper:    true
}

fn pill_width(r &Renderer, p Pill) f64 {
	return r.fonts.width(p.text, pill_text) + 36
}

// pill draws a rounded label at (x, y) and returns its right edge.
fn pill(mut s Svg, r &Renderer, x f64, y f64, p Pill) f64 {
	st := TextStyle{
		...pill_text
		color: if p.kind == .win { ink } else { text_color }
	}
	w := pill_width(r, p)
	match p.kind {
		.win { s.rect(x, y, w, 35, fill: win, rx: 17.5) }
		.neutral {
			s.rect(x, y, w, 35, fill: surface, stroke: line_color, stroke_width: 1.5, rx: 17.5)
		}
		.accent { s.rect(x, y, w, 35, fill: violet, rx: 17.5) }
		.hot { s.rect(x, y, w, 35, fill: coral, rx: 17.5) }
	}
	s.text(x + 18, y + 23, p.text, st)
	return x + w
}

fn history_row(mut s Svg, r &Renderer, top f64, row HistoryRow, show_lp bool) {
	color := match row.result {
		.win { win }
		.loss { loss }
		.arena { coral }
	}
	s.rect(margin, top, width - 2 * margin, history_row_h, fill: surface, rx: 12)
	s.rect(margin, top, 6, history_row_h, fill: color, rx: 3)
	rounded_image(mut s, 71, top + 9, 50, 8, row.square)
	title := TextStyle{
		size:   24
		weight: 700
		color:  color
	}
	s.text(140, top + 31, r.fonts.fit(row.title, title, 190), title)
	s.text(140, top + 55, r.fonts.fit(row.sub, profile_label, 190), profile_label)
	main := TextStyle{
		size:   24
		weight: 700
	}
	s.text(340, top + 31, r.fonts.fit(row.main, main, 160), main)
	if row.main_sub != '' {
		s.text(340, top + 55, r.fonts.fit(row.main_sub, profile_label, 160), profile_label)
	}
	detail := TextStyle{
		size:  20
		color: muted
	}
	s.text(510, top + 41, r.fonts.fit(row.detail, detail, 155), detail)
	mut mx := 510 + r.fonts.width(row.detail, detail) + 10
	for mate in row.mates#[..2] {
		rounded_image(mut s, mx, top + 14, 40, 8, mate)
		mx += 46
	}
	for i in 0 .. 6 {
		file := if i < row.items.len { row.items[i] } else { '' }
		rounded_image(mut s, 676 + i * 42, top + 15, 38, 6, file)
	}
	if show_lp && row.lp != '' {
		lp_color := if row.lp_up { win } else { loss }
		chevron(mut s, 973, top + 27, 24, lp_color, row.lp_up)
		s.text(993, top + 42, row.lp, TextStyle{
			size:   26
			weight: 700
			color:  lp_color
		})
	}
	s.text(1130, top + 40, row.ago, TextStyle{
		...profile_label
		anchor: .end
	})
}

pub fn (c HistoryCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
