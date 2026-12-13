module render

// Arena augments. The game's icons are white glyphs that look alike, so the tile behind them
// carries the rarity, with the colors of the client.

pub enum AugmentGrade {
	silver
	gold
	prismatic
	other
}

pub struct AugmentTile {
pub:
	icon  string // file; '' leaves the tile blank
	name  string // '' when the game's list does not have it
	grade AugmentGrade
}

const silver_grade = '#B9C0DA'
const gold_grade = '#F2B83B'

// augment_paint is the color of a grade; prismatic is a gradient, as in the client.
fn augment_paint(mut s Svg, grade AugmentGrade) string {
	match grade {
		.silver {
			return silver_grade
		}
		.gold {
			return gold_grade
		}
		.other {
			return dim
		}
		.prismatic {
			id := s.id('prismatic')
			s.def('<linearGradient id="${id}" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#5FE1FF"/><stop offset="0.5" stop-color="#B07CFF"/><stop offset="1" stop-color="#FF7BD5"/></linearGradient>')
			return 'url(#${id})'
		}
	}
}

fn augment_icon(mut s Svg, x f64, y f64, size f64, a AugmentTile) {
	paint := augment_paint(mut s, a.grade)
	rx := size * 0.22
	s.rect(x, y, size, size, fill: surface2, rx: rx)
	s.rect(x, y, size, size, fill: paint, opacity: 0.3, rx: rx)
	s.rect(x + 1, y + 1, size - 2, size - 2, stroke: paint, stroke_width: 2, rx: rx - 1)
	if a.icon != '' {
		s.image(x + 3, y + 3, size - 6, size - 6, a.icon, '')
	}
}
