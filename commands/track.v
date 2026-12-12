module commands

import i18n
import json2
import store
import veyfert
import veyfert.discord

// /track (#43): a server follows players, and the worker posts each of their games as a match
// alert in a channel. The account is tracked once whatever the number of servers following it
// (#42). Only members with Manage Server change what is followed; leaving the player out lists
// it.

@[veyfert.Contexts('guild')]
@[veyfert.Declare(name: 'track', description: 'Follow a player: their games are posted in a channel')]
@[veyfert.Integrations('guild_install')]
@[veyfert.Locale('track')]
@[veyfert.Perms('manage_guild')]
pub struct TrackCommand {
	app &App
mut:
	riot_id ?string          @[veyfert.Desc: 'Riot ID, like Name#TAG; leave out to see who is followed'; veyfert.MaxLength: 64]
	region  ?Region          @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User    @[veyfert.Desc: 'Someone with a linked account']
	channel ?discord.Channel @[veyfert.Channels: 'guild_text,guild_announcement'; veyfert.Desc: 'Where their games are posted; this channel when left out']
	off     ?bool            @[veyfert.Desc: 'Stop following them']
}

// TrackLine is one followed account in the list.
struct TrackLine {
	riot_id  string
	channels []u64
}

fn track_lines(subs []store.Subscription, mut tracking store.Tracking) ![]TrackLine {
	mut order := []string{}
	mut channels := map[string][]u64{}
	for s in subs {
		if s.puuid !in channels {
			order << s.puuid
		}
		channels[s.puuid] << s.channel_id
	}
	mut out := []TrackLine{}
	for puuid in order {
		a, ok := tracking.account(puuid)!
		out << TrackLine{
			riot_id:  if ok && a.game_name != '' { shown_id(a.game_name, a.tag_line) } else { '?' }
			channels: channels[puuid]
		}
	}
	out.sort(a.riot_id.to_lower() < b.riot_id.to_lower())
	return out
}

fn track_text(lines []TrackLine, quota int, tr i18n.Translator) string {
	if lines.len == 0 {
		return tr.t('track.none', {
			'quota': quota.str()
		})
	}
	mut out := ['**${tr.t('track.title', {
		'count': lines.len.str()
		'quota': quota.str()
	})}**']
	for l in lines {
		out << tr.t('track.line', {
			'riot_id':  l.riot_id
			'channels': l.channels.map('<#${it}>').join(', ')
		})
	}
	out << ''
	out << tr.t('track.how', {})
	return out.join('\n')
}

// check_quota refuses a new account when the guild follows `quota` already (#52). It counts
// accounts, not channels: a player followed in one more channel needs no room.
fn check_quota(mut tracking store.Tracking, guild_id u64, puuid string, quota int) ! {
	if tracking.guild_subscriptions(guild_id)!.any(it.puuid == puuid) {
		return
	}
	if tracking.guild_accounts(guild_id)! >= quota {
		return UserError{
			key:  'track.quota'
			args: {
				'quota': quota.str()
			}
		}
	}
}

fn (c TrackCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	guild_id := (info.guild_id or {
		return UserError{
			key: 'error.guild_only'
		}
	}).u64()
	if !can_manage(ctx.InteractionContext) {
		tr := app.translator(info)
		return UserError{
			key:  'error.missing_permissions'
			args: {
				'permissions': permission_names(tr, discord.Permissions.manage_guild)
			}
		}
	}
	user_id := info.user_id.u64()
	off := c.off or { false }
	channel := c.channel
	here := if id := ctx.interaction.channel_id { id.str().u64() } else { u64(0) }
	listing := c.riot_id == none && c.user == none
	target := if listing {
		Target{}
	} else {
		app.profile_target(c.riot_id, c.region, c.user, info)!
	}
	quota := app.tracking_quota
	mut client := ctx.client
	app.deferred(mut ctx, 'track', true, fn [app, guild_id, user_id, off, channel, here, listing, target, quota, mut client] (tr i18n.Translator) !veyfert.MessageOptions {
		mut tracking := app.tracking
		if listing {
			return veyfert.MessageOptions{
				content: track_text(track_lines(tracking.guild_subscriptions(guild_id)!, mut
					tracking)!, quota, tr)
			}
		}
		p := app.resolve_target(target)!
		riot_id := shown_id(p.game_name, p.tag_line)
		if off {
			mut removed := 0
			for s in tracking.guild_subscriptions(guild_id)! {
				if s.puuid == p.puuid && tracking.untrack(guild_id, s.channel_id, p.puuid)! {
					removed++
				}
			}
			return veyfert.MessageOptions{
				content: tr.t(if removed > 0 { 'track.removed' } else { 'track.not_followed' },
					{
						'riot_id': riot_id
					})
			}
		}
		hello := tr.t('track.hello', {
			'riot_id': riot_id
		})
		mut channel_id := here
		if ch := channel {
			check_feed_channel(mut client, ch, guild_id, hello)!
			channel_id = ch.id.str().u64()
		} else {
			post(mut client, discord.Snowflake.parse(here.str())!, content: hello) or {
				return UserError{
					key:  'settings.channel_unwritable'
					args: {
						'channel': '<#${here}>'
					}
				}
			}
		}
		check_quota(mut tracking, guild_id, p.puuid, quota)!
		added := tracking.track(store.Subscription{
			guild_id:   guild_id
			channel_id: channel_id
			puuid:      p.puuid
			created_by: user_id
		}, store.TrackedAccount{
			puuid:     p.puuid
			platform:  p.platform
			game_name: p.game_name
			tag_line:  p.tag_line
		})!
		if added {
			app.log.info('tracking added', {
				'guild': json2.Any(guild_id.str())
			})
		}
		return veyfert.MessageOptions{
			content: tr.t(if added { 'track.added' } else { 'track.already' }, {
				'riot_id': riot_id
				'channel': '<#${channel_id}>'
			})
		}
	})!
}
