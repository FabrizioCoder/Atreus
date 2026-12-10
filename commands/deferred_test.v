module commands

import i18n
import input
import obs
import riot
import time
import veyfert
import veyfert.testing

@[veyfert.Declare(name: 'slow', description: 'Waits')]
struct Slow {
	app   &App
	delay time.Duration
	fail  int // 0 ok, 1 input error, 2 internal error, 3 Riot down, 4 rate limited
}

fn (s Slow) run(mut ctx veyfert.CommandContext) ! {
	delay := s.delay
	fail := s.fail
	s.app.deferred(mut ctx, 'slow', false, fn [delay, fail] (tr i18n.Translator) !veyfert.MessageOptions {
		time.sleep(delay) // a slow Riot server
		match fail {
			1 {
				return input.InputError{
					problem: .missing_tag
				}
			}
			2 { return error('upstream exploded') }
			3 {
				return riot.RiotError{
					kind:        .unavailable
					region:      'la1'
					method:      'summoner-v4.by-puuid'
					retry_after: 12 * time.second
					detail:      'circuit open'
				}
			}
			4 {
				return riot.RiotError{
					kind:   .rate_limited
					status: 429
				}
			}
			else {}
		}
		return veyfert.MessageOptions{
			content: 'done'
		}
	})!
}

fn slow_app(soft time.Duration, hard time.Duration) &App {
	return &App{
		version:   'test'
		website:   ''
		deadlines: Deadlines{
			soft: soft
			hard: hard
		}
		log:       obs.memory_logger()
		metrics:   obs.new_metrics()
	}
}

// edits returns the bodies of the PATCHes to the original response, in order.
fn edits(api &testing.Transport) []string {
	mut a := unsafe { api }
	return a.requests().filter(it.method == .patch).map(it.body)
}

fn run_slow(app &App, delay time.Duration, fail int, locale string) (string, &testing.Transport) {
	mut api := testing.new_transport()
	mut bot := testing.client(none, api)
	bot.commands.add(Slow{
		app:   app
		delay: delay
		fail:  fail
	})
	first := bot.handle_http(testing.command_interaction('slow', '[]').replace('"locale":"en-US"',
		'"locale":"${locale}"'),
		2 * time.second)
	return first.body, api
}

fn wait_edits(api &testing.Transport, n int) []string {
	for _ in 0 .. 100 {
		e := edits(api)
		if e.len >= n {
			return e
		}
		time.sleep(50 * time.millisecond)
	}
	return edits(api)
}

fn test_defers_at_once_then_edits_with_the_answer() {
	app := slow_app(2 * time.second, 4 * time.second)
	first, api := run_slow(app, 500 * time.millisecond, 0, 'en-US')
	assert first.contains('"type":5'), 'the first answer must be a deferral: ${first}'
	e := wait_edits(api, 1)
	assert e.len == 1 && e[0].contains('done')
}

fn test_slow_riot_gets_a_notice_then_the_answer() {
	app := slow_app(300 * time.millisecond, 3 * time.second)
	first, api := run_slow(app, time.second, 0, 'es-ES')
	assert first.contains('"type":5')
	e := wait_edits(api, 2)
	assert e.len == 2
	assert e[0].contains('Sigo en ello')
	assert e[1].contains('done')
}

fn test_timeout_answers_the_user() {
	app := slow_app(200 * time.millisecond, 500 * time.millisecond)
	_, api := run_slow(app, 3 * time.second, 0, 'en-US')
	e := wait_edits(api, 2)
	assert e.len == 2
	assert e[1].contains('taking longer than expected')
	mut m := app.metrics
	assert m.value('commands_total', {
		'command': 'slow'
		'outcome': 'timeout'
	}) == 1
}

fn test_errors_answer_the_user() {
	app := slow_app(2 * time.second, 4 * time.second)
	_, api := run_slow(app, 10 * time.millisecond, 1, 'en-US')
	e := wait_edits(api, 1)
	assert e[0].contains('Add the tag after a #')
	_, api2 := run_slow(app, 10 * time.millisecond, 2, 'es-419')
	e2 := wait_edits(api2, 1)
	assert e2[0].contains('Algo salió mal') && e2[0].contains('ref ')
	assert !e2[0].contains('upstream exploded'), 'internal errors must not leak to users'
}

// During an outage the user learns which region is down and when to try again (#19).
fn test_riot_outages_are_explained() {
	app := slow_app(2 * time.second, 4 * time.second)
	_, api := run_slow(app, 10 * time.millisecond, 3, 'es-419')
	e := wait_edits(api, 1)
	assert e[0].contains('Riot no responde para LA1') && e[0].contains('12 s'), e[0]
	assert !e[0].contains('circuit'), 'details stay in the logs'
	_, api2 := run_slow(app, 10 * time.millisecond, 4, 'en-US')
	e2 := wait_edits(api2, 1)
	assert e2[0].contains('Try again in 30 s'), e2[0]
}
