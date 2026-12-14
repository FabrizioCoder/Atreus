module commands

import i18n
import json2
import riot
import store
import veyfert
import veyfert.discord

// /alerts: a server's automatic posts (#38, #41, #37). Each kind goes to one channel: Riot
// status alerts (once per incident, edited as it changes), the patch notes on patch day, the
// free rotation every Tuesday, the weekly leaderboard (#45), edited every Monday, the live panel
// (#47), the recaps (#48) and the moments of members who play together (#77). Only members with
// Manage Server change them.

pub enum FeedChoice {
	status       @[veyfert.Label: 'Riot status']
	patchnotes   @[veyfert.Label: 'Patch notes']
	rotation     @[veyfert.Label: 'Free rotation']
	leaderboard  @[veyfert.Label: 'Weekly leaderboard']
	live         @[veyfert.Label: 'Live panel']
	recap        @[veyfert.Label: 'Daily and weekly recaps']
	moments      @[veyfert.Label: 'Server moments']
}

fn (f FeedChoice) kind() string {
	return match f {
		.status { store.feed_status }
		.patchnotes { store.feed_patch }
		.rotation { store.feed_rotation }
		.leaderboard { store.feed_leaderboard }
		.live { store.feed_live }
		.recap { store.feed_recap }
		.moments { store.feed_moment }
	}
}

@[veyfert.Contexts('guild')]
@[veyfert.Declare(name: 'alerts', description: 'Automatic posts: Riot status, patch notes, free rotation, leaderboard, live panel, recaps, moments')]
@[veyfert.Integrations('guild_install')]
@[veyfert.Locale('alerts')]
@[veyfert.Perms('manage_guild')]
pub struct Alerts {
	app &App
mut:
	feed    ?FeedChoice      @[veyfert.Desc: 'Which posts; leave out to see them all']
	channel ?discord.Channel @[veyfert.Channels: 'guild_text,guild_announcement'; veyfert.Desc: 'Where to post them']
	region  ?Region          @[veyfert.Desc: 'The server whose status and rotation are posted']
	off     ?bool            @[veyfert.Desc: 'Stop these posts']
}

fn alerts_text(feeds []store.ChannelFeed, tr i18n.Translator) string {
	mut lines := ['**${tr.t('alerts.title', {})}**']
	for kind in store.feed_kinds {
		name := tr.t('alerts.kind.${kind}', {})
		lines << if f := feeds.filter(it.kind == kind)[0] {
			region := if p := region_of(f.platform) { ' (${p.short()})' } else { '' }
			tr.t('alerts.line', {
				'kind':    name
				'channel': '<#${f.channel_id}>' + if kind == store.feed_patch { '' } else { region }
			})
		} else {
			tr.t('alerts.line_off', {
				'kind': name
			})
		}
	}
	lines << ''
	lines << tr.t('alerts.how', {})
	return lines.join('\n')
}

fn (a Alerts) run(mut ctx veyfert.CommandContext) ! {
	app := a.app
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
	feed := a.feed
	channel := a.channel
	region := a.region
	off := a.off or { false }
	user_id := info.user_id.u64()
	settings := app.guild_settings(info.guild_id) or { store.GuildSettings{} }
	mut client := ctx.client
	app.deferred(mut ctx, 'alerts', true, fn [app, guild_id, user_id, settings, feed, channel, region, off, mut client] (tr i18n.Translator) !veyfert.MessageOptions {
		mut feeds := app.feeds
		mut done := ''
		if choice := feed {
			kind := choice.kind()
			current := feeds.feeds(guild_id)!.filter(it.kind == kind)
			if off {
				feeds.remove_feed(guild_id, kind)!
				done = tr.t('alerts.removed', {
					'kind': tr.t('alerts.kind.${kind}', {})
				})
			} else if channel != none || (region != none && current.len > 0) {
				platform := if r := region {
					r.platform()
				} else if current.len > 0 && region_of(current[0].platform) != none {
					region_of(current[0].platform) or { riot.Platform.na1 }
				} else {
					region_of(settings.default_platform) or { riot.Platform.na1 }
				}
				mut channel_id := if current.len > 0 { current[0].channel_id } else { u64(0) }
				if ch := channel {
					check_feed_channel(mut client, ch, guild_id, tr.t('alerts.hello.${kind}',
						{
							'region': platform.short()
						}))!
					channel_id = ch.id.str().u64()
				}
				feeds.set_feed(store.ChannelFeed{
					guild_id:   guild_id
					kind:       kind
					channel_id: channel_id
					platform:   platform.str()
					locale:     tr.locale.tag
					created_by: user_id
				})!
				app.log.info('alerts changed', {
					'guild': json2.Any(guild_id.str())
					'kind':  json2.Any(kind)
				})
				done = tr.t('alerts.saved', {})
			} else if current.len == 0 {
				return UserError{
					key: 'alerts.need_channel'
				}
			}
		}
		mut text := alerts_text(feeds.feeds(guild_id)!, tr)
		if done != '' {
			text = done + '\n\n' + text
		}
		return veyfert.MessageOptions{
			content: text
		}
	})!
}
