module commands

import i18n
import json2
import store
import veyfert
import veyfert.discord

// /settings: a server's language, default region and feed channel (#27). Only members with
// Manage Server change them.

const text_channel = 0
const announcement_channel = 5

@[veyfert.Contexts('guild')]
@[veyfert.Declare(name: 'settings', description: 'Server language, default region and feed channel')]
@[veyfert.Integrations('guild_install')]
@[veyfert.Locale('settings')]
@[veyfert.Perms('manage_guild')]
pub struct Settings {
	app &App
mut:
	language     ?LanguageChoice  @[veyfert.Desc: 'The language Atreus answers in on this server']
	region       ?Region          @[veyfert.Desc: 'The region used when a command leaves it out']
	feed_channel ?discord.Channel @[veyfert.Channels: 'guild_text,guild_announcement'; veyfert.Desc: 'Where match and rank feeds are posted']
	feed_off     ?bool            @[veyfert.Desc: 'Stop posting feeds']
}

// can_manage reads the member's permissions from the interaction. Discord hides the command from
// other members, but server admins can change who sees it, so it is checked here too.
fn can_manage(ctx &veyfert.InteractionContext) bool {
	member := ctx.member() or { return false }
	p := discord.Permissions.parse(member.permissions or { '0' })
	return p.has(.administrator) || p.has(.manage_guild)
}

fn settings_text(s store.GuildSettings, tr i18n.Translator) string {
	none_text := tr.t('settings.unset', {})
	lang := match s.locale {
		'en' { tr.t('language.name.en', {}) }
		'es' { tr.t('language.name.es', {}) }
		else { tr.t('settings.language_auto', {}) }
	}
	region := if p := region_of(s.default_platform) { p.short() } else { none_text }
	feed := if s.feed_channel_id != 0 { '<#${s.feed_channel_id}>' } else { none_text }
	return [
		'**${tr.t('settings.title', {})}**',
		tr.t('settings.language_line', {
			'value': lang
		}),
		tr.t('settings.region_line', {
			'value': region
		}),
		tr.t('settings.feed_line', {
			'value': feed
		}),
	].join('\n')
}

fn (s Settings) run(mut ctx veyfert.CommandContext) ! {
	app := s.app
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
	language := s.language
	region := s.region
	feed := s.feed_channel
	feed_off := s.feed_off or { false }
	mut client := ctx.client
	app.deferred(mut ctx, 'settings', true, fn [app, guild_id, language, region, feed, feed_off, mut client] (tr0 i18n.Translator) !veyfert.MessageOptions {
		mut guilds := app.guilds
		mut next := guilds.settings(guild_id)!
		changed := language != none || region != none || feed != none || feed_off
		if l := language {
			next = store.GuildSettings{
				...next
				locale: l.saved()
			}
		}
		if r := region {
			next = store.GuildSettings{
				...next
				default_platform: r.platform().str()
			}
		}
		// A new language applies to this answer already.
		tr := if l := i18n.parse(next.locale) {
			if language != none { i18n.new(l) } else { tr0 }
		} else {
			tr0
		}
		if feed_off {
			next = store.GuildSettings{
				...next
				feed_channel_id: 0
			}
		} else if ch := feed {
			check_feed_channel(mut client, ch, guild_id, tr.t('settings.feed_hello', {}))!
			next = store.GuildSettings{
				...next
				feed_channel_id: ch.id.str().u64()
			}
		}
		if changed {
			guilds.save(next)!
			app.log.info('guild settings changed', {
				'guild': json2.Any(guild_id.str())
			})
		}
		mut text := settings_text(next, tr)
		if changed {
			text = tr.t('settings.saved', {}) + '\n\n' + text
		}
		return veyfert.MessageOptions{
			content: text
		}
	})!
}

// check_feed_channel refuses a channel that is not a text or announcement channel of this
// server, or where the bot cannot post: it posts `hello` there, so a working channel is proven
// rather than guessed from permissions.
fn check_feed_channel(mut client veyfert.Client, ch discord.Channel, guild_id u64, hello string) ! {
	args := {
		'channel': '<#${ch.id}>'
	}
	if ch.kind !in [text_channel, announcement_channel] {
		return UserError{
			key:  'settings.channel_kind'
			args: args
		}
	}
	if g := ch.guild_id {
		if g.str().u64() != guild_id {
			return UserError{
				key:  'settings.channel_kind'
				args: args
			}
		}
	}
	post(mut client, ch.id, content: hello) or {
		return UserError{
			key:  'settings.channel_unwritable'
			args: args
		}
	}
}
