module commands

import i18n
import input
import json2
import obs
import render
import riot
import store
import time
import veyfert
import veyfert.discord

// /link proves a user owns a Riot account: they equip a profile icon we pick, and we read it
// back from Riot (#25). Only the icon is checked; nobody is ever asked for a password.

const link_prefix = 'lk:'
const link_file = 'link.png'
const link_lifetime = 20 * time.minute
// Every account owns the starter icons 0 to 28, so any of them can be asked for.
const starter_icons = 29
// Verify reads Riot without the cache; a user gets this many reads a minute.
const link_checks_per_minute = 6

@[veyfert.Declare(name: 'link', description: 'Link your Riot account to Discord')]
@[veyfert.Locale('link')]
pub struct Link {
	app &App
mut:
	riot_id string  @[veyfert.Desc: 'Your Riot ID, like Name#TAG'; veyfert.MaxLength: 64]
	region  ?Region @[veyfert.Desc: 'The account server; the server default when left out']
	cd      Cooldown
	id      input.RiotId
}

fn (mut l Link) check_options(mut ctx veyfert.CommandContext) ! {
	l.id = input.parse_riot_id(l.riot_id)!
}

fn (l Link) run(mut ctx veyfert.CommandContext) ! {
	app := l.app
	info := info_of(ctx)
	p := app.region_for(l.region, info) or {
		return UserError{
			key: 'link.region_needed'
		}
	}
	user := info.user_id.u64()
	id := l.id
	app.deferred(mut ctx, 'link', true, fn [app, user, id, p] (tr i18n.Translator) !veyfert.MessageOptions {
		started := app.start_link(user, id.game_name, id.tag_line, p)!
		return app.link_message(started, tr)!
	})!
}

// region_for is the region option, or the server's default region.
fn (a &App) region_for(r ?Region, info InteractionInfo) ?riot.Platform {
	if picked := r {
		return picked.platform()
	}
	s := a.guild_settings(info.guild_id)?
	return region_of(s.default_platform)
}

struct LinkStart {
	challenge store.Challenge
	current   int // the icon the player has now
}

// LastLink is what "New challenge" needs to start over: the account being linked.
struct LastLink {
	platform  string
	game_name string
	tag_line  string
}

fn last_link_key(user u64) string {
	return 'atreus:link:last:${user}'
}

fn shown_id(game_name string, tag_line string) string {
	return input.escape_markdown('${game_name}#${tag_line}')
}

// start_link finds the account and opens a challenge for it: a starter icon the player does
// not have equipped now.
fn (a &App) start_link(user u64, game_name string, tag_line string, p riot.Platform) !LinkStart {
	mut rc := a.riot_client()!
	acc := rc.account_by_riot_id(p, game_name, tag_line)!
	args := {
		'riot_id': shown_id(acc.game_name, acc.tag_line)
		'region':  p.short()
	}
	mut accounts := a.accounts
	holder := accounts.owner(acc.puuid)!
	if holder == user {
		return UserError{
			key:  'link.already'
			args: args
		}
	}
	if holder != 0 {
		return UserError{
			key:  'link.taken'
			args: args
		}
	}
	if accounts.accounts(user)!.len >= store.max_accounts {
		return UserError{
			key:  'link.too_many'
			args: {
				'max': store.max_accounts.str() // 10: no separators in any locale
			}
		}
	}
	// The account exists everywhere; the summoner only on the server where it plays.
	sum := rc.summoner_fresh(p, acc.puuid) or {
		if riot.is_not_found(err) {
			return UserError{
				key:  'link.no_summoner'
				args: args
			}
		}
		return err
	}
	c := store.Challenge{
		discord_id: user
		puuid:      acc.puuid
		platform:   p.str()
		game_name:  acc.game_name
		tag_line:   acc.tag_line
		icon_id:    pick_icon(sum.profile_icon_id)
		expires_at: time.now().add(link_lifetime)
	}
	accounts.open_challenge(c)!
	mut kv := a.kv
	kv.set(last_link_key(user), json2.encode(LastLink{
		platform:  c.platform
		game_name: c.game_name
		tag_line:  c.tag_line
	}), time.hour) or {}
	return LinkStart{
		challenge: c
		current:   sum.profile_icon_id
	}
}

// pick_icon is a random starter icon other than `current`.
fn pick_icon(current int) int {
	for {
		icon := int(obs.random_between(0, starter_icons))
		if icon != current {
			return icon
		}
	}
	return 0
}

fn link_id(action string, owner u64) string {
	return '${link_prefix}${action}:${owner}'
}

// link_card renders the challenge (#25 design): steps on the left, the icons on the right.
fn (a &App) link_card(s LinkStart, tr i18n.Translator) !render.Image {
	r := a.card_renderer()!
	c := s.challenge
	left := c.expires_at - time.now()
	return render.LinkCard{
		riot_id:      '${c.game_name}#${c.tag_line}'
		meta:         tr.t('link.meta', {
			'minutes': (link_lifetime / time.minute).str()
		})
		title:        tr.t('link.title', {})
		steps:        [tr.t('link.step1', {}), tr.t('link.step2', {}), tr.t('link.step3', {})]
		now_label:    tr.t('link.now', {})
		target_label: tr.t('link.target', {})
		icon_word:    tr.t('link.icon', {})
		expires:      tr.t('link.expires', {})
		trace:        tr.t('link.trace', {})
		current_icon: a.profile_icon(s.current)
		target_icon:  a.profile_icon(c.icon_id)
		icon_id:      c.icon_id
		left:         if left > 0 { left } else { 0 }
	}.render(r)!
}

fn link_args(c store.Challenge) map[string]string {
	return {
		'riot_id': shown_id(c.game_name, c.tag_line)
		'icon':    c.icon_id.str()
		// Discord shows a live countdown for this.
		'expires': '<t:${c.expires_at.unix()}:R>'
	}
}

fn link_components(s LinkStart, tr i18n.Translator) []discord.Component {
	c := s.challenge
	args := link_args(c)
	return [
		discord.text_display(tr.t('link.summary', args)),
		discord.media_gallery(discord.MediaItem{
			media:       discord.Media{
				url: 'attachment://${link_file}'
			}
			description: tr.t('link.alt', args)
		}),
		discord.action_row(discord.button(
			style:     .primary
			label:     tr.t('link.verify', {})
			custom_id: link_id('v', c.discord_id)
		), discord.button(
			label:     tr.t('link.cancel', {})
			custom_id: link_id('c', c.discord_id)
		)),
	]
}

fn (a &App) link_message(s LinkStart, tr i18n.Translator) !veyfert.MessageOptions {
	img := a.link_card(s, tr)!
	return veyfert.MessageOptions{
		components: link_components(s, tr)
		files:      [card_file(link_file, img)]
	}
}

// LinkButtons handles Verify, Cancel and New challenge.
@[veyfert.CustomIdPrefix('lk:')]
pub struct LinkButtons {
	app &App
}

pub fn (h LinkButtons) run(mut ctx veyfert.ComponentContext) ! {
	app := h.app
	tr := app.translator(info_of_interaction(ctx.InteractionContext))
	parts := ctx.custom_id.all_after(link_prefix).split(':')
	if parts.len != 2 {
		return
	}
	action, owner_id := parts[0], parts[1].u64()
	user := ctx.author().id.str().u64()
	if user != owner_id {
		private(mut ctx.InteractionContext, tr.t('link.not_yours', {}))!
		return
	}
	match action {
		'v' { app.verify_link(mut ctx, user, tr)! }
		'c' { app.cancel_link(mut ctx, user, tr)! }
		'n' { app.restart_link(mut ctx, user, tr)! }
		else {}
	}
}

// fail_link tells the user privately what went wrong, with a button to start over. The message
// is Components V2 like the challenge it turns into: Discord refuses to edit a plain message
// into one.
fn fail_link(mut ctx veyfert.ComponentContext, user u64, text string, tr i18n.Translator) ! {
	followup(mut ctx.InteractionContext,
		ephemeral:  true
		components: [
			discord.text_display(text),
			discord.action_row(discord.button(
				style:     .primary
				label:     tr.t('link.new', {})
				custom_id: link_id('n', user)
			)),
		]
	)!
}

fn (a &App) verify_link(mut ctx veyfert.ComponentContext, user u64, tr i18n.Translator) ! {
	mut kv := a.kv
	now := time.now().unix()
	checks := kv.incr('atreus:link:checks:${user}:${now / 60}', 1, time.minute) or { 0 }
	if checks > link_checks_per_minute {
		private(mut ctx.InteractionContext, tr.t('error.cooldown', {
			'seconds': (60 - now % 60).str()
		}))!
		return
	}
	ctx.defer_update()!
	mut accounts := a.accounts
	c, live := accounts.challenge(user)!
	if !live {
		fail_link(mut ctx, user, tr.t('link.expired', {}), tr)!
		return
	}
	p := riot.parse_platform(c.platform) or { return error('bad platform ${c.platform}') }
	mut rc := a.riot_client()!
	sum := rc.summoner_fresh(p, c.puuid) or {
		fail_link(mut ctx, user, a.error_text(tr, err, obs.request_id()), tr)!
		return
	}
	if sum.profile_icon_id != c.icon_id {
		fail_link(mut ctx, user, tr.t('link.wrong_icon', {
			'current': sum.profile_icon_id.str()
			'target':  c.icon_id.str()
		}), tr)!
		return
	}
	args := {
		'riot_id': shown_id(c.game_name, c.tag_line)
		'region':  p.short()
		'max':     tr.int(store.max_accounts)
	}
	accounts.link(store.LinkedAccount{
		discord_id: user
		puuid:      c.puuid
		platform:   c.platform
		game_name:  c.game_name
		tag_line:   c.tag_line
	}) or {
		key := if err is store.AccountTaken {
			'link.taken'
		} else if err is store.TooManyAccounts {
			'link.too_many'
		} else {
			return err
		}
		accounts.close_challenge(user) or {}
		fail_link(mut ctx, user, tr.t(key, args), tr)!
		return
	}
	// A challenge works once.
	accounts.close_challenge(user)!
	kv.del(last_link_key(user)) or {}
	a.log.info('account linked', {
		'platform': json2.Any(c.platform)
	})
	// The new account's /profile summary replaces the challenge; text alone if it fails.
	mut components := [discord.text_display(tr.t('link.done', args))]
	mut card := ?discord.File(none)
	mut keep := []AttachmentRef{} // the challenge image goes; the card, when there is one, stays
	if page := a.profile_page(json2.encode(ProfileArgs{
		platform:  c.platform
		game_name: c.game_name
		tag_line:  c.tag_line
		puuid:     c.puuid
	}), 0, false, tr)
	{
		components << discord.media_gallery(discord.MediaItem{
			media:       discord.Media{
				url: 'attachment://${page_file}'
			}
			description: page.alt
		})
		card = card_file(page_file, page.image)
		keep << AttachmentRef{
			id:          0
			filename:    page_file
			description: page.alt
		}
	} else {
		a.log.warn('profile after link failed', obs.err_fields(err))
	}
	replace_message(mut ctx.InteractionContext, MessageEdit{
		components:  components
		attachments: keep
	}, card)!
}

fn (a &App) cancel_link(mut ctx veyfert.ComponentContext, user u64, tr i18n.Translator) ! {
	ctx.defer_update()!
	mut accounts := a.accounts
	accounts.close_challenge(user)!
	replace_message(mut ctx.InteractionContext, MessageEdit{
		components: [discord.text_display(tr.t('link.cancelled', {}))]
	}, none)!
}

// restart_link turns the message with the error into a new challenge for the same account.
fn (a &App) restart_link(mut ctx veyfert.ComponentContext, user u64, tr i18n.Translator) ! {
	mut kv := a.kv
	got := kv.get(last_link_key(user))!
	if !got.found {
		private(mut ctx.InteractionContext, tr.t('link.start_over', {}))!
		return
	}
	last := json2.decode[LastLink](got.value)!
	p := riot.parse_platform(last.platform) or { return error('bad platform ${last.platform}') }
	ctx.defer_update()!
	started := a.start_link(user, last.game_name, last.tag_line, p) or {
		private(mut ctx.InteractionContext, a.error_text(tr, err, obs.request_id()))!
		return
	}
	img := a.link_card(started, tr)!
	replace_message(mut ctx.InteractionContext, MessageEdit{
		components:  link_components(started, tr)
		attachments: [
			AttachmentRef{
				id:          0
				filename:    link_file
				description: tr.t('link.alt', link_args(started.challenge))
			},
		]
	}, card_file(link_file, img))!
}
