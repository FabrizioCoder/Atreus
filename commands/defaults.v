module commands

import i18n
import input
import json2
import obs
import time
import veyfert
import veyfert.discord

// guard_prefix marks a guard's deny reason as a catalog key: 'i18n:error.cooldown:when=in 12 s'.
// veyfert hands guard reasons to on_guard_error as plain strings (veyfert#6).
const guard_prefix = 'i18n:'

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
	bot.commands.defaults.on_guard_error = fn [app] (mut ctx veyfert.CommandContext, reason string) ! {
		tr := app.translator(info_of(ctx))
		app.answer_error(mut ctx, guard_text(tr, reason))!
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

// answer_error tells the user privately. veyfert does not say whether the interaction was
// answered (veyfert#5), so it tries a new answer first and edits the existing one when that fails.
fn (a &App) answer_error(mut ctx veyfert.CommandContext, text string) ! {
	reply(mut ctx, content: text, ephemeral: true) or { edit(mut ctx, content: text)! }
}

// guard_text turns a deny reason into the user's language.
fn guard_text(tr i18n.Translator, reason string) string {
	if !reason.starts_with(guard_prefix) {
		return reason
	}
	parts := reason[guard_prefix.len..].split(':')
	mut args := i18n.Args{}
	for p in parts[1..] {
		k, v := p.split_once('=') or { continue }
		args[k] = v
	}
	return tr.t(parts[0], args)
}

// deny_key denies with a catalog key; on_guard_error translates it.
pub fn deny_key(key string, args map[string]string) IError {
	mut reason := guard_prefix + key
	for k, v in args {
		reason += ':${k}=${v}'
	}
	return veyfert.deny(reason)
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

// Cooldown lets each user run a command `uses` times per `per`. Unlike veyfert.cooldown it lives
// in the shared store, so it holds across shard processes, and it answers in the user's language.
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

pub fn (mut c Cooldown) check(mut ctx veyfert.CommandContext) ! {
	now := time.now().unix_milli()
	window := c.per.milliseconds()
	slot := now / window
	key := 'atreus:cd:${ctx.path}:${ctx.author().id}:${slot}'
	mut kv := c.app.kv
	used := kv.incr(key, 1, c.per) or {
		// A store outage must not lock everyone out of every command.
		c.app.log.warn('cooldown store failed', obs.err_fields(err))
		return
	}
	if used > c.uses {
		left := (window - now % window + 999) / 1000
		return deny_key('error.cooldown', {
			'seconds': left.str()
		})
	}
}
