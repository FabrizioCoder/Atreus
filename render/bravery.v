module render

// The /ultimatebravery card (#40), 1200 × 675: the champion on the left (mirrored Atreus cut)
// and the challenge on the right.

pub struct BraveryCard {
pub:
	command        string = '/ultimatebravery' // in the reader's language
	trace          string
	splash         string
	mode           string // 'MODO VALIENTE'
	champion       string
	label          string // 'TU RETO'
	headline       string // 'Yasuo support'
	sub            string // 'con Filo del Infinito y Botas de hechicero'
	spells_label   string
	spells         []string // two icons
	keystone_label string
	keystone       string
	tree           string // the tree icon, a badge on the keystone
	max_label      string
	max_key        string // 'E'
	items_label    string
	items          []string // six icons
	quip           string
}

const bravery_x = 580.0

pub fn (c BraveryCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		trace:   c.trace
		splash:  c.splash
		cut_x:   196
		mirror:  true
	}.draw(r)
	x := bravery_x
	label := TextStyle{
		...profile_label
		color: coral
	}
	s.text(x, 112, c.label, label)
	head := TextStyle{
		size:   56
		weight: 700
	}
	s.text(x, 176, r.fonts.fit(c.headline, head, width - margin - x), head)
	sub := TextStyle{
		size:  22
		color: muted
	}
	s.text(x, 214, r.fonts.fit(c.sub, sub, width - margin - x), sub)
	s.text(x, 266, c.spells_label, profile_label)
	for i, sp in c.spells#[..2] {
		rounded_image(mut s, x + i * 76, 280, 64, 10, sp)
	}
	kx := 770.0
	s.text(kx, 266, c.keystone_label, profile_label)
	if c.keystone != '' {
		s.image(kx + 4, 276, 72, 72, c.keystone, '')
	}
	if c.tree != '' {
		s.raw('<circle cx="${num(kx + 66)}" cy="${num(338)}" r="15" fill="${ink}"/>')
		s.image(kx + 54, 326, 24, 24, c.tree, '')
	}
	mx := 910.0
	s.text(mx, 266, c.max_label, profile_label)
	s.rect(mx, 280, 64, 64, fill: violet, rx: 12)
	s.text(mx + 32, 324, c.max_key, TextStyle{
		size:   32
		weight: 700
		anchor: .middle
	})
	s.text(x, 396, c.items_label, profile_label)
	for i, it in c.items#[..6] {
		rounded_image(mut s, x + i * 92, 410, 80, 10, it)
	}
	quip := TextStyle{
		size:  22
		color: muted
	}
	s.text(x, 536, r.fonts.fit(c.quip, quip, width - margin - x), quip)
	// The champion, over the bottom of the splash.
	pill(mut s, r, margin, 520, Pill{
		text: c.mode
		kind: .hot
	})
	name := TextStyle{
		size:   40
		weight: 700
	}
	s.text(margin, 600, r.fonts.fit(c.champion, name, 420), name)
	return s
}

pub fn (c BraveryCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
