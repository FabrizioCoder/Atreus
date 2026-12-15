module render

import time

// LinkCard is the /link icon challenge (#25). Text comes translated; icons are files from the
// Data Dragon store.
pub struct LinkCard {
pub:
	command      string = '/link' // in the reader's language
	riot_id      string   // 'Sombra Arcana#LAN'
	meta         string   // 'PASO 1 DE 2 · EXPIRA EN 5 MIN'
	title        string   // 'Verifica tu cuenta'
	steps        []string // three steps; the first is the active one
	active       int
	now_label    string // 'TU ICONO AHORA'
	target_label string // 'PON ESTE'
	icon_word    string // 'Icono'
	expires      string // 'EXPIRA EN'
	trace        string // 'SOLO COMPROBAMOS EL ICONO · NUNCA PEDIMOS TU CONTRASEÑA'
	current_icon string // file of the icon the player has now
	target_icon  string // file of the icon to equip
	icon_id      int
	left         time.Duration // time left at render time
}

const panel_x = 741.0
const panel_y = 111.0
const panel_w = 411.0
const panel_h = 438.0

pub fn (c LinkCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
	}.draw(r)
	left_w := panel_x - margin - 40
	title := TextStyle{
		size:   50
		weight: 700
		color:  text_color
	}
	s.text(margin, 150, r.fonts.fit(c.title, title, left_w), title)
	id_style := TextStyle{
		size:   28
		weight: 500
		color:  violet
	}
	s.text(margin, 194, r.fonts.fit(c.riot_id, id_style, left_w), id_style)
	// Steps: a numbered circle and up to two lines each.
	step_w := 520.0 // as in the design: two short lines read better than one long one
	step_style := TextStyle{
		size: 22
	}
	for i, step in c.steps {
		cy := 264.0 + i * 96
		active := i == c.active
		s.raw('<circle cx="${num(margin + 24)}" cy="${num(cy)}" r="24" fill="${if active {
			violet
		} else {
			surface2
		}}"/>')
		s.text(margin + 24, cy + 8, '${i + 1}', TextStyle{
			size:   22
			weight: 700
			color:  text_color
			anchor: .middle
		})
		st := TextStyle{
			...step_style
			color: if active { text_color } else { muted }
		}
		lines := r.fonts.face(st).wrap(step, st.size, step_w, 2)
		top := if lines.len > 1 { cy + 6 } else { cy + 8 }
		for j, line in lines {
			s.text(margin + 68, top + j * 28, line, st)
		}
	}
	// The challenge panel.
	s.rect(panel_x, panel_y, panel_w, panel_h, fill: surface, stroke: line_color, rx: 20)
	px := panel_x + 31
	label := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
	}
	s.text(px, 157, r.fonts.fit(c.now_label, label, panel_w - 62), label)
	if c.current_icon == '' {
		s.rect(px, 173, 88, 88, fill: surface2, rx: 10) // the icon could not be fetched
	} else {
		now_clip := s.id('now')
		s.def('<clipPath id="${now_clip}"><rect x="${num(px)}" y="173" width="88" height="88" rx="10"/></clipPath>')
		s.image(px, 173, 88, 88, c.current_icon, 'opacity="0.6" clip-path="url(#${now_clip})"')
	}
	s.path('M${num(px + 108)} 217 H${num(px + 160)} M${num(px + 148)} 205 L${num(px + 160)} 217 L${num(px + 148)} 229',
		stroke:       muted
		stroke_width: 2.5
	)
	// Target icon: 200 px with a 6 px violet ring.
	tx := px
	ty := 289.0
	target_clip := s.id('target')
	s.def('<clipPath id="${target_clip}"><rect x="${num(tx)}" y="${num(ty)}" width="200" height="200" rx="16"/></clipPath>')
	if c.target_icon == '' {
		s.rect(tx, ty, 200, 200, fill: surface2, rx: 16) // the number below still says which
	} else {
		s.image(tx, ty, 200, 200, c.target_icon, 'clip-path="url(#${target_clip})"')
	}
	s.rect(tx - 3, ty - 3, 206, 206, fill: 'none', stroke: violet, stroke_width: 6, rx: 19)
	rx := tx + 220
	s.text(rx, 318, r.fonts.fit(c.target_label, label, 150), TextStyle{
		...label
		weight: 700
		color:  violet
	})
	s.text(rx, 352, c.icon_word, TextStyle{
		size:  22
		color: muted
	})
	s.text(rx, 398, '#${c.icon_id}', TextStyle{
		size:   44
		weight: 700
		color:  text_color
	})
	s.text(rx, 448, r.fonts.fit(c.expires, label, 150), TextStyle{
		...label
		weight: 700
		color:  coral
	})
	secs := int(c.left / time.second)
	s.text(rx, 494, '${secs / 60}:${secs % 60:02}', TextStyle{
		size:   44
		weight: 700
		color:  coral
	})
	return s
}

pub fn (c LinkCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
