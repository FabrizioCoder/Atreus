module render

// /teams (#51): 1200 × 675. Two columns in team colors, each with its total and five rows
// (role, player, rank emblem, score); the difference in a pill next to the title, and a coral
// line under the teams that says how the roles went.

pub struct TeamRow {
pub:
	role   string // 'Jungla'
	name   string
	emblem string // '' for an unranked player
	score  string // '1,842'
	you    bool   // the caller: a violet outline
}

pub struct TeamColumn {
pub:
	label string // 'Equipo 1'
	total string // '9,214'
	rows  []TeamRow
}

pub struct TeamsCard {
pub:
	command string // '/teams'
	meta    string // 'Personalizada · 10 jugadores'
	title   string
	pill    string // 'Diferencia 1.4%'
	close   bool   // the teams are close: a green pill, else coral
	columns []TeamColumn
	why     string // '9 de 10 en su rol preferido · Ancla Pesada pidió ADC'
	trace   string
}

const teams_col_w = 540.0
const teams_row_top = 228.0
const teams_row_h = 58.0
const teams_row_pitch = 66.0

pub fn (c TeamsCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
	}.draw(r)
	title := TextStyle{
		size:   48
		weight: 700
	}
	pill := TextStyle{
		...mono_label(ink)
		weight: 700
		anchor: .middle
	}
	pill_w := r.fonts.width(c.pill, pill) + 36
	shown := r.fonts.fit(c.title, title, width - 2 * margin - pill_w - 48)
	s.text(margin, 140, shown, title)
	px := margin + r.fonts.width(shown, title) + 46
	s.rect(px, 104, pill_w, 37, fill: if c.close { win } else { coral }, rx: 18.5)
	s.text(px + pill_w / 2, 129, c.pill, pill)
	for i, col in c.columns {
		if i > 1 {
			break
		}
		teams_column(mut s, r, margin + i * (teams_col_w + 24), if i == 0 {
			blue_team
		} else {
			red_team
		}, col)
	}
	why := TextStyle{
		...mono_label(coral)
		weight: 700
	}
	s.text(margin, 589, r.fonts.fit(c.why, why, width - 2 * margin), why)
	return s
}

fn teams_column(mut s Svg, r &Renderer, x f64, color string, col TeamColumn) {
	s.rect(x, 176, teams_col_w, 4, fill: color, rx: 2)
	label := TextStyle{
		...mono_label(color)
		weight: 700
	}
	s.text(x, 208, r.fonts.fit(col.label, label, 300), label)
	total := TextStyle{
		size:   26
		weight: 700
		anchor: .end
	}
	s.text(x + teams_col_w - 2, 210, col.total, total)
	for j, row in col.rows {
		top := teams_row_top + j * teams_row_pitch
		mid := top + teams_row_h / 2
		s.rect(x, top, teams_col_w, teams_row_h, fill: surface, rx: 12)
		if row.you {
			s.rect(x + 1, top + 1, teams_col_w - 2, teams_row_h - 2,
				stroke:       violet
				stroke_width: 2
				rx:           11
			)
		}
		role := mono_label(muted)
		s.text(x + 16, mid + 6, r.fonts.fit(row.role, role, 100), role)
		name := TextStyle{
			size:   20
			weight: 700
		}
		s.text(x + 120, mid + 7, r.fonts.fit(row.name, name, 250), name)
		if row.emblem != '' {
			s.image(x + 380, mid - 22, 44, 44, row.emblem, '')
		}
		score := TextStyle{
			size:   20
			weight: 500
			color:  muted
			anchor: .end
		}
		s.text(x + teams_col_w - 16, mid + 7, row.score, score)
	}
}

pub fn (c TeamsCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
