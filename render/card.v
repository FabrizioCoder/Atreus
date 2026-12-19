module render

import math

// Frame is what every card shares (#15): the command and its page tabs on the left of the
// header, metadata and the Atreus mark on the right, and a footer with the trace of where the
// data came from.
pub struct Frame {
pub:
	command string   // '/profile'
	tabs    []string // page names, already translated; empty for single-page cards
	active  int      // index of the page shown
	meta    string   // 'LAN · PATCH 16.23'
	trace   string   // 'Riot ID · source · time'
	height  int = height_default
	// splash, when set, is drawn behind the header and footer with the Atreus cut whose
	// diagonal meets the top edge at cut_x.
	splash string
	cut_x  f64 = 830
	// band, when above 0, keeps the splash to a header band of that height (/history).
	band int
	// mirror puts the splash left of the diagonal (/match summary).
	mirror bool
}

const header_y = 58 // baseline of the header labels
const header_style = TextStyle{
	family:   mono
	size:     20
	weight:   700
	color:    violet
	tracking: tracking
	upper:    true
}
const tab_style = TextStyle{
	...header_style
	weight: 500
	color:  dim
}
const footer_style = TextStyle{
	family:   mono
	size:     min_mono
	weight:   500
	color:    dim
	tracking: tracking
	upper:    true
}
const mark_size = 38.0
const tab_gap = 24.0 // between two tabs
const tab_room = 260.0 // the widest a tab may be
const meta_gap = 40.0 // between the last tab and the metadata
const meta_room = 380.0 // what the metadata always gets next to tabs

// draw starts a card: background, header and footer. Bodies go between y = 100 and
// `height - 64`.
pub fn (f Frame) draw(r &Renderer) Svg {
	mut s := new_svg(width, f.height)
	s.rect(0, 0, width, f.height, fill: ink, rx: radius)
	if f.splash != '' {
		cut(mut s, f.splash, f.cut_x, if f.band > 0 { f.band } else { f.height }, f.height,
			f.mirror)
	}
	f.header(mut s, r)
	f.footer(mut s, r)
	return s
}

fn (f Frame) header(mut s Svg, r &Renderer) {
	mut x := f64(margin)
	cmd := r.fonts.fit(f.command, header_style, 360)
	s.text(x, header_y, cmd, header_style)
	x += r.fonts.width(cmd, header_style) + 40
	// The right side: metadata, then the mark.
	mark_x := width - margin - mark_size
	mut meta_style := TextStyle{
		...tab_style
		color: muted
	}
	mut right := mark_x - 24
	if f.meta != '' {
		// The metadata takes what the tabs leave free. Long tab names give way before it goes
		// under meta_room.
		mut room := right - x
		if f.tabs.len > 0 {
			for tab in f.tabs {
				room -= math.min(r.fonts.width(tab, tab_style), tab_room) + tab_gap
			}
			room = math.max(room - (meta_gap - tab_gap), meta_room)
		}
		// A long queue name shrinks the metadata before anything is cut from it.
		for meta_style.size > min_mono && r.fonts.width(f.meta, meta_style) > room {
			meta_style = TextStyle{
				...meta_style
				size: meta_style.size - 1
			}
		}
		meta := r.fonts.fit(f.meta, meta_style, room)
		s.text(right, header_y, meta, TextStyle{ ...meta_style, anchor: .end })
		right -= r.fonts.width(meta, meta_style) + meta_gap
	}
	for i, tab in f.tabs {
		room := right - x
		if room < 60 {
			break
		}
		st := if i == f.active {
			TextStyle{
				...tab_style
				color: text_color
			}
		} else {
			tab_style
		}
		label := r.fonts.fit(tab, st, math.min(room, tab_room))
		w := r.fonts.width(label, st)
		s.text(x, header_y, label, st)
		if i == f.active {
			s.rect(x, header_y + 12, w - tracking * st.size, 3, fill: violet, rx: 1.5)
		}
		x += w + tab_gap
	}
	mark(mut s, mark_x, 30, mark_size)
}

fn (f Frame) footer(mut s Svg, r &Renderer) {
	y := f.height - 64
	s.line(margin, y, width - margin, y, line_color, 1)
	brand := TextStyle{
		...footer_style
		weight: 700
		color:  violet
	}
	s.text(width - margin, f.height - 28, 'ATREUS', TextStyle{ ...brand, anchor: .end })
	room := width - 2 * margin - r.fonts.width('ATREUS', brand) - 40
	s.text(margin, f.height - 28, r.fonts.fit(f.trace, footer_style, room), footer_style)
}

// mark draws the Atreus logo: a violet A whose legs have the cut's slope, with the coral
// chevron inside.
pub fn mark(mut s Svg, x f64, y f64, size f64) {
	half := size * 50.0 / 108.0
	cx := x + size / 2
	leg := size * 0.24
	s.path('M${num(cx)} ${num(y)} L${num(cx + half)} ${num(y + size)} L${num(cx + half - leg)} ${num(y +
		size)} L${num(cx)} ${num(y + size * 0.42)} L${num(cx - half + leg)} ${num(y + size)} L${num(cx - half)} ${num(y +
		size)} Z', fill: violet)
	chevron(mut s, cx, y + size * 0.6, size * 0.46, coral, true)
}

// chevron draws the logo's inner chevron centered at (cx, top): pointing up in coral means
// going up; flipped in loss red, going down.
pub fn chevron(mut s Svg, cx f64, top f64, w f64, color string, up bool) {
	h := w * 0.55
	t := w * 0.22
	if up {
		s.path('M${num(cx)} ${num(top)} L${num(cx + w / 2)} ${num(top + h)} L${num(cx + w / 2 - t)} ${num(top +
			h)} L${num(cx)} ${num(top + h * 0.45)} L${num(cx - w / 2 + t)} ${num(top + h)} L${num(cx - w / 2)} ${num(top +
			h)} Z', fill: color)
	} else {
		s.path('M${num(cx)} ${num(top + h)} L${num(cx + w / 2)} ${num(top)} L${num(cx + w / 2 - t)} ${num(top)} L${num(cx)} ${num(top +
			h * 0.55)} L${num(cx - w / 2 + t)} ${num(top)} L${num(cx - w / 2)} ${num(top)} Z',
			fill: color
		)
	}
}

// cut draws the Atreus cut: `image` (a local file or data URI) clipped right of a diagonal with
// the logo's slope, edged in violet, blended into the card from the left and under scrims at
// the top and bottom so the header and footer stay legible. `x` is where the diagonal meets the
// top edge.
fn cut(mut s Svg, image string, x f64, h f64, card_h f64, mirror bool) {
	dx := h * 50.0 / 108.0
	bottom := if mirror { x + dx } else { x - dx }
	corners := s.id('card')
	s.def('<clipPath id="${corners}"><rect width="${width}" height="${num(card_h)}" rx="${radius}"/></clipPath>')
	clip := s.id('cut')
	fade := s.id('fade')
	top := s.id('top')
	low := s.id('low')
	area := if mirror {
		'M0 0 L${num(x)} 0 L${num(bottom)} ${num(h)} L0 ${num(h)} Z'
	} else {
		'M${num(x)} 0 L${width} 0 L${width} ${num(h)} L${num(bottom)} ${num(h)} Z'
	}
	// The part of the card the image covers, and which way it fades into the card.
	ix := if mirror { 0.0 } else { bottom }
	iw := if mirror { bottom } else { width - bottom }
	fx1, fx2 := if mirror { '1', '0' } else { '0', '1' }
	s.def('<clipPath id="${clip}"><path d="${area}"/></clipPath>')
	s.def('<linearGradient id="${fade}" x1="${fx1}" x2="${fx2}" y1="0" y2="0"><stop offset="0" stop-color="${ink}" stop-opacity="1"/><stop offset="0.35" stop-color="${ink}" stop-opacity="0.55"/><stop offset="1" stop-color="${ink}" stop-opacity="0"/></linearGradient>')
	s.def('<linearGradient id="${top}" x1="0" x2="0" y1="0" y2="1"><stop offset="0" stop-color="${ink}" stop-opacity="0.9"/><stop offset="1" stop-color="${ink}" stop-opacity="0"/></linearGradient>')
	s.def('<linearGradient id="${low}" x1="0" x2="0" y1="1" y2="0"><stop offset="0" stop-color="${ink}" stop-opacity="1"/><stop offset="1" stop-color="${ink}" stop-opacity="0"/></linearGradient>')
	s.raw('<g clip-path="url(#${corners})"><g clip-path="url(#${clip})">')
	s.image(ix, 0, iw, h, image, '')
	s.rect(ix, 0, iw, h, fill: 'url(#${fade})')
	s.rect(ix, 0, iw, 170, fill: 'url(#${top})')
	s.rect(ix, h - 200, iw, 200, fill: 'url(#${low})')
	s.raw('</g>')
	// The edge fades out before the footer, so the footer text reads over it.
	edge := s.id('edge')
	s.def('<linearGradient id="${edge}" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="${num(h)}"><stop offset="0" stop-color="${violet}"/><stop offset="${num((h - 170) / h)}" stop-color="${violet}" stop-opacity="0.85"/><stop offset="${num((h - 64) / h)}" stop-color="${violet}" stop-opacity="0.12"/><stop offset="1" stop-color="${violet}" stop-opacity="0"/></linearGradient>')
	s.line(x, 0, bottom, h, 'url(#${edge})', 3)
	s.raw('</g>')
}
