// Runs tools/watchdog.sh against stand-ins for docker and curl: what it posts, when, and that it
// posts once. It needs bash, jq and flock, like the host it runs on.
module main

import json2
import os

const script = os.join_path(os.dir(os.dir(os.dir(@FILE))), 'tools', 'watchdog.sh')
const webhook = 'https://discord.example/api/webhooks/1/not-a-real-token'

// docker answers from files: `<container>.state` (JSON) for inspect, `<container>.out` for exec.
const fake_docker = r'#!/usr/bin/env bash
case $1 in
	inspect) cat "$FAKE/$2.state" || { echo "[]"; exit 1; } ;;
	exec) cat "$FAKE/$2.out" ;;
esac
'

// curl keeps its arguments, its stdin and the body it was given; `curl.fails` makes it fail.
const fake_curl = r'#!/usr/bin/env bash
echo "$*" >>"$FAKE/curl.args"
cat >>"$FAKE/curl.stdin"
[[ -e "$FAKE/curl.fails" ]] && exit 22
for a in "$@"; do [[ "$a" == @* ]] && cat "${a#@}" >>"$FAKE/posts"; done
exit 0
'

struct Host {
	dir string
}

fn new_host(name string) !Host {
	h := Host{os.join_path(os.vtmp_dir(), 'atreus_watchdog_${name}_${os.getpid()}')}
	for d in ['bin', 'backups', 'fake'] {
		os.mkdir_all(os.join_path(h.dir, d))!
	}
	for tool, code in {
		'docker': fake_docker
		'curl':   fake_curl
	} {
		path := os.join_path(h.dir, 'bin', tool)
		os.write_file(path, code)!
		os.chmod(path, 0o755)!
	}
	os.write_file(os.join_path(h.dir, 'webhook'), webhook + '\n')!
	os.write_file(os.join_path(h.dir, 'backups', 'atreus-20261214T041001Z.dump'), 'dump')!
	for s in ['bot', 'worker'] {
		h.container(s, 'id-1 0 running none')!
		h.answers(s, 'ok   postgres: ping', '')!
	}
	h.container('postgres', 'id-1 0 running healthy')!
	return h
}

fn (h Host) container(service string, state string) ! {
	p := state.split(' ')
	// Like Docker, State has no Health at all when the container has no health check.
	health := if p[3] == 'none' { '' } else { ',"Health":{"Status":"${p[3]}"}' }
	os.write_file(os.join_path(h.dir, 'fake', 'atreus-${service}.state'), '[{"Id":"${p[0]}","RestartCount":${p[1]},"State":{"Status":"${p[2]}"${health}}}]')!
}

fn (h Host) answers(service string, ready string, metrics string) ! {
	os.write_file(os.join_path(h.dir, 'fake', 'atreus-${service}.out'), 'HTTP/1.1 200 OK\r\n\r\n${ready}\nHTTP/1.1 200 OK\r\n\r\n${metrics}\n')!
}

// round runs the watchdog once and returns what it posted; `more` adds settings.
fn (h Host) round(more string) []string {
	posts := os.join_path(h.dir, 'fake', 'posts')
	os.rm(posts) or {}
	mut command := ['env', 'PATH=${h.dir}/bin:${os.getenv('PATH')}', 'FAKE=${h.dir}/fake',
		'STATE_DIR=${h.dir}/state', 'WEBHOOK_FILE=${h.dir}/webhook', 'BACKUP_DIR=${h.dir}/backups',
		'SERVICES=bot worker postgres', 'MIN_FREE_GB=0']
	if more != '' {
		command << more
	}
	command << ['bash', script]
	r := os.exec(command)
	failing := os.exists(os.join_path(h.dir, 'fake', 'curl.fails'))
	assert failing || r.exit_code == 0, r.output
	mut out := []string{}
	for line in os.read_lines(posts) or { return out } {
		m := json2.decode[json2.Any](line) or { panic(err) }
		out << m.as_map()['content'] or { json2.Any('') }.str()
	}
	return out
}

fn (h Host) clean() {
	os.rmdir_all(h.dir) or {}
}

fn test_a_healthy_stack_says_nothing() ! {
	h := new_host('healthy')!
	defer {
		h.clean()
	}
	for _ in 0 .. 5 {
		assert h.round('') == []
	}
}

fn test_a_stopped_service_alerts_once_and_then_recovers() ! {
	h := new_host('stopped')!
	defer {
		h.clean()
	}
	h.container('bot', 'id-1 0 exited none')!
	assert h.round('') == [], 'one bad minute is not an alert'
	assert h.round('') == []
	assert h.round('') == ['🔴 **atreus-bot** is not running (exited).']
	assert h.round('') == [], 'it says it once'
	h.container('bot', 'id-1 0 running none')!
	assert h.round('') == ['🟢 **atreus-bot** is fine again, after about 4 min.']
	assert h.round('') == []
}

fn test_a_deploy_is_not_an_alert() ! {
	h := new_host('deploy')!
	defer {
		h.clean()
	}
	h.round('')
	os.rm(os.join_path(h.dir, 'fake', 'atreus-bot.state'))!
	assert h.round('') == []
	h.container('bot', 'id-2 0 running none')!
	for _ in 0 .. 4 {
		assert h.round('') == []
	}
}

fn test_readiness_and_health_checks() ! {
	h := new_host('ready')!
	defer {
		h.clean()
	}
	h.answers('bot', 'FAIL shards: 0 of 1 ready\nFAIL redis: redis://:hunter2@redis:6379 refused',
		'')!
	os.write_file(os.join_path(h.dir, 'fake', 'atreus-worker.out'), '')!
	h.container('postgres', 'id-1 0 running unhealthy')!
	assert h.round('PATIENCE=1') == [
		'🔴 **atreus-bot** is not ready: shards: 0 of 1 ready;redis: redis://***@redis:6379 refused\n' +
			'🔴 **atreus-worker** is running but does not answer.\n' +
			'🔴 **atreus-postgres** is running but fails its health check.',
	]
}

fn test_restarts_are_reported_at_most_once_an_hour() ! {
	h := new_host('restarts')!
	defer {
		h.clean()
	}
	assert h.round('') == []
	h.container('worker', 'id-1 1 running none')!
	assert h.round('') == [
		'🟠 **atreus-worker** stopped by itself and Docker started it again (1 restarts so far).',
	]
	h.container('worker', 'id-1 2 running none')!
	assert h.round('') == []
	// A deploy starts from 0 again.
	h.container('worker', 'id-2 0 running none')!
	assert h.round('') == []
}

fn test_a_rejected_key_backups_and_disk() ! {
	h := new_host('rest')!
	defer {
		h.clean()
	}
	calls := 'riot_requests_total{method="match-v5.ids",region="europe",status='
	mut posted := []string{}
	for n in 1 .. 5 {
		h.answers('worker', 'ok   redis: ping', '${calls}"200"} 90\n${calls}"403"} ${n * 10}')!
		posted << h.round('')
	}
	assert posted == [
		'🔴 **Riot** refuses the API key (401 or 403): it may have expired or been replaced.',
	]
	assert h.round('') == ['🟢 **riot-key** is fine again, after about 4 min.']

	os.rm(os.join_path(h.dir, 'backups', 'atreus-20261214T041001Z.dump'))!
	assert h.round('')[0].contains('**Backup**: no new copy of the database in 26 hours')
	assert h.round('MIN_FREE_GB=999999999') == []
	assert h.round('MIN_FREE_GB=999999999')[0].contains('GB free on the host')
}

// A message Discord did not take is tried again, and the URL never shows in the arguments.
fn test_a_failed_post_is_retried_and_the_url_stays_hidden() ! {
	h := new_host('retry')!
	defer {
		h.clean()
	}
	fails := os.join_path(h.dir, 'fake', 'curl.fails')
	h.container('bot', 'id-1 0 exited none')!
	os.write_file(fails, '')!
	assert h.round('PATIENCE=1') == []
	os.rm(fails)!
	assert h.round('PATIENCE=1') == ['🔴 **atreus-bot** is not running (exited).']
	assert h.round('PATIENCE=1') == []
	assert os.read_file(os.join_path(h.dir, 'fake', 'curl.stdin'))!.contains(webhook)
	assert !os.read_file(os.join_path(h.dir, 'fake', 'curl.args'))!.contains('discord')
}
