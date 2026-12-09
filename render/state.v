module render

// StateKind picks the color of a state card: what went wrong decides it.
pub enum StateKind {
	not_found // muted: nothing matched
	no_data   // violet: it exists but has nothing to show
	degraded  // coral: Riot is failing (#19)
}

// State is the 1200 × 360 card for empty and error states (#15, #19).
pub struct State {
pub:
	command string // '/profile'
	kind    StateKind
	label   string // 'NO RESULTS', already translated
	title   string
	body    string
	trace   string // footer: what to try, or where the data came from
}

pub fn (st State) svg(r &Renderer) Svg {
	mut s := Frame{
		command: st.command
		trace:   st.trace
		height:  height_state
	}.draw(r)
	color := match st.kind {
		.not_found { muted }
		.no_data { violet }
		.degraded { coral }
	}
	s.rect(margin, 100, 8, 150, fill: color, rx: 4)
	x := f64(margin + 32)
	room := width - margin - x
	label_style := TextStyle{
		family:   mono
		size:     min_mono
		weight:   700
		color:    if st.kind == .not_found { muted } else { color }
		tracking: tracking
		upper:    true
	}
	s.text(x, 117, r.fonts.fit(st.label, label_style, room), label_style)
	title_style := TextStyle{
		size:   44
		weight: 700
	}
	s.text(x, 166, r.fonts.fit(st.title, title_style, room), title_style)
	body_style := TextStyle{
		size:  22
		color: muted
	}
	for i, l in r.fonts.face(body_style).wrap(st.body, body_style.size, room, 2) {
		s.text(x, 206 + 28 * i, l, body_style)
	}
	return s
}

pub fn (st State) render(r &Renderer) !Image {
	return r.png(st.svg(r).str())
}
