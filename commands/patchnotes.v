module commands

import i18n
import json2
import render
import staticdata
import time
import veyfert

// /patchnotes (#41): what changed in a patch, from Data Dragon numbers (the sync computes the
// notes, staticdata/notes.v), with Riot's full notes behind a button. /alerts posts the same
// card once per patch per channel.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'patchnotes', description: 'What changed in a patch: buffs, nerfs and adjustments')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('patchnotes')]
pub struct PatchnotesCommand {
	app &App
mut:
	patch ?string @[veyfert.Autocomplete; veyfert.Desc: 'The patch; the current one when left out'; veyfert.MaxLength: 12]
	cd    Cooldown
}

struct PatchArgs {
	patch string // '16.24.1'
}

fn (c PatchnotesCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	patches := c.app.notes_patches()
	typed := ctx.value.trim_space()
	ctx.respond(patches.filter(typed == '' || it.starts_with(typed)).map(veyfert.Choice{
		name:  staticdata.short_patch(it)
		value: it
	})#[..25])!
}

fn (a &App) notes_patches() []string {
	icons := a.icons or { return [] }
	return icons.store.notes_patches()
}

// notes_patch finds the patch asked for: '16.24.1', '16.24' or none for the newest.
fn (a &App) notes_patch(asked ?string) !string {
	patches := a.notes_patches()
	if patches.len == 0 {
		return UserError{
			key: 'patch.not_ready'
		}
	}
	want := (asked or { return patches[0] }).trim_space()
	for p in patches {
		if p == want || staticdata.short_patch(p) == want {
			return p
		}
	}
	return UserError{
		key:  'patch.unknown'
		args: {
			'patch': want
			'list':  patches.map(staticdata.short_patch(it)).join(', ')
		}
	}
}

fn (c PatchnotesCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	caller := info.user_id
	patch := app.notes_patch(c.patch)!
	app.deferred(mut ctx, 'patchnotes', false, fn [app, caller, patch] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(PatchArgs{
			patch: patch
		})
		return app.page_message('patchnotes', args, caller, 0, app.patchnotes_page(args,
			0, false, tr)!, tr)!
	})!
}

// riot_notes_url is Riot's patch notes index in the reader's language: the patch's own page
// has no address that can be built from the Data Dragon version.
fn riot_notes_url(tr i18n.Translator) string {
	site := match tr.locale.tag {
		'es-ES' { 'es-es' }
		'es-419' { 'es-mx' }
		'en-GB' { 'en-gb' }
		else { 'en-us' }
	}
	return 'https://www.leagueoflegends.com/${site}/news/game-updates/'
}

// change_text is one change in words. The arrow keeps its numbers on its line.
fn change_text(ch staticdata.Change, kind string, tr i18n.Translator) string {
	return change_words(ch, kind, tr).replace(' → ', '\u00a0→\u00a0')
}

fn change_words(ch staticdata.Change, kind string, tr i18n.Translator) string {
	args := {
		'slot':   ch.slot
		'before': ch.before
		'after':  ch.after
		'label':  ch.label
	}
	return match ch.field {
		'cooldown' {
			tr.t('patch.change.cooldown', args)
		}
		'cost' {
			tr.t('patch.change.cost', args)
		}
		'range' {
			tr.t('patch.change.range', args)
		}
		'gold' {
			tr.t('patch.change.gold', args)
		}
		'item.stat' {
			if ch.before == '' {
				tr.t('patch.change.stat_added', args)
			} else if ch.after == '' {
				tr.t('patch.change.stat_removed', args)
			} else {
				tr.t('patch.change.item_stat', args)
			}
		}
		'new' {
			tr.t('patch.change.new_${kind}', {})
		}
		'removed' {
			tr.t('patch.change.removed', {})
		}
		else {
			if ch.field.starts_with('stat.') {
				tr.t('patch.change.stat', {
					...args
					'stat': tr.t('patch.${ch.field}', {})
				})
			} else {
				'${ch.before} → ${ch.after}'
			}
		}
	}
}

// subject_text is a row's line: its first change, and how many more there are.
fn subject_text(s staticdata.Subject, tr i18n.Translator) string {
	if s.changes.len == 0 {
		return ''
	}
	first := change_text(s.changes[0], s.kind, tr)
	if s.changes.len == 1 {
		return first
	}
	return tr.p('patch.more', s.changes.len - 1, {
		'text': first
	})
}

// patch_names joins names as a sentence: 'Ahri', 'Ahri and Jinx'.
fn patch_names(names []string, tr i18n.Translator) string {
	return if names.len < 2 {
		names.join('')
	} else {
		names#[..-1].join(', ') + tr.t('patch.and', {}) + names.last()
	}
}

fn patch_headline(up []string, down []string, adjusted int, tr i18n.Translator) string {
	mut parts := []string{}
	if up.len > 0 {
		parts << tr.p('patch.headline.up', up.len, {
			'names': patch_names(up, tr)
		})
	}
	if down.len > 0 {
		parts << tr.p('patch.headline.down', down.len, {
			'names': patch_names(down, tr)
		})
	}
	if parts.len > 0 {
		return parts.join('; ') + '.'
	}
	if adjusted > 0 {
		return tr.p('patch.headline.adjusted', adjusted, {})
	}
	return tr.t('patch.headline.none', {})
}

// PatchView is a patch's notes sorted for the card and the posts.
struct PatchView {
	notes    staticdata.PatchNotes
	buffs    []staticdata.Subject
	nerfs    []staticdata.Subject
	adjusted []staticdata.Subject
	headline string
}

fn patch_view(notes staticdata.PatchNotes, tr i18n.Translator) PatchView {
	mut all := notes.champions.clone()
	all << notes.items
	buffs := all.filter(it.verdict() > 0)
	nerfs := all.filter(it.verdict() < 0)
	adjusted := all.filter(it.verdict() == 0)
	up := buffs.filter(it.kind == 'champion').map(it.name)#[..2]
	down := nerfs.filter(it.kind == 'champion').map(it.name)#[..2]
	return PatchView{
		notes:    notes
		buffs:    buffs
		nerfs:    nerfs
		adjusted: adjusted
		headline: patch_headline(up, down, adjusted.len, tr)
	}
}

fn (a &App) patchnotes_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[PatchArgs](raw)!
	icons := a.icons or {
		return UserError{
			key: 'static.not_ready'
		}
	}
	notes := icons.store.notes(args.patch, staticdata.locale_for(tr.locale.tag)) or {
		return UserError{
			key: 'patch.not_ready'
		}
	}
	v := patch_view(notes, tr)
	look := a.static_look(tr)
	short := staticdata.short_patch(notes.patch)
	row := fn [look, tr] (s staticdata.Subject) render.PatchRow {
		return render.PatchRow{
			icon: if s.kind == 'item' { look.item(s.id.int()) } else { look.square_of(s.id) }
			name: if s.kind == 'champion' { look.champion_name_of(s.id, s.name) } else { s.name }
			text: subject_text(s, tr)
		}
	}
	mut pills := []string{}
	if notes.champions.len > 0 {
		pills << tr.p('patch.pill.champions', notes.champions.len, {})
	}
	if notes.items.len > 0 {
		pills << tr.p('patch.pill.items', notes.items.len, {})
	}
	empty := tr.t('patch.empty', {})
	meta := if day := time.parse('${notes.seen} 00:00:00') {
		'${day.day} ${tr.t('month.short.${day.month}', {})} ${day.year}'
	} else {
		tr.t('patch.since', {
			'patch': staticdata.short_patch(notes.previous)
		})
	}
	build := fn [a, tr, v, row, pills, empty, meta, short] () !render.Image {
		return render.PatchCard{
			command:  card_command('patchnotes', tr)
			meta:     meta
			trace:    tr.t('patch.trace', {})
			label:    tr.t('patch.label', {})
			patch:    short
			headline: v.headline
			pills:    pills
			buffs:    render.PatchColumn{
				title: tr.t('patch.buffs', {})
				rows:  v.buffs#[..3].map(row(it))
				empty: empty
			}
			nerfs:    render.PatchColumn{
				title: tr.t('patch.nerfs', {})
				rows:  v.nerfs#[..3].map(row(it))
				empty: empty
			}
			adjusted: render.PatchColumn{
				title: tr.t('patch.adjusted', {})
				rows:  v.adjusted#[..3].map(row(it))
				empty: empty
			}
		}.render(a.card_renderer()!)
	}
	// Notes never change once computed: one render per patch, language and icon patch.
	mut cache := render.Cache{
		ttl:     30 * 24 * time.hour
		kv:      a.kv
		metrics: a.metrics
	}
	img := cache.get_or_render(render.Key{
		command: 'patchnotes'
		args:    notes.patch
		version: '${look.patch}.${notes.seen}'
		locale:  tr.locale.tag
	}, build)!
	names := fn (list []staticdata.Subject) string {
		return list.map(it.name).join(', ')
	}
	return Page{
		image:      img
		alt:        tr.t('patch.alt', {
			'patch':    short
			'buffs':    names(v.buffs)
			'nerfs':    names(v.nerfs)
			'adjusted': names(v.adjusted)
		})
		summary:    tr.t('patch.summary', {
			'patch':    short
			'headline': v.headline
		})
		labels:     [tr.t('patch.tab', {})]
		link_label: tr.t('patch.link', {})
		link_url:   riot_notes_url(tr)
	}
}

// champion_by_id finds a champion by its Data Dragon ID ('MonkeyKing').
fn (l StaticLook) champion_by_id(id string) ?staticdata.Champion {
	d := l.data?
	for _, c in d.champions {
		if c.id == id {
			return c
		}
	}
	return none
}

fn (l StaticLook) square_of(id string) string {
	c := l.champion_by_id(id) or { return '' }
	return l.square(c.number())
}

fn (l StaticLook) champion_name_of(id string, fallback string) string {
	c := l.champion_by_id(id) or { return fallback }
	return c.name
}
