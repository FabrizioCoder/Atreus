module render

// The /rotation card (#37), 1200 × 675: the free champions in a 10 × 2 grid with names, then the
// new-player rotation as a row of smaller squares.

pub struct RotationChampion {
pub:
	square string
	name   string
}

pub struct RotationCard {
pub:
	command     string = '/rotation' // in the reader's language
	meta        string // 'SEMANA 49 · HASTA EL MARTES 8 DIC'
	trace       string
	title       string // 'Rotación gratuita'
	count       string // '20 CAMPEONES'
	champions   []RotationChampion
	new_label   string   // 'JUGADORES NUEVOS · HASTA NIVEL 10'
	new_players []string // squares
}

pub fn (c RotationCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
	}.draw(r)
	title := TextStyle{
		size:   52
		weight: 700
	}
	s.text(margin, 142, r.fonts.fit(c.title, title, 640), title)
	s.text(margin + r.fonts.width(c.title, title) + 42, 132, c.count, TextStyle{
		...profile_label
		weight: 700
		color:  coral
	})
	pitch := 110.4
	for i, ch in c.champions#[..20] {
		x := margin + (i % 10) * pitch
		y := 180.0 + (i / 10) * 136
		rounded_image(mut s, x, y, 88, 10, ch.square)
		name := TextStyle{
			size:   min_text
			color:  muted
			anchor: .middle
		}
		s.text(x + 44, y + 114, r.fonts.fit(ch.name, name, pitch - 6), name)
	}
	if c.new_players.len > 0 {
		s.text(margin, 486, c.new_label, profile_label)
		for i, sq in c.new_players#[..15] {
			rounded_image(mut s, margin + i * 70, 504, 55, 8, sq)
		}
	}
	return s
}

pub fn (c RotationCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
