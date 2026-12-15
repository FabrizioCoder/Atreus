module commands

import i18n
import json2
import render
import riot
import time
import veyfert

// /rotation (#37): this week's free champions and the new-player rotation. Riot's answer is
// cached for 6 hours (riot.ep_rotation) and the card, keyed by the champions in it, for the
// whole week.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'rotation', description: 'This week’s free champions')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('rotation')]
pub struct RotationCommand {
	app &App
mut:
	region ?Region @[veyfert.Desc: 'The server; the server default when left out']
	cd     Cooldown
}

struct RotationArgs {
	platform string
}

const rotation_ttl = 7 * 24 * time.hour

fn (c RotationCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	caller := info.user_id
	platform := app.region_for(c.region, info) or { riot.Platform.na1 }
	app.deferred(mut ctx, 'rotation', false, fn [app, caller, platform] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(RotationArgs{
			platform: platform.str()
		})
		return app.page_message('rotation', args, caller, 0, app.rotation_page(args, 0,
			false, tr)!, tr)!
	})!
}

// next_tuesday is when the rotation changes: the next Tuesday after `now`.
fn next_tuesday(now time.Time) time.Time {
	mut days := (2 - now.day_of_week() + 7) % 7
	if days == 0 {
		days = 7
	}
	return now.add_days(days)
}

fn (a &App) rotation_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[RotationArgs](raw)!
	platform := riot.parse_platform(args.platform) or { riot.Platform.na1 }
	mut rc := a.riot_client()!
	rot := rc.rotation(platform)!
	look := a.static_look(tr)
	free := rot.free_ids()
	newbies := rot.new_players()
	now := time.utc()
	ends := next_tuesday(now)
	meta := tr.t('rotation.meta', {
		'week': now.week_of_year().str()
		'day':  '${ends.day} ${tr.t('month.short.${ends.month}', {})}'
	})
	names := free.map(look.champion_name(it, ''))
	build := fn [a, tr, look, free, newbies, meta, rot] () !render.Image {
		return render.RotationCard{
			command:     card_command('rotation', tr)
			meta:        meta
			trace:       tr.t('rotation.trace', {})
			title:       tr.t('rotation.title', {})
			count:       tr.t('rotation.count', {
				'n': free.len.str()
			})
			champions:   free.map(render.RotationChampion{
				square: look.square(it)
				name:   look.champion_name(it, '')
			})
			new_label:   tr.t('rotation.new_players', {
				'level': if rot.max_new_player_level > 0 {
					rot.max_new_player_level.str()
				} else {
					'10'
				}
			})
			new_players: newbies.map(look.square(it))
		}.render(a.card_renderer()!)
	}
	// One render per rotation, language and patch: the champions are the version.
	mut cache := render.Cache{
		ttl:     rotation_ttl
		kv:      a.kv
		metrics: a.metrics
	}
	img := cache.get_or_render(render.Key{
		command: 'rotation'
		args:    args.platform
		version: '${free.map(it.str()).join('-')}.${newbies.len}.${look.patch}.${ends.day}'
		locale:  tr.locale.tag
	}, build)!
	return Page{
		image:   img
		alt:     tr.t('rotation.alt', {
			'names': names.join(', ')
		})
		summary: tr.t('rotation.summary', {
			'n':     free.len.str()
			'names': names.join(', ')
		})
		labels:  [tr.t('rotation.tab', {})]
	}
}
