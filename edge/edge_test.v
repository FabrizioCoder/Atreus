module edge

import obs
import os
import sync
import time
import veyfert
import veyfert.testing

fn test_split_covers_every_shard_once() {
	for total in [1, 2, 7, 16, 100] {
		for processes in 1 .. total + 1 {
			parts := split(total, processes)!
			assert parts.len == processes
			mut seen := []int{}
			for p in parts {
				p.validate()!
				seen << p.ids()
			}
			assert seen == []int{len: total, init: index}
		}
	}
	if _ := split(4, 5) {
		assert false
	}
}

fn test_topology_from_env() {
	os.unsetenv('SHARD_TOTAL')
	os.unsetenv('SHARD_START')
	os.unsetenv('SHARD_END')
	assert topology_from_env()!.is_all()
	os.setenv('SHARD_TOTAL', '8', true)
	os.setenv('SHARD_START', '4', true)
	t := topology_from_env()!
	assert t.start == 4 && t.end == 8 && t.total == 8
	os.setenv('SHARD_END', '9', true)
	if _ := topology_from_env() {
		assert false
	}
	os.unsetenv('SHARD_TOTAL')
	os.unsetenv('SHARD_START')
	os.unsetenv('SHARD_END')
}

struct Identified {
mut:
	mu     &sync.Mutex = sync.new_mutex()
	shards []string
}

// Two processes with the two halves of 4 shards identify each shard exactly once.
fn test_two_processes_split_the_shards_without_overlap() ! {
	mut gw := testing.start_gateway(31871, ['30'])!
	mut seen := &Identified{}
	mut bots := []&veyfert.Client{}
	for part in split(4, 2)! {
		mut bot := veyfert.new_client(
			token:       'test-token'
			gateway_url: gw.url()
			shards:      part.range()?
			resharding:  veyfert.Resharding{
				interval: 0
			}
		)
		bot.rest.transport = testing.new_transport()
		bot.logger.set_level(.disabled)
		bot.intercept_send(fn [mut seen] (shard int, payload string) ?string {
			if payload.contains('"op":2') {
				shard_field := payload.all_after('"shard":[').all_before(']')
				seen.mu.lock()
				seen.shards << shard_field
				seen.mu.unlock()
			}
			return payload
		})
		spawn fn [mut bot] () {
			bot.run() or {}
		}()
		bots << bot
	}
	deadline := time.now().add(20 * time.second)
	for time.now() < deadline {
		seen.mu.lock()
		n := seen.shards.len
		seen.mu.unlock()
		if n >= 4 {
			break
		}
		time.sleep(100 * time.millisecond)
	}
	for mut b in bots {
		b.stop()
	}
	seen.mu.lock()
	mut got := seen.shards.clone()
	seen.mu.unlock()
	got.sort()
	assert got == ['0,4', '1,4', '2,4', '3,4']
}

fn test_health_follows_lifecycle_events() ! {
	mut gw := testing.start_gateway(31872, ['30'])!
	mut fake_api := testing.new_transport()
	mut bot := testing.client(gw, fake_api)
	mut m := obs.new_metrics()
	mut h := new_shard_health([0], m)
	h.attach(mut bot)
	ok0, _ := h.ready()
	assert !ok0
	spawn fn [mut bot] () {
		bot.run() or {}
	}()
	assert gw.wait_identified(5 * time.second)
	mut ok := false
	for _ in 0 .. 50 {
		ok, _ = h.ready()
		if ok {
			break
		}
		time.sleep(100 * time.millisecond)
	}
	assert ok, h.json()
	assert m.value('shard_up', {
		'shard': '0'
	}) == 1
	gw.dispatch('SOUNDBOARD_SOUNDS', '{"guild_id":"30","soundboard_sounds":[]}')!
	time.sleep(200 * time.millisecond)
	assert h.json().contains('"state":"ready"')
	assert h.json().contains('"guilds":1')
	bot.stop()
}
