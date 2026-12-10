module render

// The rank-up announcement (#44): 1200 × 675. The new tier is the hero, with the emblem on a
// glow in the tier's color, the last steps of the climb and the week so far. A demotion keeps
// the layout without glow or coral: a loss-red chevron and neutral copy.

pub enum RankUpKind {
	promotion
	placement // first ranked tier of the season
	peak      // apex tiers: a new high without a division to cross
	demotion
}

pub struct LadderStep {
pub:
	tier string // 'Esmeralda I'
	when string // 'hace 4 días'
}

pub struct RankUpCard {
pub:
	kind    RankUpKind
	channel string       // '#ascensos', the header
	label   string       // '¡Ascenso!'
	player  string       // 'Sombra Arcana'
	tier    string       // 'Diamante IV'
	from    string       // 'desde Esmeralda I · 100 LP'
	emblem  string       // file; '' draws nothing
	glow    string       // tier color, from tier_color
	ladder  []LadderStep // oldest first; the last one is the new tier; at most three drawn
	week    string       // '23 partidas · 16V 7D · 69.6% esta semana'
	trace   string
}

// tier_color is the glow behind a tier's emblem; `tier` is Riot's name, such as 'DIAMOND'.
pub fn tier_color(tier string) string {
	return match tier.to_upper() {
		'IRON' { '#7A6A63' }
		'BRONZE' { '#B0704F' }
		'SILVER' { '#A3B1C2' }
		'GOLD' { '#E8B64F' }
		'PLATINUM' { '#3FC1B0' }
		'EMERALD' { '#2FCB78' }
		'DIAMOND' { '#3BA7F0' }
		'MASTER' { '#B45BE0' }
		'GRANDMASTER' { '#E8475A' }
		'CHALLENGER' { '#F2C66D' }
		else { violet }
	}
}

const rankup_room = 640.0 // the text column, left of the emblem
const rankup_step_w = 170.0
const rankup_step_gap = 20.0

pub fn (c RankUpCard) svg(r &Renderer) Svg {
	mut s := Frame{
		command: c.channel
		trace:   c.trace
	}.draw(r)
	down := c.kind == .demotion
	// The Atreus mark, large and faint, behind the emblem.
	s.raw('<g opacity="0.08">')
	mark(mut s, 760, 20, 640)
	s.raw('</g>')
	if !down && c.glow != '' {
		g := s.id('glow')
		s.def('<radialGradient id="${g}"><stop offset="0" stop-color="${c.glow}" stop-opacity="0.38"/><stop offset="1" stop-color="${c.glow}" stop-opacity="0"/></radialGradient>')
		s.raw('<circle cx="900" cy="320" r="330" fill="url(#${g})"/>')
	}
	if c.emblem != '' {
		s.image(700, 120, 400, 400, c.emblem, '')
	}
	x := f64(margin)
	// The label: a coral pill going up, a neutral one and a red chevron going down.
	right := pill(mut s, r, x, 120, Pill{
		text: c.label
		kind: if down { .neutral } else { .hot }
	})
	if down {
		chevron(mut s, right + 26, 128, 28, loss, false)
	}
	name := TextStyle{
		size:   38
		weight: 700
		color:  muted
	}
	s.text(x, 218, r.fonts.fit(c.player, name, rankup_room), name)
	// The hero shrinks to fit rather than being cut: 'Gran Maestro' is long.
	mut hero := TextStyle{
		size:   104
		weight: 700
	}
	for hero.size > 64 && r.fonts.width(c.tier, hero) > rankup_room {
		hero = TextStyle{
			...hero
			size: hero.size - 4
		}
	}
	s.text(x, 322, r.fonts.fit(c.tier, hero, rankup_room), hero)
	from := TextStyle{
		family:   mono
		size:     18
		weight:   500
		color:    muted
		tracking: tracking
		upper:    true
	}
	s.text(x + 4, 372, r.fonts.fit(c.from, from, rankup_room), from)
	// The climb: the last three steps, the current one highlighted.
	steps := if c.ladder.len > 3 { c.ladder[c.ladder.len - 3..] } else { c.ladder }
	current := if down { loss } else { coral }
	for i, st in steps {
		sx := x + i * (rankup_step_w + rankup_step_gap)
		last := i == steps.len - 1
		s.rect(sx, 420, rankup_step_w, 6, fill: if last { current } else { '#3A2F8F' }, rx: 3)
		step := TextStyle{
			size:   22
			weight: 700
			color:  if last { text_color } else { muted }
		}
		s.text(sx, 462, r.fonts.fit(st.tier, step, rankup_step_w), step)
		when := TextStyle{
			family:   mono
			size:     min_mono
			weight:   500
			color:    dim
			tracking: tracking
			upper:    true
		}
		s.text(sx, 488, r.fonts.fit(st.when, when, rankup_step_w), when)
	}
	week := TextStyle{
		size:  22
		color: muted
	}
	s.text(x, 552, r.fonts.fit(c.week, week, rankup_room), week)
	return s
}

pub fn (c RankUpCard) render(r &Renderer) !Image {
	return r.png(c.svg(r).str())
}
