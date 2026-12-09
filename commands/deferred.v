module commands

import i18n
import input
import json2
import obs
import time
import veyfert

// Work builds a reply. It runs on its own thread and never touches the interaction: the runner
// answers with what it returns, so a late or failed Work can never leave the interaction
// unanswered or answer it twice.
pub type Work = fn (tr i18n.Translator) !veyfert.MessageOptions

// Deadlines of a deferred command (#10). Discord needs an answer in 3 seconds, so the command
// defers at once; after `soft` the user sees that it is taking longer, and after `hard` the
// command gives up with a localized timeout message.
pub struct Deadlines {
pub:
	soft time.Duration = 8 * time.second
	hard time.Duration = 30 * time.second
}

struct Outcome {
	reply veyfert.MessageOptions
	err   IError = none
	ok    bool
}

// deferred defers the interaction, runs `work` and edits the deferral with its reply, a
// "taking longer" notice, a timeout message or a localized error. Every Riot-backed command
// answers through it.
pub fn (a &App) deferred(mut ctx veyfert.CommandContext, name string, ephemeral bool, work Work) ! {
	start := time.now()
	info := info_of(ctx)
	tr := a.translator(info)
	rid := obs.request_id()
	log := a.log.with({
		'rid':     json2.Any(rid)
		'command': json2.Any(name)
		'guild':   json2.Any(info.guild_id or { '' })
	})
	ctx.defer_reply(ephemeral) or {
		log.error('defer failed', obs.err_fields(err))
		a.count(name, 'defer_failed', start)
		return err
	}
	results := chan Outcome{cap: 1}
	spawn fn [work, tr, results] () {
		res := work(tr) or {
			results <- Outcome{
				err: err
			}
			return
		}
		results <- Outcome{
			reply: res
			ok:    true
		}
	}()
	mut notified := false
	mut deadline := a.deadlines.soft
	for {
		select {
			out := <-results {
				if out.ok {
					edit(mut ctx, out.reply)!
					a.count(name, 'ok', start)
				} else {
					log.warn('command failed', obs.err_fields(out.err))
					edit(mut ctx, content: a.error_text(tr, out.err, rid))!
					a.count(name, outcome_of(out.err), start)
				}
				return
			}
			deadline {
				if !notified {
					notified = true
					edit(mut ctx, content: tr.t('error.slow', {}))!
					deadline = a.deadlines.hard - a.deadlines.soft
					continue
				}
				log.warn('command timed out', {
					'after_ms': json2.Any(time.since(start).milliseconds())
				})
				edit(mut ctx, content: tr.t('error.timeout', {}))!
				a.count(name, 'timeout', start)
				return
			}
		}
	}
}

// error_text is the message a user sees for a failed command: what to fix for bad input, a
// generic message with a reference for anything else.
pub fn (a &App) error_text(tr i18n.Translator, err IError, rid string) string {
	if err is input.InputError {
		return tr.t(err.problem.key(), {})
	}
	if err is UserError {
		return tr.t(err.key, err.args)
	}
	return tr.t('error.generic_ref', {
		'ref': rid
	})
}

// UserError is a failure the user can act on, with its catalog key.
pub struct UserError {
	Error
pub:
	key  string
	args i18n.Args
}

pub fn (e UserError) msg() string {
	return e.key
}

fn outcome_of(err IError) string {
	if err is input.InputError || err is UserError {
		return 'user_error'
	}
	return 'error'
}

fn (a &App) count(command string, outcome string, start time.Time) {
	mut m := a.metrics
	m.inc('commands_total', 'Commands answered, by outcome', {
		'command': command
		'outcome': outcome
	}, 1)
	m.since('command_seconds', 'Time from the interaction to the final answer', {
		'command': command
	}, start)
}
