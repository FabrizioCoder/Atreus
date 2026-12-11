module commands

import i18n
import input
import json2
import obs
import riot
import sync
import time
import veyfert

// Work builds a reply. It runs on its own thread and never touches the interaction: the runner
// answers with what it returns, so a late or failed Work can never leave the interaction
// unanswered or answer it twice.
pub type Work = fn (tr i18n.Translator) !veyfert.MessageOptions

// InFlight counts the deferred commands still working, so a shutdown (#61) can let them answer
// before the process exits.
@[heap]
pub struct InFlight {
mut:
	mu    &sync.Mutex = sync.new_mutex()
	count int
}

pub fn new_in_flight() &InFlight {
	return &InFlight{}
}

fn (f &InFlight) add(n int) {
	mut s := unsafe { f }
	s.mu.lock()
	s.count += n
	s.mu.unlock()
}

// running is how many deferred commands have not answered yet.
pub fn (f &InFlight) running() int {
	mut s := unsafe { f }
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.count
}

// drain waits until no deferred command is running, or `limit` passes; true when they all
// answered.
pub fn (f &InFlight) drain(limit time.Duration) bool {
	deadline := time.now().add(limit)
	for f.running() > 0 {
		if time.now() > deadline {
			return false
		}
		time.sleep(100 * time.millisecond)
	}
	return true
}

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
	a.in_flight.add(1)
	defer {
		a.in_flight.add(-1)
	}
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
	spawn run_work(work, tr, results)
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

// run_work is a function and not a closure because V never frees what a closure captures: the
// channel holds the reply with its image.
fn run_work(work Work, tr i18n.Translator, results chan Outcome) {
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
	if err is riot.RiotError {
		if text := riot_text(tr, err) {
			return text
		}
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

// riot_text explains a Riot failure the user can do something about: wait, or check what they
// typed. Key and request problems are ours, so they get the generic message (#19).
fn riot_text(tr i18n.Translator, err riot.RiotError) ?string {
	// The breaker's time left, or Riot's Retry-After; 30 s, the breaker's cooldown, otherwise.
	wait := if err.retry_after > 0 { err.retry_after } else { 30 * time.second }
	seconds := int((wait + time.second - 1) / time.second)
	return match err.kind {
		.unavailable {
			tr.t('riot.unavailable', {
				'region':  err.region.to_upper()
				'seconds': seconds.str()
			})
		}
		.rate_limited {
			tr.t('riot.busy', {
				'seconds': seconds.str()
			})
		}
		.not_found {
			tr.t('riot.not_found', {})
		}
		else {
			none
		}
	}
}

fn outcome_of(err IError) string {
	if err is input.InputError || err is UserError {
		return 'user_error'
	}
	if err is riot.RiotError {
		return match err.kind {
			.not_found { 'user_error' }
			.unavailable, .rate_limited { 'riot_unavailable' }
			else { 'error' }
		}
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
