module render

// The live panel (#47): 1200 × 675, one message per server whose image is replaced as games
// start and end. Who is playing now, one row per person (players in the same game share a row),
// then the latest results with the LP they moved.

pub struct PanelGame {
pub:
	names   string // 'Pólvora · Farol Verde'
	queue   string // 'Flex · dúo'
	elapsed string // '12:40'; '' while the game loads
	square  string // the champion's square; '' draws a blank tile
	member  bool   // a linked server member: outlined in coral
}

pub struct PanelResult {
pub:
	name   string
	detail string // 'Victoria · Esmeralda II 67 LP'
	change string // '+20', '-18'; '' draws nothing
	up     bool   // the change is a gain
	square string
}

pub struct LivePanelCard {
pub:
	channel      string // '#en-vivo'
	updated      string // 'Actualizado 21:42'
	title        string // '3 jugando ahora'
	playing_now  bool   // the dot is coral while anyone plays
	more         string // '+2 más' when some games were left out
	playing      []PanelGame
	recent_label string // 'Hace poco'
	recent       []PanelResult
	empty        string // when there are no recent results
	trace        string
}

pub const panel_games = 3 // game rows at most

const panel_game_top = 157.0
const panel_game_h = 66.0
const panel_game_pitch = 78.0
const panel_result_pitch = 56.0
const panel_bottom = 600.0 // results end above the footer rule
const panel_square = 42.0

// panel_recent_label_y is where the results start: under the game rows, or under the title
// when nobody plays.
fn panel_recent_label_y(games int) f64 {
	if games == 0 {
		return 200
	}
	return panel_game_top + (games - 1) * panel_game_pitch + panel_game_h + 36
}

// panel_results is how many results fit under `games` game rows.
pub fn panel_results(games int) int {
	room := panel_bottom - (panel_recent_label_y(games) + 22) - panel_square
	return int(room / panel_result_pitch) + 1
}

pub fn (c LivePanelCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.channel
		meta:    c.updated
		trace:   c.trace
	}.draw(r)
	s.rect(48, 104, 16, 16, fill: if c.playing_now { coral } else { dim }, rx: 8)
	title := TextStyle{
		size:   40
		weight: 700
	}
	more := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
		anchor:   .end
	}
	more_w := if c.more == '' { 0.0 } else { r.fonts.width(c.more, more) + 24 }
	if c.more != '' {
		s.text(width - margin, 128, c.more, more)
	}
	s.text(76, 132, r.fonts.fit(c.title, title, width - 2 * margin - 28 - more_w), title)
	for i, g in c.playing {
		panel_game(mut s, r, panel_game_top + i * panel_game_pitch, g)
	}
	label_y := panel_recent_label_y(c.playing.len)
	s.text(margin, label_y, c.recent_label, TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
	})
	if c.recent.len == 0 {
		empty := TextStyle{
			size:  20
			color: muted
		}
		s.text(margin, label_y + 44, r.fonts.fit(c.empty, empty, width - 2 * margin), empty)
		return s
	}
	for i, e in c.recent {
		panel_result(mut s, r, label_y + 22 + i * panel_result_pitch, e)
	}
	return s
}

fn panel_game(mut s Svg, r &Renderer, top f64, g PanelGame) {
	w := width - 2 * margin
	s.rect(margin, top, w, panel_game_h, fill: surface, rx: 14)
	if g.member {
		s.rect(margin + 1, top + 1, w - 2, panel_game_h - 2,
			stroke:       coral
			stroke_width: 2
			rx:           13
		)
	}
	rounded_image(mut s, 60, top + 8, 50, 8, g.square)
	elapsed := TextStyle{
		size:   32
		weight: 700
		color:  coral
		anchor: .end
	}
	elapsed_w := if g.elapsed == '' { 0.0 } else { r.fonts.width(g.elapsed, elapsed) + 32 }
	if g.elapsed != '' {
		s.text(width - margin - 20, top + 45, g.elapsed, elapsed)
	}
	room := w - 78 - 20 - elapsed_w
	name := TextStyle{
		size:   22
		weight: 700
	}
	s.text(126, top + 31, r.fonts.fit(g.names, name, room), name)
	queue := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
	}
	s.text(126, top + 55, r.fonts.fit(g.queue, queue, room), queue)
}

fn panel_result(mut s Svg, r &Renderer, top f64, e PanelResult) {
	rounded_image(mut s, margin, top, panel_square, 8, e.square)
	base := top + 29
	name := TextStyle{
		size:   20
		weight: 700
	}
	s.text(106, base, r.fonts.fit(e.name, name, 210), name)
	detail := TextStyle{
		size:  18
		color: muted
	}
	s.text(330, base - 1, r.fonts.fit(e.detail, detail, 640), detail)
	if e.change == '' {
		return
	}
	color := if e.up { win } else { loss }
	value := TextStyle{
		size:   22
		weight: 700
		color:  color
	}
	s.text(1068, base, e.change, value)
	chevron(mut s, 1050, base - 16, 20, color, e.up)
}

pub fn (c LivePanelCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
