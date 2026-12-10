module obs

import config
import json2
import net.http
import time

fn test_logger_writes_json_and_redacts() {
	_ := config.Secret.new('the-riot-key-value')
	mut l := memory_logger()
	rl := l.with({
		'rid': json2.Any('abc')
	})
	rl.info('calling with the-riot-key-value', {
		'region': json2.Any('la1')
		'header': json2.Any('X-Riot-Token: the-riot-key-value')
	})
	l.debug('hidden at info?', {})
	lines := l.lines()
	assert lines.len == 2
	obj := json2.decode[json2.Any](lines[0])!.as_map()
	assert obj['msg']!.str() == 'calling with [redacted]'
	assert obj['header']!.str() == 'X-Riot-Token: [redacted]'
	assert obj['rid']!.str() == 'abc'
	assert obj['level']!.str() == 'info'
	assert !lines.join('').contains('the-riot-key-value')
}

fn test_logger_level_filter() {
	mut l := memory_logger()
	l.set_level(.warn)
	l.info('no', {})
	l.warn('yes', {})
	assert l.lines().len == 1
}

fn test_request_ids_are_unique() {
	a := request_id()
	b := request_id()
	assert a.len == 12 && a != b
}

fn test_metrics_exposition() {
	mut m := new_metrics()
	m.inc('riot_requests_total', 'Riot calls', {
		'region': 'la1'
		'status': '200'
	}, 1)
	m.inc('riot_requests_total', 'Riot calls', {
		'status': '200'
		'region': 'la1'
	}, 2)
	m.set('shard_up', 'Shard connected', {
		'shard': '0'
	}, 1)
	m.observe('command_seconds', 'Command latency', {
		'command': 'profile'
	}, 0.3)
	text := m.expose()
	assert text.contains('riot_requests_total{region="la1",status="200"} 3')
	assert text.contains('# TYPE shard_up gauge')
	assert text.contains('command_seconds_bucket{command="profile",le="0.25"} 0')
	assert text.contains('command_seconds_bucket{command="profile",le="0.5"} 1')
	assert text.contains('command_seconds_count{command="profile"} 1')
	assert m.value('riot_requests_total', {
		'region': 'la1'
		'status': '200'
	}) == 3
}

fn test_server_endpoints() ! {
	mut m := new_metrics()
	m.set('up', 'up', {}, 1)
	mut s := new_server(m)
	mut healthy := true
	s.ready('db', fn [healthy] () (bool, string) {
		return healthy, 'pg'
	})
	s.ready('gateway', fn () (bool, string) {
		return false, 'shard 0 down'
	})
	s.page('/health/shards', fn () string {
		return '[{"shard":0}]'
	})
	s.listen('127.0.0.1:0')!
	base := 'http://${s.addr()}'
	time.sleep(50 * time.millisecond)
	assert http.get('${base}/healthz')!.status_code == 200
	r := http.get('${base}/readyz')!
	assert r.status_code == 503
	assert r.body.contains('FAIL gateway: shard 0 down')
	assert r.body.contains('ok   db: pg')
	assert http.get('${base}/metrics')!.body.contains('up 1')
	assert http.get('${base}/health/shards')!.body == '[{"shard":0}]'
	assert http.get('${base}/nope')!.status_code == 404
	s.close()
}
