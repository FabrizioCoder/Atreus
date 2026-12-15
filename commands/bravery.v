module commands

import i18n
import json2
import obs
import render
import staticdata
import veyfert

// /ultimatebravery (#40): a random champion, role, spells, keystone, skill to max and build,
// from the current patch's static data, legal together. Again rolls a new one.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'ultimatebravery', description: 'A random champion, role and build')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('ultimatebravery')]
pub struct Bravery {
	app &App
mut:
	cd Cooldown
}

struct BraveryArgs {
	seed u64
}

const bravery_roles = ['TOP', 'JUNGLE', 'MIDDLE', 'BOTTOM', 'UTILITY']
const smite = 11
const basic_boots = '1001'
const legendary_gold = 2000
const bravery_quips = 4

// Roll is one challenge, as IDs of the static data.
struct Roll {
	champion int
	role     string
	spells   []int // summoner spell keys
	tree     int
	keystone int
	max_key  string // 'Q', 'W' or 'E'
	items    []int  // five legendaries and one pair of boots, the boots fifth
	quip     int
}

// Dice is a small deterministic generator (xorshift64*), so a seed always rolls the same.
struct Dice {
mut:
	state u64
}

fn (mut d Dice) below(n int) int {
	if n <= 0 {
		return 0
	}
	d.state ^= d.state >> 12
	d.state ^= d.state << 25
	d.state ^= d.state >> 27
	return int((d.state * u64(2685821657736338717)) % u64(n))
}

fn pick[T](mut d Dice, from []T) T {
	return from[d.below(from.len)]
}

// legal_items splits the Rift's items into legendaries and tier 2 boots: bought in the store,
// for any champion, finished (nothing builds from them), one ID per name.
fn legal_items(data &staticdata.Data) ([]int, []int) {
	mut ids := data.items.keys()
	ids.sort(a < b)
	mut seen := map[string]bool{}
	mut legendary := []int{}
	mut boots := []int{}
	for id in ids {
		it := data.items[id] or { continue }
		if !it.on_rift() || it.required_champion != '' || it.name in seen
			|| 'Consumable' in it.tags || 'Trinket' in it.tags {
			continue
		}
		if 'Boots' in it.tags {
			if basic_boots in it.builds_from {
				seen[it.name] = true
				boots << id
			}
		} else if it.builds_from.len > 0 && it.builds_into.len == 0
			&& it.gold.total >= legendary_gold {
			seen[it.name] = true
			legendary << id
		}
	}
	return legendary, boots
}

fn roll(data &staticdata.Data, seed u64) Roll {
	mut d := Dice{
		state: if seed == 0 { 0x9E3779B97F4A7C15 } else { seed }
	}
	mut champions := data.champions.keys()
	champions.sort(a < b)
	role := pick(mut d, bravery_roles)
	mut spells := data.spells.keys().filter((data.spells[it] or { staticdata.Spell{} }).modes.contains('CLASSIC')
		&& it != smite)
	spells.sort(a < b)
	mut chosen := []int{}
	// Smite only in the jungle, where it is required.
	if role == 'JUNGLE' {
		chosen << smite
	}
	for chosen.len < 2 && spells.len > 0 {
		s := pick(mut d, spells)
		if s !in chosen {
			chosen << s
		}
		if spells.len < 2 && chosen.len == spells.len {
			break
		}
	}
	mut tree := 0
	mut keystone := 0
	if data.trees.len > 0 {
		t := pick(mut d, data.trees)
		tree = t.id
		if t.slots.len > 0 && t.slots[0].runes.len > 0 {
			keystone = pick(mut d, t.slots[0].runes).id
		}
	}
	legendary, boots := legal_items(data)
	mut items := []int{}
	mut pool := legendary.clone()
	for items.len < 5 && pool.len > 0 {
		i := d.below(pool.len)
		items << pool[i]
		pool.delete(i)
	}
	if boots.len > 0 {
		items.insert(if items.len >= 4 { 4 } else { items.len }, pick(mut d, boots))
	}
	return Roll{
		champion: if champions.len > 0 { pick(mut d, champions) } else { 0 }
		role:     role
		spells:   chosen
		tree:     tree
		keystone: keystone
		max_key:  pick(mut d, ['Q', 'W', 'E'])
		items:    items
		quip:     d.below(bravery_quips) + 1
	}
}

fn (b Bravery) run(mut ctx veyfert.CommandContext) ! {
	app := b.app
	caller := info_of(ctx).user_id
	app.deferred(mut ctx, 'ultimatebravery', false, fn [app, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(BraveryArgs{
			seed: obs.random_u64()
		})
		return app.page_message('ultimatebravery', args, caller, 0, app.bravery_page(args,
			0, false, tr)!, tr)!
	})!
}

// bravery_page draws the roll of the stored seed; Again (Refresh) rolls a new one.
fn (a &App) bravery_page(raw string, _ int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[BraveryArgs](raw)!
	data := a.static_data(tr.locale.tag)!
	r := roll(data, if fresh { obs.random_u64() } else { args.seed })
	look := a.static_look(tr)
	champion := look.champion_name(r.champion, '')
	item_name := fn [data] (id int) string {
		return (data.items[id] or { staticdata.Item{} }).name
	}
	legendary := r.items.filter(!(data.items[it] or { staticdata.Item{} }).tags.contains('Boots'))
	boots := r.items.filter((data.items[it] or { staticdata.Item{} }).tags.contains('Boots'))
	headline := tr.t('bravery.headline', {
		'champion': champion
		'role':     tr.t('role.${r.role}', {})
	})
	mut keystone, mut tree := '', ''
	if st := look.store {
		k := data.runes[r.keystone] or { staticdata.Rune{} }
		keystone = existing_file(st.rune_icon(look.patch, k.icon))
		t := data.tree(r.tree) or { staticdata.RuneTree{} }
		tree = existing_file(st.rune_icon(look.patch, t.icon))
	}
	img := render.BraveryCard{
		command:        card_command('ultimatebravery', tr)
		trace:          tr.t('bravery.trace', {})
		splash:         look.splash(r.champion)
		mode:           tr.t('bravery.mode', {})
		champion:       champion
		label:          tr.t('bravery.label', {})
		headline:       headline
		sub:            if legendary.len > 0 && boots.len > 0 {
			tr.t('bravery.with', {
				'item':  item_name(legendary[0])
				'boots': item_name(boots[0])
			})
		} else {
			''
		}
		spells_label:   tr.t('bravery.spells', {})
		spells:         r.spells.map(look.spell(it))
		keystone_label: tr.t('rune.keystone', {})
		keystone:       keystone
		tree:           tree
		max_label:      tr.t('bravery.max', {})
		max_key:        r.max_key
		items_label:    tr.t('match.items', {})
		items:          r.items.map(look.item(it))
		quip:           tr.t('bravery.quip.${r.quip}', {})
	}.render(a.card_renderer()!)!
	keystone_name := (data.runes[r.keystone] or { staticdata.Rune{} }).name
	return Page{
		image:   img
		alt:     tr.t('bravery.alt', {
			'challenge': headline
		})
		summary: tr.t('bravery.summary', {
			'challenge': headline
			'spells':    r.spells.map((data.spells[it] or { staticdata.Spell{} }).name).join(' + ')
			'keystone':  keystone_name
			'max':       r.max_key
			'items':     r.items.map(item_name(it)).join(', ')
		})
		labels:  [tr.t('bravery.tab', {})]
		refresh: tr.t('bravery.again', {})
	}
}
