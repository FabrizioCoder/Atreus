module render

import math

// /graph lp (#49): 1200 × 675. The LP history on one ladder line, over tier bands tinted in
// each tier's color, against time: the peak in coral, now in white, tier promotions marked
// with a coral chevron.

pub struct GraphPoint {
pub:
	at    i64 // unix seconds
	value f64 // on the ladder line
}

pub struct GraphBand {
pub:
	lo    f64
	hi    f64 // the next tier's floor; math.inf for the apex
	tier  string
	label string // 'Esmeralda'
}

pub struct GraphMark {
pub:
	index int    // a point
	label string // 'Esmeralda IV'
}

pub struct GraphTick {
pub:
	at    i64
	label string // 'Nov', '9 dic'
}

pub struct LpGraphCard {
pub:
	command string   // '/graph lp'
	meta    string   // 'Solo/Dúo · 90 días'
	name    string   // the Riot ID's name
	pills   []string // the first one is violet: '+312 LP netos', 'Pico: Diamante IV', '214 partidas'
	points  []GraphPoint
	from    i64 // the period
	to      i64
	bands   []GraphBand
	peak    string // the peak's label
	marks   []GraphMark
	ticks   []GraphTick
	empty   string // shown instead with fewer than two points
	trace   string
}

const graph_x = 48.0
const graph_top = 170.0
const graph_w = 1104.0
const graph_h = 380.0
const graph_pad_x = 64.0 // the line keeps clear of the band labels on the left

fn graph_pill(mut s Svg, r &Renderer, x f64, text string, first bool) f64 {
	st := TextStyle{
		family:   mono
		size:     min_mono
		weight:   700
		color:    text_color
		tracking: tracking
		upper:    true
	}
	w := r.fonts.width(text, st) + 32
	s.rect(x, 100, w, 37, fill: if first { violet } else { surface2 }, rx: 18.5)
	s.text(x + 16, 124, text, st)
	return w
}

pub fn (c LpGraphCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
	}.draw(r)
	name := TextStyle{
		size:   48
		weight: 700
	}
	shown := r.fonts.fit(c.name, name, 420)
	s.text(margin, 136, shown, name)
	mut x := margin + r.fonts.width(shown, name) + 40
	for i, p in c.pills {
		if x > width - margin - 120 {
			break
		}
		x += graph_pill(mut s, r, x, p, i == 0) + 14
	}
	s.rect(graph_x, graph_top, graph_w, graph_h, fill: surface, rx: 16)
	if c.points.len < 2 {
		st := TextStyle{
			size:   20
			color:  muted
			anchor: .middle
		}
		s.text(width / 2, graph_top + graph_h / 2, r.fonts.fit(c.empty, st, graph_w - 80), st)
		return s
	}
	mut lo := c.points[0].value
	mut hi := lo
	for p in c.points {
		lo = math.min(lo, p.value)
		hi = math.max(hi, p.value)
	}
	pad := math.max(40.0, (hi - lo) * 0.15)
	lo -= pad
	hi += pad * 1.6 // room for the peak label
	y_of := fn [lo, hi] (v f64) f64 {
		return graph_top + graph_h - (v - lo) / (hi - lo) * graph_h
	}
	span := f64(math.max(c.to - c.from, 1))
	x_of := fn [c, span] (at i64) f64 {
		return graph_x + graph_pad_x + f64(at - c.from) / span * (graph_w - graph_pad_x - 40)
	}
	// Tier bands, clipped to the plot.
	clip := s.id('plot')
	s.def('<clipPath id="${clip}"><rect x="${num(graph_x)}" y="${num(graph_top)}" width="${num(graph_w)}" height="${num(graph_h)}" rx="16"/></clipPath>')
	for b in c.bands {
		if b.hi <= lo || b.lo >= hi {
			continue
		}
		top := y_of(math.min(b.hi, hi))
		bottom := y_of(math.max(b.lo, lo))
		color := tier_color(b.tier)
		s.rect(graph_x, top, graph_w, bottom - top,
			fill:    color
			opacity: 0.09
			extra:   'clip-path="url(#${clip})"'
		)
		if bottom - top >= 34 {
			s.text(graph_x + 16, top + 26, b.label, TextStyle{
				family:   mono
				size:     min_mono
				weight:   700
				color:    color
				tracking: tracking
				upper:    true
			})
		}
	}
	pts := c.points.map('${num(x_of(it.at))} ${num(y_of(it.value))}')
	s.path('M${pts.join(' L')}',
		stroke:       violet
		stroke_width: 3.5
		extra:        'stroke-linejoin="round" stroke-linecap="round"'
	)
	label := TextStyle{
		family:   mono
		size:     min_mono
		weight:   700
		color:    coral
		tracking: tracking
		upper:    true
	}
	mut peak := 0
	for i, p in c.points {
		if p.value >= c.points[peak].value {
			peak = i
		}
	}
	for m in c.marks {
		if m.index == peak || m.index >= c.points.len {
			continue
		}
		p := c.points[m.index]
		graph_label(mut s, r, x_of(p.at), y_of(p.value) - 34, m.label, label)
	}
	px := x_of(c.points[peak].at)
	py := y_of(c.points[peak].value)
	graph_label(mut s, r, px, py - 22, c.peak, label)
	s.raw('<circle cx="${num(px)}" cy="${num(py)}" r="9" fill="${coral}"/>')
	last := c.points.last()
	s.raw('<circle cx="${num(x_of(last.at))}" cy="${num(y_of(last.value))}" r="8" fill="${text_color}" stroke="${surface}" stroke-width="3"/>')
	tick := TextStyle{
		family:   mono
		size:     min_mono
		weight:   500
		color:    dim
		tracking: tracking
		upper:    true
		anchor:   .middle
	}
	for t in c.ticks {
		s.text(x_of(t.at), graph_top + graph_h + 32, t.label, tick)
	}
	return s
}

// graph_label draws a coral chevron and a label with its baseline at `base`, starting at `x`,
// or ending there near the right edge.
fn graph_label(mut s Svg, r &Renderer, x f64, base f64, text string, st TextStyle) {
	w := r.fonts.width(text, st) + 30
	left := if x + w > graph_x + graph_w - 12 { x - w } else { x - 12 }
	chevron(mut s, left + 12, base - 15, 22, coral, true)
	s.text(left + 30, base, text, st)
}

pub fn (c LpGraphCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
