module render

import math

// The /item card (#36), 1200 × 675: the item, its stats and its recipe. And the /rune card,
// 1200 × 480.

const gold_color = '#F2C14E' // item prices only

pub struct RecipePart {
pub:
	icon string
	name string
	cost string // '1,300'
}

pub struct ItemCard {
pub:
	command      string = '/item' // in the reader's language
	meta         string // 'PARCHE 16.24'
	trace        string
	icon         string
	name         string
	cost         string // '3,500'
	cost_note    string // 'ORO · SE VENDE POR 2,450'
	plaintext    string
	stats        []ItemStatLine
	effect_label string // 'Voracidad'; hidden when ''
	effect       string
	recipe_label string // 'RECETA', or 'SE USA EN' for a basic item
	combine      string // '+725'; '' for a basic item
	parts        []RecipePart
	empty        string // when there are no parts: 'Sin receta'
}

pub struct ItemStatLine {
pub:
	value string // '+75'
	label string
}

pub fn (c ItemCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
	}.draw(r)
	rounded_image(mut s, margin, 96, 150, 16, c.icon)
	s.rect(margin, 96, 150, 150, fill: 'none', stroke: violet, stroke_width: 3, rx: 16)
	x := 224.0
	room := 610 - x
	name := TextStyle{
		size:   46
		weight: 700
	}
	s.text(x, 146, r.fonts.fit(c.name, name, room), name)
	cost := TextStyle{
		size:   40
		weight: 700
		color:  gold_color
	}
	s.text(x, 204, c.cost, cost)
	note_x := x + r.fonts.width(c.cost, cost) + 14
	s.text(note_x, 202, r.fonts.fit(c.cost_note, profile_label, 610 - note_x), profile_label)
	plain := TextStyle{
		size:  min_text
		color: muted
	}
	for i, line in r.fonts.face(plain).wrap(c.plaintext, plain.size, room, 2) {
		s.text(x, 234 + i * 22, line, plain)
	}
	mut y := 290.0
	for st in c.stats#[..4] {
		s.rect(margin, y, 500, 48, fill: surface, rx: 10)
		value := TextStyle{
			size:   24
			weight: 700
			color:  win
		}
		s.text(margin + 20, y + 32, st.value, value)
		label := TextStyle{
			size: 20
		}
		s.text(margin + 122, y + 31, r.fonts.fit(st.label, label, 360), label)
		y += 58
	}
	if c.effect_label != '' {
		y += 10
		s.text(margin, y + 16, r.fonts.fit(c.effect_label, profile_label, 520), profile_label)
		body := TextStyle{
			size:  min_text
			color: muted
		}
		lines := r.fonts.face(body).wrap(c.effect, body.size, 520, if c.stats.len > 2 {
			2
		} else {
			4
		})
		for i, line in lines {
			s.text(margin, y + 42 + i * 23, line, body)
		}
	}
	c.recipe(mut s, r)
	return s
}

const recipe_x = 640.0
const recipe_w = 512.0

fn (c ItemCard) recipe(mut s Svg, r &Renderer) {
	s.text(recipe_x, 121, c.recipe_label, profile_label)
	s.rect(recipe_x, 136, recipe_w, 300,
		fill:         surface
		stroke:       line_color
		stroke_width: 1.5
		rx:           18
	)
	mid := recipe_x + recipe_w / 2
	if c.combine != '' {
		rounded_image(mut s, mid - 32, 156, 64, 8, c.icon)
		s.text(mid + 44, 194, c.combine, TextStyle{
			family: mono
			size:   min_mono
			weight: 700
			color:  gold_color
		})
	}
	n := c.parts.len
	if n == 0 {
		s.text(mid, 300, c.empty, TextStyle{
			size:   20
			color:  muted
			anchor: .middle
		})
		return
	}
	if c.combine == '' {
		// What a basic item builds into: a grid of three columns, two rows.
		for i, p in c.parts#[..6] {
			cx := recipe_x + recipe_w / 6 * f64(2 * (i % 3) + 1)
			recipe_part(mut s, r, cx, 162 + f64(i / 3) * 138, recipe_w / 3, p)
		}
		return
	}
	shown := math.min(n, 5)
	slot := recipe_w / f64(shown)
	top := 300.0
	// The tree: one line down from the item, across, and down to each part.
	first := recipe_x + slot / 2
	last := recipe_x + slot * (f64(shown) - 0.5)
	s.line(mid, 220, mid, 250, line_color, 2)
	if shown > 1 {
		s.line(first, 250, last, 250, line_color, 2)
	}
	for i in 0 .. shown {
		cx := recipe_x + slot * (f64(i) + 0.5)
		s.line(cx, 250, cx, top - 6, line_color, 2)
	}
	for i, p in c.parts#[..shown] {
		recipe_part(mut s, r, recipe_x + slot * (f64(i) + 0.5), top, slot, p)
	}
}

// recipe_part is an item of a recipe: icon, name and price, centered on cx.
fn recipe_part(mut s Svg, r &Renderer, cx f64, top f64, slot f64, p RecipePart) {
	rounded_image(mut s, cx - 30, top, 60, 8, p.icon)
	label := TextStyle{
		size:   min_text
		weight: 500
		anchor: .middle
	}
	s.text(cx, top + 86, r.fonts.fit(p.name, label, slot - 14), label)
	s.text(cx, top + 112, p.cost, TextStyle{
		family: mono
		size:   min_mono
		weight: 700
		color:  gold_color
		anchor: .middle
	})
}

pub fn (c ItemCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}

pub const height_rune = 480

pub struct RuneCard {
pub:
	command   string = '/rune' // in the reader's language
	meta      string // 'DOMINACIÓN · RUNA CLAVE'
	trace     string
	icon      string
	name      string
	tree_icon string
	tree      string
	desc      string // plain text
}

pub fn (c RuneCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_rune
	}.draw(r)
	cx, cy := 128.0, 218.0
	s.raw('<circle cx="${num(cx)}" cy="${num(cy)}" r="82" fill="${surface}" stroke="${violet}" stroke-width="3"/>')
	if c.icon != '' {
		s.image(cx - 66, cy - 66, 132, 132, c.icon, '')
	}
	x := 240.0
	name := TextStyle{
		size:   56
		weight: 700
	}
	s.text(x, 176, r.fonts.fit(c.name, name, width - margin - x), name)
	if c.tree_icon != '' {
		s.image(x, 192, 30, 30, c.tree_icon, '')
	}
	s.text(x + 40, 214, c.tree, profile_label)
	body := TextStyle{
		size:  22
		color: muted
	}
	lines := r.fonts.face(body).wrap(c.desc, body.size, width - margin - x, 4)
	for i, line in lines {
		s.text(x, 268 + i * 32, line, body)
	}
	return s
}

pub fn (c RuneCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
