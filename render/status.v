module render

// The /status card (#38), 1200 × 480: one row per incident or maintenance of the region (or one
// "operational" row), with the region's other servers as chips on the right. Channel alerts post
// the same card.

pub const height_status = 480

// Status colors: incidents coral, maintenance blue, operational green; dim when unknown.
const status_ok = win
const status_maintenance = blue_team

pub enum StatusState {
	operational
	incident
	maintenance
	unknown
}

fn (s StatusState) color() string {
	return match s {
		.operational { status_ok }
		.incident { coral }
		.maintenance { status_maintenance }
		.unknown { dim }
	}
}

pub struct StatusRow {
pub:
	name    string // the incident's title, or 'All services'
	state   StatusState
	label   string // 'INCIDENTE'
	since   string // how long ago it started: '2 h'; empty when unknown
	message string // the latest update
}

pub struct StatusChip {
pub:
	name  string // 'NA'
	state StatusState
}

pub struct StatusCard {
pub:
	command      string = '/status' // in the reader's language
	meta         string // 'ACTUALIZADO 21:12 UTC'
	trace        string
	title        string       // 'LAN · estado de servicios'
	rows         []StatusRow  // at most 3 are drawn
	others_label string       // 'OTRAS REGIONES'
	others       []StatusChip // at most 6
}

const status_row_top = 157.0
const status_rows_w = 760.0
const status_name_w = 225.0
const status_body_x = 340.0
const status_chips_x = 850.0

pub fn (c StatusCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.command
		meta:    c.meta
		trace:   c.trace
		height:  height_status
	}.draw(r)
	title := TextStyle{
		size:   40
		weight: 700
	}
	s.text(margin, 132, r.fonts.fit(c.title, title, status_rows_w), title)
	name := TextStyle{
		size:   20
		weight: 600
	}
	label := TextStyle{
		family:   mono
		size:     min_mono
		weight:   700
		tracking: tracking
		upper:    true
	}
	body := TextStyle{
		size:  min_text
		color: muted
	}
	// Three rows share the space evenly; one or two get a third line for Riot's longer texts.
	rows := c.rows#[..3]
	row_h, pitch, lines := if rows.len == 3 { 70.0, 82.0, 2 } else { 94.0, 106.0, 3 }
	for i, row in rows {
		top := status_row_top + i * pitch
		color := row.state.color()
		mid := top + row_h / 2
		if row.state == .incident {
			s.rect(margin, top, status_rows_w, row_h,
				fill:         surface
				stroke:       color
				stroke_width: 2
				rx:           12
			)
		} else {
			s.rect(margin, top, status_rows_w, row_h, fill: surface, rx: 12)
		}
		s.raw('<circle cx="${num(margin + 29)}" cy="${num(mid)}" r="7" fill="${color}"/>')
		s.text(100, mid - 5, r.fonts.fit(row.name, name, status_name_w), name)
		tag := r.fonts.fit(row.label, label, status_name_w)
		s.text(100, mid + 21, tag, TextStyle{
			...label
			color: color
		})
		if row.since != '' {
			s.text(100 + r.fonts.width(tag, label) + 4, mid + 21, r.fonts.fit('· ${row.since}',
				label, status_name_w - r.fonts.width(tag, label)), TextStyle{
				...label
				color:  muted
				weight: 500
			})
		}
		wrapped := r.fonts.face(body).wrap(row.message, body.size, margin + status_rows_w - status_body_x - 20,
			lines)
		first := mid - (wrapped.len - 1) * 23 / 2.0 + 6
		for j, line in wrapped {
			s.text(status_body_x, first + j * 23, line, body)
		}
	}
	if c.others.len > 0 {
		s.text(status_chips_x, 177, c.others_label, TextStyle{
			...footer_style
			color: muted
		})
		chip := TextStyle{
			size:   22
			weight: 700
		}
		for i, o in c.others#[..6] {
			x := status_chips_x + (i % 2) * 150
			y := 192.0 + (i / 2) * 64
			s.rect(x, y, 138, 52, fill: surface, rx: 12)
			s.raw('<circle cx="${num(x + 22)}" cy="${num(y + 26)}" r="6" fill="${o.state.color()}"/>')
			s.text(x + 40, y + 34, r.fonts.fit(o.name, chip, 90), chip)
		}
	}
	return s
}

pub fn (c StatusCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
