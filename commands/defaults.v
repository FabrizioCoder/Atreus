module commands

import i18n
import input
import json2
import math
import obs
import time
import veyfert
import veyfert.discord

// install_defaults replaces veyfert's English default answers (option errors, guard denials,
// missing permissions, failed commands) with localized ones that go through `reply`, so no
// user-facing text lives outside the catalogs (#11) and none of them can ping anyone (#12).
pub fn install_defaults(mut bot veyfert.Client, app &App) {
	bot.commands.defaults.on_options_error = fn [app] (mut ctx veyfert.CommandContext, failure IError) ! {
		tr := app.translator(info_of(ctx))
		text := if failure is input.InputError || failure is UserError {
			app.error_text(tr, failure, '')
		} else {
			app.log.info('invalid options', {
				'command': json2.Any(ctx.path)
				'reason':  json2.Any(failure.msg())
			})
			tr.t('error.invalid_options', {})
		}
		app.answer_error(mut ctx, text)!
	}
	bot.commands.defaults.on_guard_stop = fn [app] (mut ctx veyfert.CommandContext, stop veyfert.GuardStop) ! {
		tr := app.translator(info_of(ctx))
		app.answer_error(mut ctx, guard_text(tr, stop))!
	}
	bot.commands.defaults.on_guard_error = fn [app] (mut ctx veyfert.CommandContext, reason string) ! {
		app.answer_error(mut ctx, reason)!
	}
	bot.commands.defaults.on_bot_permissions_fail = fn [app] (mut ctx veyfert.CommandContext, missing discord.Permissions) ! {
		tr := app.translator(info_of(ctx))
		app.answer_error(mut ctx, tr.t('error.bot_missing_permissions', {
			'permissions': permission_names(tr, missing)
		}))!
	}
	bot.commands.defaults.on_permissions_fail = fn [app] (mut ctx veyfert.CommandContext, missing discord.Permissions) ! {
		tr := app.translator(info_of(ctx))
		app.answer_error(mut ctx, tr.t('error.missing_permissions', {
			'permissions': permission_names(tr, missing)
		}))!
	}
	bot.commands.defaults.on_run_error = fn [app] (mut ctx veyfert.CommandContext, failure IError) ! {
		rid := obs.request_id()
		app.log.error('command failed', {
			'rid':     json2.Any(rid)
			'command': json2.Any(ctx.path)
			'error':   json2.Any(failure.msg())
		})
		tr := app.translator(info_of(ctx))
		app.answer_error(mut ctx, app.error_text(tr, failure, rid))!
	}
	bot.commands.defaults.on_internal_error = fn [app] (mut ctx veyfert.CommandContext, failure IError) ! {
		app.log.error('command hook failed', {
			'command': json2.Any(ctx.path)
			'error':   json2.Any(failure.msg())
		})
	}
}

// answer_error tells the user privately: it fills a deferred answer, adds a private followup to
// one already sent, and answers privately otherwise.
fn (a &App) answer_error(mut ctx veyfert.CommandContext, text string) ! {
	if ctx.deferred() {
		edit(mut ctx, content: text)!
	} else if ctx.replied() {
		followup(mut ctx.InteractionContext, content: text, ephemeral: true)!
	} else {
		reply(mut ctx, content: text, ephemeral: true)!
	}
}

// veyfert_keys are the catalog keys of the denials of veyfert's own guards.
const veyfert_keys = {
	'cooldown':   'error.cooldown'
	'guild_only': 'error.guild_only'
}

// guard_text puts a guard's denial in the user's language: its key when the catalog has it,
// its reason otherwise.
fn guard_text(tr i18n.Translator, stop veyfert.GuardStop) string {
	key := veyfert_keys[stop.key] or { stop.key }
	if key != '' && tr.has(key) {
		return tr.t(key, i18n.Args(stop.args.clone()))
	}
	return stop.reason
}

// deny_key denies with a catalog key and its arguments; on_guard_stop translates it.
pub fn deny_key(key string, args map[string]string) IError {
	return veyfert.deny_key(key, args, '')
}

// permission_names names permissions in the user's language, falling back to Discord's name.
fn permission_names(tr i18n.Translator, p discord.Permissions) string {
	mut out := []string{}
	for name in p.names().split(', ') {
		if name == '' {
			continue
		}
		key := 'perm.${name}'
		out << if tr.has(key) { tr.t(key, {}) } else { name.replace('_', ' ') }
	}
	return out.join(', ')
}

// Cooldown lets each user run a command `uses` times per `per`, in fixed windows of the shared
// store, so it holds across shard processes. It stays Atreus's own rather than veyfert's
// cooldown_in because it shares its window with the per-server budget (AbuseGuard) and scales
// with COOLDOWN_SCALE.
pub struct Cooldown {
	app  &App
	uses int
	per  time.Duration
}

pub fn cooldown(app &App, uses int, per time.Duration) Cooldown {
	return Cooldown{
		app:  app
		uses: uses
		per:  per
	}
}

// allowed is the uses per window after the operator's scale (Limits.scale), at least one.
pub fn (c Cooldown) allowed() int {
	n := int(math.round(f64(c.uses) * c.app.limits.scale))
	return if n < 1 { 1 } else { n }
}

pub fn (mut c Cooldown) check(mut ctx veyfert.CommandContext) ! {
	key := 'atreus:cd:${ctx.path}:${ctx.author().id}'
	if left := window_full(c.app, key, c.allowed(), c.per) {
		return deny_key('error.cooldown', {
			'seconds': left.str()
		})
	}
}

// window_full counts one use of `key` in the current fixed window of `per` and returns the
// seconds left in the window when that use is over `uses`; none while there is room. A store
// outage lets the use through: it must not lock everyone out of every command.
fn window_full(app &App, key string, uses int, per time.Duration) ?i64 {
	now := time.now().unix_milli()
	window := per.milliseconds()
	slot := now / window
	mut kv := app.kv
	used := kv.incr('${key}:${slot}', 1, per) or {
		app.log.warn('cooldown store failed', obs.err_fields(err))
		return none
	}
	if used > uses {
		return (window - now % window + 999) / 1000
	}
	return none
}

// Limits are the abuse controls an operator tunes without a release (#64); the bot reads them
// from the environment (docs/configuration.md).
pub struct Limits {
pub:
	// scale multiplies the uses of every per-user cooldown (COOLDOWN_SCALE): 2 allows twice as
	// many, 0.5 half as many, and never fewer than one.
	scale f64 = 1.0
	// guild_per_minute caps the commands of one server per minute, all members and commands
	// together (GUILD_COMMANDS_PER_MINUTE); 0 turns the cap off.
	guild_per_minute int = 120
	// blocked_users and blocked_guilds are refused every command (BLOCKED_USER_IDS,
	// BLOCKED_GUILD_IDS): Discord IDs, for spam or abuse that cooldowns do not stop.
	blocked_users  []string
	blocked_guilds []string
}

// parse_limits reads Limits from the environment's text: `scale` a positive number ('' is 1),
// `users` and `guilds` comma-separated Discord IDs.
pub fn parse_limits(scale string, guild_per_minute int, users string, guilds string) !Limits {
	mut sc := 1.0
	if scale.trim_space() != '' {
		sc = scale.trim_space().f64()
		if sc <= 0 || sc > 100 {
			return error('COOLDOWN_SCALE must be a number above 0 and at most 100, not `${scale}`')
		}
	}
	if guild_per_minute < 0 {
		return error('GUILD_COMMANDS_PER_MINUTE must be 0 (off) or more')
	}
	return Limits{
		scale:            sc
		guild_per_minute: guild_per_minute
		blocked_users:    id_list('BLOCKED_USER_IDS', users)!
		blocked_guilds:   id_list('BLOCKED_GUILD_IDS', guilds)!
	}
}

fn id_list(name string, text string) ![]string {
	mut out := []string{}
	for part in text.split(',') {
		id := part.trim_space()
		if id == '' {
			continue
		}
		if !id.bytes().all(it.is_digit()) {
			return error('${name}: `${id}` is not a Discord ID')
		}
		out << id
	}
	return out
}

// AbuseGuard runs before every command (#64): a blocked user or server is refused, and a
// server past its budget for the minute waits like a user past a cooldown.
pub struct AbuseGuard {
	app &App
}

pub fn (mut g AbuseGuard) check(mut ctx veyfert.CommandContext) ! {
	l := g.app.limits
	info := info_of(ctx)
	guild := info.guild_id or { '' }
	if info.user_id in l.blocked_users || (guild != '' && guild in l.blocked_guilds) {
		g.app.log.info('blocked command', {
			'command': json2.Any(ctx.path)
			'user':    json2.Any(info.user_id)
			'guild':   json2.Any(guild)
		})
		return deny_key('error.blocked', {})
	}
	if guild != '' && l.guild_per_minute > 0 {
		if left := window_full(g.app, 'atreus:gcd:${guild}', l.guild_per_minute, time.minute) {
			return deny_key('error.guild_busy', {
				'seconds': left.str()
			})
		}
	}
}
