module store

import os
import sync
import time

// The PostgreSQL tests need ATREUS_TEST_DATABASE_URL (CI has a service container). They migrate
// the database down and up, so never point it at data you care about.
fn pg_for_tests() ?&Pg {
	url := os.getenv('ATREUS_TEST_DATABASE_URL')
	if url == '' {
		eprintln('skipped: ATREUS_TEST_DATABASE_URL is not set')
		return none
	}
	mut p := connect_pg(url, 4) or { panic(err) }
	return p
}

fn fresh_db() ?&Pg {
	mut p := pg_for_tests()?
	migrate_down(mut p, migrations.len) or { panic(err) }
	migrate_up(mut p) or { panic(err) }
	return p
}

// Migrations apply, roll back and apply again (#24).
fn test_migrations_apply_and_roll_back() ! {
	mut p := pg_for_tests() or { return }
	defer {
		p.close()
	}
	migrate_down(mut p, migrations.len)!
	assert applied(mut p)! == []
	assert migrate_up(mut p)! == migrations.len
	assert applied(mut p)! == migrations.map(it.version)
	assert migrate_up(mut p)! == 0, 'nothing pending'
	tables := p.query("SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public' AND table_name <> 'schema_migrations'")!
	assert col(tables[0], 0).int() == 21
	// Down one step removes the last migration only (the /duo consent, a column), then when a
	// seed was seen, then the Lane Check columns, then the statistics tables, then the live game
	// columns, then rank roles,
	// then the tracking columns, then head-to-head (a column), then the feed tables, then the
	// rest.
	assert migrate_down(mut p, 1)! == 1
	duo := p.query("SELECT count(*) FROM information_schema.columns WHERE table_name = 'users' AND column_name = 'duo_visible'")!
	assert col(duo[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	seen := p.query("SELECT count(*) FROM information_schema.columns WHERE table_name = 'stat_seeds' AND column_name = 'seen_at'")!
	assert col(seen[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	lane := p.query("SELECT count(*) FROM information_schema.columns WHERE table_name = 'users' AND column_name LIKE 'lane\\_check%'")!
	assert col(lane[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	stats := p.query("SELECT count(*) FROM information_schema.tables WHERE table_name LIKE 'stat\\_%'")!
	assert col(stats[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	live := p.query("SELECT count(*) FROM information_schema.columns WHERE table_name = 'tracked_accounts' AND column_name = 'game_champion'")!
	assert col(live[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	roles := p.query("SELECT count(*) FROM information_schema.tables WHERE table_name = 'rank_roles'")!
	assert col(roles[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	tier := p.query("SELECT count(*) FROM information_schema.columns WHERE table_name = 'tracked_accounts' AND column_name = 'tier'")!
	assert col(tier[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	h2h := p.query("SELECT count(*) FROM information_schema.columns WHERE table_name = 'users' AND column_name = 'head_to_head'")!
	assert col(h2h[0], 0) == '0'
	assert migrate_down(mut p, 1)! == 1
	left := p.query("SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public' AND table_name <> 'schema_migrations'")!
	assert col(left[0], 0).int() == 10
	assert migrate_down(mut p, migrations.len)! == migrations.len - 9
	gone := p.query("SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public' AND table_name <> 'schema_migrations'")!
	assert col(gone[0], 0) == '0'
	assert migrate_up(mut p)! == migrations.len
}

// Several processes starting at once apply each migration once.
fn test_concurrent_migrations_apply_once() ! {
	mut p := pg_for_tests() or { return }
	defer {
		p.close()
	}
	migrate_down(mut p, migrations.len)!
	url := os.getenv('ATREUS_TEST_DATABASE_URL')
	ch := chan int{cap: 4}
	for _ in 0 .. 4 {
		spawn fn [url, ch] () {
			mut q := connect_pg(url, 2) or { panic(err) }
			n := migrate_up(mut q) or { panic(err) }
			q.close()
			ch <- n
		}()
	}
	mut total := 0
	for _ in 0 .. 4 {
		total += <-ch
	}
	assert total == migrations.len
}

fn acct(user u64, puuid string) LinkedAccount {
	return LinkedAccount{
		discord_id: user
		puuid:      puuid
		platform:   'la1'
		game_name:  'Player ${puuid}'
		tag_line:   'LAN'
	}
}

// The same contract for the in-memory fake and PostgreSQL.
fn accounts_contract(mut a Accounts) ! {
	a.link(acct(1, 'p1'))!
	time.sleep(1100 * time.millisecond) // linked_at has second precision in the database
	a.link(acct(1, 'p2'))!
	mine := a.accounts(1)!
	assert mine.map(it.puuid) == ['p1', 'p2']
	assert mine[0].is_primary && !mine[1].is_primary, 'the first account is the primary'
	// A PUUID belongs to one Discord user.
	assert a.owner('p1')! == 1 && a.owner('nobody')! == 0
	a.link(acct(2, 'p1')) or { assert err is AccountTaken }
	assert a.accounts(2)!.len == 0
	// Linking again refreshes the Riot ID.
	a.link(LinkedAccount{
		...acct(1, 'p2')
		game_name: 'Renamed'
	})!
	assert a.accounts(1)![1].game_name == 'Renamed'
	assert a.set_primary(1, 'p2')!
	assert a.accounts(1)!.map(it.puuid) == ['p2', 'p1']
	assert !a.set_primary(1, 'nope')!
	// Unlinking the primary promotes the oldest remaining account.
	assert a.unlink(1, 'p2')!
	left := a.accounts(1)!
	assert left.len == 1 && left[0].puuid == 'p1' && left[0].is_primary
	assert !a.unlink(1, 'p2')!
	// Challenges: one per user, gone when closed or expired.
	a.open_challenge(Challenge{
		discord_id: 1
		puuid:      'p9'
		platform:   'la1'
		game_name:  'Nine'
		tag_line:   'LAN'
		icon_id:    7
		expires_at: time.now().add(5 * time.minute)
	})!
	c, ok := a.challenge(1)!
	assert ok && c.icon_id == 7 && c.puuid == 'p9'
	a.close_challenge(1)!
	_, still := a.challenge(1)!
	assert !still, 'a closed challenge cannot be used again'
	a.open_challenge(Challenge{
		discord_id: 3
		puuid:      'p3'
		platform:   'la1'
		game_name:  'Three'
		tag_line:   'LAN'
		icon_id:    1
		expires_at: time.now().add(-time.second)
	})!
	_, live := a.challenge(3)!
	assert !live, 'an expired challenge is not returned'
	assert a.expire_challenges()! == 1
	// Language preference.
	a.set_locale(1, 'es')!
	assert a.locale(1)! == 'es'
	assert a.locale(42)! == ''
	// Head-to-head consent: off until turned on, and it does not touch the language.
	assert !a.head_to_head(1)!
	a.set_head_to_head(1, true)!
	assert a.head_to_head(1)! && a.locale(1)! == 'es'
	assert !a.head_to_head(42)!
	a.set_head_to_head(7, true)!
	a.set_head_to_head(7, false)!
	assert !a.head_to_head(7)!
	// Being suggested by /duo is its own choice.
	assert !a.duo_visible(1)! && !a.duo_visible(42)!
	a.set_duo_visible(1, true)!
	a.set_duo_visible(7, true)!
	assert a.duo_visible(1)! && a.head_to_head(1)! && a.duo_visible(7)! && !a.head_to_head(7)!
	// Lane Check: off until turned on; only users with an account are polled; a game is sent once.
	assert !a.lane_check(1)!
	a.set_lane_check(1, true)!
	a.set_lane_check(99, true)! // no linked account
	assert a.lane_check(1)! && a.head_to_head(1)!
	assert a.lane_checkers(0, 10)! == [u64(1)]
	assert a.lane_checkers(1, 10)! == []
	assert a.lane_game(1, 555)!
	assert !a.lane_game(1, 555)!, 'the same game is sent once'
	assert a.lane_game(1, 556)!
	a.set_lane_check(1, false)!
	assert a.lane_checkers(0, 10)! == []
	a.set_lane_check(1, true)!
	// Forgetting removes everything.
	a.open_challenge(Challenge{
		discord_id: 1
		puuid:      'p8'
		icon_id:    2
		expires_at: time.now().add(time.minute)
	})!
	assert a.forget(1)! == 1
	assert a.accounts(1)!.len == 0
	_, after := a.challenge(1)!
	assert !after
	assert a.locale(1)! == ''
	assert !a.head_to_head(1)! && !a.duo_visible(1)!, 'forgetting clears the consents'
	// The freed PUUID can be linked by someone else.
	a.link(acct(2, 'p1'))!
}

fn test_memory_accounts() ! {
	mut m := new_memory_accounts()
	accounts_contract(mut m)!
}

fn test_pg_accounts() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut a := new_pg_accounts(p)
	accounts_contract(mut a)!
}

fn test_max_accounts() ! {
	mut m := new_memory_accounts()
	for i in 0 .. max_accounts {
		m.link(acct(5, 'x${i}'))!
	}
	m.link(acct(5, 'one-more')) or {
		assert err is TooManyAccounts
		return
	}
	assert false, 'the cap holds'
}

fn guilds_contract(mut g Guilds) ! {
	empty := g.settings(10)!
	assert empty.guild_id == 10 && empty.locale == '' && empty.feed_channel_id == 0
	g.save(GuildSettings{
		guild_id:         10
		locale:           'es'
		default_platform: 'la1'
		feed_channel_id:  1234567890123456789
	})!
	s := g.settings(10)!
	assert s.locale == 'es' && s.default_platform == 'la1' && s.feed_channel_id == 1234567890123456789
	g.save(GuildSettings{
		guild_id: 10
		locale:   'en'
	})!
	assert g.settings(10)!.default_platform == '', 'save replaces every field'
	g.forget(10)!
	assert g.settings(10)!.locale == ''
}

fn test_memory_guilds() ! {
	mut g := new_memory_guilds()
	guilds_contract(mut g)!
}

fn test_pg_guilds() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut g := new_pg_guilds(p)
	guilds_contract(mut g)!
}

fn test_cached_guilds_see_their_own_writes() ! {
	mut inner := new_memory_guilds()
	mut kv := new_memory_kv()
	mut g := new_cached_guilds(inner, kv)
	guilds_contract(mut g)!
	g.save(GuildSettings{
		guild_id: 11
		locale:   'es'
	})!
	// Another process changed it: this one keeps its copy until the TTL ends.
	inner.save(GuildSettings{
		guild_id: 11
		locale:   'en'
	})!
	assert g.settings(11)!.locale == 'es'
	kv.del(guild_key(11))!
	assert g.settings(11)!.locale == 'en'
}

// Deleting a user removes what is derived from their accounts too, and keeps the feeds they
// created without their ID (#28).
fn test_pg_forget_reaches_every_table() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut a := new_pg_accounts(p)
	a.link(acct(1, 'mine'))!
	a.link(acct(2, 'theirs'))!
	for puuid in ['mine', 'theirs'] {
		p.exec("INSERT INTO lp_snapshots VALUES ($1, 'RANKED_SOLO_5x5', now(), 'GOLD', 'II', 50, 10, 9)",
			puuid)!
		p.exec("INSERT INTO tracked_accounts (puuid, platform) VALUES ($1, 'la1')", puuid)!
	}
	p.exec("INSERT INTO matches VALUES ('LA1_1', 'la1', 420, now(), 1800, '16.24', now())")!
	for puuid in ['mine', 'theirs'] {
		p.exec("INSERT INTO match_participants VALUES ('LA1_1', $1, 100, 103, 'MIDDLE', true, 1, 2, 3, 150, 9000, 20000, 15)",
			puuid)!
	}
	p.exec("INSERT INTO subscriptions (guild_id, channel_id, puuid, created_by) VALUES (30, 300, 'theirs', 1)")!
	assert a.forget(1)! == 1
	assert p.query('SELECT puuid FROM lp_snapshots')!.map(col(it, 0)) == ['theirs']
	assert p.query('SELECT puuid FROM tracked_accounts')!.map(col(it, 0)) == ['theirs']
	assert p.query('SELECT puuid FROM match_participants')!.map(col(it, 0)) == ['theirs']
	sub := p.query('SELECT created_by FROM subscriptions')!
	assert sub.len == 1 && col(sub[0], 0) == '0', 'the feed stays, anonymous'
	assert p.query('SELECT 1 FROM users WHERE discord_id = 1')!.len == 0
}

fn test_pg_retention() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	p.exec("INSERT INTO link_challenges VALUES (1, 'x', 'la1', 'A', 'B', 1, now() - interval '1 second', now())")!
	p.exec("INSERT INTO link_challenges VALUES (2, 'y', 'la1', 'A', 'B', 1, now() + interval '5 minutes', now())")!
	p.exec("INSERT INTO lp_snapshots VALUES ('x', 'RANKED_SOLO_5x5', now() - interval '401 days', 'GOLD', 'II', 50, 10, 9)")!
	p.exec("INSERT INTO lp_snapshots VALUES ('x', 'RANKED_SOLO_5x5', now() - interval '399 days', 'GOLD', 'II', 50, 10, 9)")!
	p.exec("INSERT INTO matches VALUES ('LA1_OLD', 'la1', 420, now() - interval '366 days', 1800, '15.1', now())")!
	p.exec("INSERT INTO match_participants VALUES ('LA1_OLD', 'x', 100, 103, 'MIDDLE', true, 1, 2, 3, 150, 9000, 20000, 15)")!
	p.exec("INSERT INTO jobs (kind, done_at) VALUES ('crawl', now() - interval '8 days'), ('crawl', NULL)")!
	r := apply_retention(mut p)!
	assert r == RetentionReport{
		challenges: 1
		snapshots:  1
		matches:    1
		jobs:       1
	}
	assert p.query('SELECT 1 FROM match_participants')!.len == 0, 'participants go with their match'
	assert apply_retention(mut p)!.total() == 0
}

fn snapshots_contract(mut s Snapshots) ! {
	t0 := time.unix(1_700_000_000)
	snap := LpSnapshot{
		puuid:    'p'
		queue:    'RANKED_SOLO_5x5'
		taken_at: t0
		tier:     'EMERALD'
		division: 'II'
		lp:       40
		wins:     10
		losses:   8
	}
	assert s.record(snap)!
	// The same standing an hour later adds nothing; a change does.
	assert !s.record(LpSnapshot{
		...snap
		taken_at: t0.add(time.hour)
	})!
	assert s.record(LpSnapshot{
		...snap
		taken_at: t0.add(2 * time.hour)
		lp:       61
		wins:     11
	})!
	assert s.record(LpSnapshot{
		...snap
		queue:    'RANKED_FLEX_SR'
		taken_at: t0.add(3 * time.hour)
	})!
	got := s.history('p', 'RANKED_SOLO_5x5', t0)!
	assert got.map(it.lp) == [40, 61]
	assert got[1].taken_at.unix() == t0.add(2 * time.hour).unix()
	assert got[0].tier == 'EMERALD' && got[0].division == 'II' && got[0].losses == 8
	assert s.history('p', 'RANKED_SOLO_5x5', t0.add(time.hour))!.len == 1
	assert s.history('other', 'RANKED_SOLO_5x5', t0)!.len == 0
	last, ok := s.latest_before('p', 'RANKED_SOLO_5x5', t0.add(3 * time.hour))!
	assert ok && last.lp == 61 && last.taken_at.unix() == t0.add(2 * time.hour).unix()
	earlier, _ := s.latest_before('p', 'RANKED_SOLO_5x5', t0.add(2 * time.hour))!
	assert earlier.lp == 40, 'strictly before'
	_, none_yet := s.latest_before('p', 'RANKED_SOLO_5x5', t0)!
	assert !none_yet
}

fn test_memory_snapshots() ! {
	mut s := new_memory_snapshots()
	snapshots_contract(mut s)!
}

fn test_pg_snapshots() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut s := new_pg_snapshots(p)
	snapshots_contract(mut s)!
}

fn feeds_contract(mut f Feeds) ! {
	status := ChannelFeed{
		guild_id:   1
		kind:       feed_status
		channel_id: 10
		platform:   'la1'
		locale:     'es'
		created_by: 7
	}
	f.set_feed(status)!
	f.set_feed(ChannelFeed{ ...status, kind: feed_patch, channel_id: 11 })!
	f.set_feed(ChannelFeed{ ...status, guild_id: 2, channel_id: 20 })!
	assert f.feeds(1)!.map(it.kind) == [feed_patch, feed_status]
	assert f.feeds_of(feed_status)!.map(it.channel_id) == [u64(10), 20]
	// A new channel replaces the old one.
	f.set_feed(ChannelFeed{ ...status, channel_id: 12 })!
	assert f.feeds_of(feed_status)!.map(it.channel_id) == [u64(12), 20]
	f.remove_feed(2, feed_status)!
	assert f.feeds_of(feed_status)!.len == 1
	// An item is claimed once; a failed post gives it back.
	post := FeedPost{
		guild_id:   1
		kind:       feed_status
		item:       'incident-5'
		channel_id: 12
	}
	assert f.claim(post)!
	assert !f.claim(post)!
	assert f.post_of(1, feed_status, 'incident-5')!.message_id == 0
	f.mark(FeedPost{ ...post, message_id: 99, version: 'v1' })!
	got := f.post_of(1, feed_status, 'incident-5')!
	assert got.message_id == 99 && got.version == 'v1' && got.channel_id == 12
	assert f.claim(FeedPost{ ...post, guild_id: 2 })!, 'claims are per guild'
	f.unclaim(2, feed_status, 'incident-5')!
	assert f.claim(FeedPost{ ...post, guild_id: 2 })!
	assert f.post_of(3, feed_patch, '16.24')!.message_id == 0
	// Open posts: sent and not closed; a claim without a message is not one.
	f.claim(FeedPost{ ...post, item: 'incident-6' })!
	assert f.open_posts(1, feed_status)!.map(it.item) == ['incident-5']
	assert f.open_posts(1, feed_status)![0].message_id == 99
	f.mark(FeedPost{ ...post, message_id: 99, version: feed_closed })!
	assert f.open_posts(1, feed_status)!.len == 0
}

fn test_memory_feeds() ! {
	mut f := new_memory_feeds()
	feeds_contract(mut f)!
}

fn test_pg_feeds() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut f := new_pg_feeds(p)
	feeds_contract(mut f)!
	// Forgetting a guild removes its feeds and posts.
	mut g := new_pg_guilds(p)
	g.forget(1)!
	assert f.feeds(1)!.len == 0 && f.post_of(1, feed_status, 'incident-5')!.message_id == 0
}

// The job queue (#59): keys, leases, lost leases, retries and dead letters.
fn jobs_contract(mut j Jobs) ! {
	assert j.enqueue(kind: 'a', key: 'a-1', payload: '{"n":1}')!
	assert !j.enqueue(kind: 'a', key: 'a-1')!, 'the key is taken'
	assert j.enqueue(kind: 'b')!
	assert j.enqueue(kind: 'later', run_at: time.now().add(time.hour))!
	first, ok := j.claim('w1', ['a'], 300 * time.millisecond)!
	assert ok && first.kind == 'a' && first.key == 'a-1' && first.attempts == 1
	assert first.payload.contains('"n"')
	_, busy := j.claim('w2', ['a'], 300 * time.millisecond)!
	assert !busy, 'leased to w1'
	assert !j.complete(first.id, 'w2')!, 'not w2s job'
	assert j.extend(first.id, 'w1', 300 * time.millisecond)!
	// w1 dies: its lease runs out and w2 takes the job again.
	time.sleep(450 * time.millisecond)
	again, ok2 := j.claim('w2', ['a'], time.minute)!
	assert ok2 && again.id == first.id && again.attempts == 2
	assert !j.complete(first.id, 'w1')!, 'w1 lost the lease'
	assert !j.extend(first.id, 'w1', time.minute)!
	assert j.complete(first.id, 'w2')!
	assert j.pending('a')! == 0
	_, none_due := j.claim('w1', ['later'], time.minute)!
	assert !none_due, 'not due yet'
	b, okb := j.claim('w1', ['a', 'b'], time.minute)!
	assert okb && b.kind == 'b'
	assert j.complete(b.id, 'w1')!
	// Failures retry, then the job is a dead letter.
	assert j.enqueue(kind: 'f', max_attempts: 2)!
	f1, _ := j.claim('w1', ['f'], time.minute)!
	assert !j.fail(f1.id, 'w1', 'boom 1', 0)!
	f2, okf := j.claim('w1', ['f'], time.minute)!
	assert okf && f2.attempts == 2
	assert j.fail(f2.id, 'w1', 'boom 2', 0)!
	_, gone := j.claim('w1', ['f'], time.minute)!
	assert !gone
	// A worker that dies on the last attempt leaves a dead letter too.
	assert j.enqueue(kind: 'z', max_attempts: 1)!
	_, okz := j.claim('w1', ['z'], 100 * time.millisecond)!
	assert okz
	time.sleep(250 * time.millisecond)
	_, zz := j.claim('w2', ['z'], time.minute)!
	assert !zz
	dead := j.dead(10)!
	assert dead.len == 2, dead.str()
	assert dead.any(it.kind == 'f' && it.last_error == 'boom 2' && it.attempts == 2)
	assert dead.any(it.kind == 'z' && it.last_error == 'lease expired')
	assert j.pending('f')! == 0 && j.pending('later')! == 1
}

fn test_memory_jobs() ! {
	mut j := new_memory_jobs()
	jobs_contract(mut j)!
}

fn test_pg_jobs() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut j := new_pg_jobs(p)
	jobs_contract(mut j)!
}

// Four workers on their own connections drain 40 jobs: every job is claimed exactly once.
fn test_pg_jobs_skip_locked() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut q := new_pg_jobs(p)
	for i in 0 .. 40 {
		q.enqueue(kind: 'n', key: 'n-${i}')!
	}
	mut seen := &[]i64{}
	mut mu := sync.new_mutex()
	mut wg := sync.new_waitgroup()
	for w in 0 .. 4 {
		wg.add(1)
		spawn fn [w, mut seen, mut mu, mut wg] () {
			mut conn := pg_for_tests() or { panic('no db') }
			mut mine := new_pg_jobs(conn)
			for {
				job, ok := mine.claim('w${w}', ['n'], time.minute) or { panic(err) }
				if !ok {
					break
				}
				mu.lock()
				seen << job.id
				mu.unlock()
				mine.complete(job.id, 'w${w}') or { panic(err) }
			}
			conn.close()
			wg.done()
		}()
	}
	wg.wait()
	assert seen.len == 40
	mut unique := map[i64]bool{}
	for id in seen {
		unique[*id] = true
	}
	assert unique.len == 40, 'no job ran twice'
}

fn tracking_contract(mut tr Tracking) ! {
	sub := Subscription{
		guild_id:   1
		channel_id: 10
		puuid:      'a'
		created_by: 7
	}
	who := TrackedAccount{
		platform:  'la1'
		game_name: 'Ana'
		tag_line:  'LAN'
	}
	assert tr.track(sub, who)!
	assert !tr.track(sub, who)!, 'the same subscription twice'
	// Another guild follows the same account: still one account in the registry.
	assert tr.track(Subscription{ ...sub, guild_id: 2, channel_id: 20 }, TrackedAccount{ platform: 'la1' })!
	assert tr.track(Subscription{ ...sub, channel_id: 11 }, TrackedAccount{ platform: 'la1' })!
	assert tr.track(Subscription{ ...sub, puuid: 'b' }, TrackedAccount{ platform: 'kr' })!
	assert tr.subscriptions('a')!.map('${it.guild_id}/${it.channel_id}') == ['1/10', '1/11', '2/20']
	assert tr.guild_subscriptions(1)!.len == 3
	assert tr.guild_accounts(1)! == 2, 'two channels on one account count once'
	assert tr.guild_accounts(2)! == 1
	assert tr.tracked_among(['x', 'b', 'a'])! == ['b', 'a']
	assert tr.tracked_among([])! == []
	assert tr.guild_tracked(1)!.map(it.puuid) == ['a', 'b'], 'two channels on one account list it once'
	assert tr.guild_tracked(2)!.map(it.platform) == ['la1']
	assert tr.guild_tracked(3)! == []
	counts := tr.tier_counts()!
	assert counts[tier_active] == 2 && counts[tier_dormant] == 0

	// Claiming: due accounts only, oldest first, and a claimed account is not due again until
	// its lease runs out.
	t0 := time.unix(time.now().unix() + 60)
	mut a, found := tr.account('a')!
	assert found && a.platform == 'la1' && a.tier == tier_active && a.last_match_id == ''
	assert a.game_name == 'Ana' && a.tag_line == 'LAN'
	assert a.last_checked.unix() <= 0 && a.active_at.unix() <= 0
	a.next_check = t0.add(-time.minute)
	tr.save(a)!
	mut b, _ := tr.account('b')!
	b.next_check = t0.add(-2 * time.minute)
	tr.save(b)!
	got := tr.claim_due(t0, 10, 5 * time.minute)!
	assert got.map(it.puuid) == ['b', 'a']
	assert got[1].next_check.unix() == t0.add(-time.minute).unix(), 'when it was due'
	assert tr.claim_due(t0, 10, 5 * time.minute)!.len == 0
	// Both leases ran out at the same time: the tie goes by PUUID.
	assert tr.claim_due(t0.add(6 * time.minute), 1, 5 * time.minute)!.map(it.puuid) == ['a']

	// save keeps the polling state.
	a = TrackedAccount{
		...a
		tier:          tier_in_game
		last_match_id: 'LA1_9'
		last_checked:  t0
		next_check:    t0.add(time.hour)
		active_at:     t0
		game_id:       42
		game_queue:    420
		game_champion: 103
		game_start:    t0.add(-5 * time.minute)
	}
	tr.save(a)!
	back, _ := tr.account('a')!
	assert back.tier == tier_in_game && back.last_match_id == 'LA1_9' && back.game_id == 42
	assert back.game_queue == 420 && back.game_champion == 103
	assert back.game_start.unix() == t0.add(-5 * time.minute).unix()
	assert tr.guild_tracked(1)![0].game_champion == 103, 'the panel reads the live game'
	// A game still loading has no start.
	tr.save(TrackedAccount{ ...back, game_start: time.Time{} })!
	loading, _ := tr.account('a')!
	assert loading.game_start.unix() <= 0
	tr.save(back)!
	assert back.last_checked.unix() == t0.unix() && back.active_at.unix() == t0.unix()
	assert back.next_check.unix() == t0.add(time.hour).unix()
	assert tr.tier_counts()![tier_in_game] == 1

	// The account stays while anyone follows it.
	assert tr.untrack(1, 10, 'a')!
	assert !tr.untrack(1, 10, 'a')!
	assert tr.untrack(1, 11, 'a')!
	_, still := tr.account('a')!
	assert still, 'guild 2 follows it'
	assert tr.untrack(2, 20, 'a')!
	_, gone := tr.account('a')!
	assert !gone
	assert tr.tracked_among(['a', 'b'])! == ['b']
}

fn test_memory_tracking() ! {
	mut tr := new_memory_tracking()
	tracking_contract(mut tr)!
}

fn test_pg_tracking() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut tr := new_pg_tracking(p)
	tracking_contract(mut tr)!
}

// Two workers claiming at once never poll the same account.
fn test_pg_tracking_claims_skip_locked() ! {
	mut p := fresh_db() or { return }
	defer {
		p.close()
	}
	mut tr := new_pg_tracking(p)
	for i in 0 .. 40 {
		tr.track(Subscription{ guild_id: 1, channel_id: 1, puuid: 'p${i}', created_by: 1 },
			TrackedAccount{ platform: 'la1' })!
	}
	now := time.now().add(time.minute) // past every insert, whatever the clocks say
	mut wg := sync.new_waitgroup()
	mut mu := sync.new_mutex()
	mut seen := &[]string{}
	for _ in 0 .. 4 {
		wg.add(1)
		spawn fn [now, mut wg, mut mu, mut seen] () {
			defer {
				wg.done()
			}
			url := os.getenv('ATREUS_TEST_DATABASE_URL')
			mut q := connect_pg(url, 1) or { panic(err) }
			defer {
				q.close()
			}
			mut t := new_pg_tracking(q)
			for {
				got := t.claim_due(now, 3, time.minute) or { panic(err) }
				if got.len == 0 {
					return
				}
				mu.lock()
				seen << got.map(it.puuid)
				mu.unlock()
			}
		}()
	}
	wg.wait()
	assert seen.len == 40
	mut unique := map[string]bool{}
	for id in seen {
		unique[*id] = true
	}
	assert unique.len == 40
}

fn rank_roles_contract(mut r RankRoleStore) ! {
	_, none_yet := r.rank_roles(1)!
	assert !none_yet
	// Role IDs past 2^53 keep every digit.
	big := u64(1450000000000000123)
	r.save_rank_roles(RankRoles{
		guild_id:   1
		queue:      'RANKED_SOLO_5x5'
		min_tier:   'GOLD'
		roles:      {
			'GOLD':    big
			'DIAMOND': 7
		}
		created_by: 9
	})!
	got, found := r.rank_roles(1)!
	assert found && got.queue == 'RANKED_SOLO_5x5' && got.min_tier == 'GOLD' && got.created_by == 9
	assert got.roles['GOLD'] == big && got.roles['DIAMOND'] == 7
	r.save_rank_roles(RankRoles{
		...got
		queue: 'RANKED_FLEX_SR'
		roles: {
			'GOLD': big
		}
	})!
	again, _ := r.rank_roles(1)!
	assert again.queue == 'RANKED_FLEX_SR' && again.roles.len == 1
	r.remove_rank_roles(1)!
	_, kept := r.rank_roles(1)!
	assert !kept
}

fn test_memory_rank_roles() ! {
	mut r := RankRoleStore(new_memory_rank_roles())
	rank_roles_contract(mut r)!
}

fn test_pg_rank_roles() ! {
	mut p := pg_for_tests() or { return }
	defer {
		p.close()
	}
	migrate_up(mut p)!
	p.exec('DELETE FROM rank_roles')!
	mut r := RankRoleStore(new_pg_rank_roles(p))
	rank_roles_contract(mut r)!
}

fn matches_contract(mut m Matches) ! {
	t0 := time.unix(1_765_000_000)
	early := StoredMatch{
		match_id:   'LA1_1'
		platform:   'la1'
		queue_id:   420
		game_start: t0
		duration_s: 1800
		patch:      '15.24'
	}
	// Starts later but ends first.
	short := StoredMatch{
		...early
		match_id:   'LA1_2'
		queue_id:   440
		game_start: t0.add(10 * time.minute)
		duration_s: 900
	}
	ana := PlayerGame{
		match_id:    'LA1_1'
		puuid:       'ana'
		team_id:     100
		champion_id: 103
		position:    'MIDDLE'
		win:         true
		kills:       7
		deaths:      2
		assists:     9
		cs:          210
		gold:        12000
		damage:      25000
		vision:      30
	}
	m.save(early, [ana, PlayerGame{ ...ana, puuid: 'bo', win: false, champion_id: 64 }])!
	m.save(short, [PlayerGame{ ...ana, match_id: 'LA1_2' }])!
	// Saving again changes nothing; a row missing the first time is added.
	m.save(early, [PlayerGame{ ...ana, kills: 99 }, PlayerGame{ ...ana, puuid: 'cy' }])!

	got := m.recent(['ana', 'bo', 'nobody'], t0, 10)!
	assert got.map('${it.game.match_id}/${it.player.puuid}') == ['LA1_1/ana', 'LA1_1/bo', 'LA1_2/ana'], 'the last to end first'
	first := got[0]
	assert first.game.platform == 'la1' && first.game.queue_id == 420 && first.game.patch == '15.24'
	assert first.game.game_start.unix() == t0.unix() && first.game.duration_s == 1800
	assert first.player.kills == 7, 'the first save stays'
	assert first.player.win && first.player.champion_id == 103 && first.player.position == 'MIDDLE'
	assert first.player.cs == 210 && first.player.gold == 12000 && first.player.damage == 25000
	assert first.player.vision == 30 && first.player.deaths == 2 && first.player.assists == 9
	assert !got[1].player.win && got[1].player.champion_id == 64
	assert m.recent(['ana'], t0, 1)!.map(it.game.match_id) == ['LA1_1']
	// `since` compares with the end of the game.
	assert m.recent(['ana'], t0.add(26 * time.minute), 10)!.map(it.game.match_id) == ['LA1_1']
	assert m.recent(['cy'], t0, 10)!.len == 1
	assert m.recent([], t0, 10)! == []

	// Only the games at least two of the players were in.
	assert m.shared(['ana', 'bo'], t0, 10)!.map('${it.game.match_id}/${it.player.puuid}') == [
		'LA1_1/ana',
		'LA1_1/bo',
	]
	assert m.shared(['ana', 'nobody'], t0, 10)! == []
	assert m.shared(['ana', 'ana'], t0, 10)! == [], 'the same player twice is one'
	assert m.shared(['ana'], t0, 10)! == [] && m.shared([], t0, 10)! == []
	assert m.shared(['ana', 'bo'], t0.add(31 * time.minute), 10)! == []
	assert m.of_match('LA1_1')!.map(it.player.puuid) == ['ana', 'bo', 'cy']
	assert m.of_match('LA1_1')![0] == first
	assert m.of_match('LA1_404')! == []
}

fn test_memory_matches() ! {
	mut m := Matches(new_memory_matches())
	matches_contract(mut m)!
}

fn test_pg_matches() ! {
	mut p := pg_for_tests() or { return }
	defer {
		p.close()
	}
	migrate_up(mut p)!
	p.exec('DELETE FROM matches')!
	mut m := Matches(new_pg_matches(p))
	matches_contract(mut m)!
}

// stat_game is a match of five champions a side: blue ids 10, 20, 30, 40, 50 by role (top to
// support), red 11, 21, 31, 41, 51, with `bottom` replacing blue's 40.
fn stat_game(id string, patch string, tier int, blue_wins bool, bottom int, bans []int) (StatMatch, []StatPlayer) {
	roles := ['TOP', 'JUNGLE', 'MIDDLE', 'BOTTOM', 'UTILITY']
	mut players := []StatPlayer{}
	for team in [100, 200] {
		for i, role in roles {
			mut champion := (i + 1) * 10 + if team == 200 { 1 } else { 0 }
			if team == 100 && role == 'BOTTOM' {
				champion = bottom
			}
			mut opponent := (i + 1) * 10 + if team == 200 { 0 } else { 1 }
			if team == 200 && role == 'BOTTOM' {
				opponent = bottom
			}
			players << StatPlayer{
				team:     team
				role:     role
				champion: champion
				win:      (team == 100) == blue_wins
				opponent: opponent
				spells:   if role == 'UTILITY' { '3,4' } else { '4,7' }
				core:     if champion == 40 { '3031,3046,3094' } else { '' }
			}
		}
	}
	return StatMatch{
		match_id: id
		platform: 'la1'
		patch:    patch
		tier:     tier
		game_end: time.unix(1_765_000_000)
		bans:     bans
	}, players
}

fn find_champion(rows []ChampionStat, role string, champion int) string {
	for r in rows {
		if r.role == role && r.champion == champion {
			return '${r.games}/${r.wins}'
		}
	}
	return '0/0'
}

fn find_pair(rows []PairStat, other_role string, other int) string {
	for r in rows {
		if r.other_role == other_role && r.other == other {
			return '${r.games}/${r.wins}'
		}
	}
	return '0/0'
}

// The sample, counted by hand: two 16.23 games (Emerald, blue wins, bans 1, 2, 2; Silver, red
// wins, ban 1) and one 16.22 game (Master).
fn stats_contract(mut s Stats) ! {
	t0 := time.unix(1_765_000_000)
	// Seeds: new ones are due at once; a known one only gets its tier updated.
	assert s.add_seeds([StatSeed{'a', 'la1', 5, t0, time.Time{}},
		StatSeed{'b', 'la1', 2, t0.add(time.minute), time.Time{}}], t0)! == 2
	assert s.add_seeds([StatSeed{'a', 'la1', 6, t0, time.Time{}}], t0)! == 0
	due := s.due_seeds('la1', t0, 1, t0.add(time.hour))!
	assert due.len == 1 && due[0].puuid == 'a' && due[0].tier == 6
	assert s.due_seeds('la1', t0, 5, t0.add(time.hour))!.len == 0, 'claimed, and b is not due yet'
	assert s.due_seeds('kr', t0.add(time.hour), 5, t0)!.len == 0
	s.crawled('a', t0.add(-time.minute), t0.add(-time.second))!
	again := s.due_seeds('la1', t0, 5, t0.add(time.hour))!
	assert again.map(it.puuid) == ['a'] && again[0].last_match == t0.add(-time.minute)
	// Seeds the ladder stopped showing are dropped, per platform; being seen again keeps one.
	assert s.add_seeds([StatSeed{'c', 'la1', 2, t0, time.Time{}},
		StatSeed{'d', 'kr', 2, t0, time.Time{}}], t0.add(-time.hour))! == 2
	assert s.add_seeds([StatSeed{'e', 'la1', 2, t0, time.Time{}}], t0.add(-time.hour))! == 1
	assert s.add_seeds([StatSeed{'e', 'la1', 2, t0, time.Time{}}], t0)! == 0
	assert s.drop_seeds('la1', t0)! == 1, 'c; d is of another platform and e was seen again'
	assert s.drop_seeds('la1', t0)! == 0
	assert s.drop_seeds('kr', t0)! == 1

	m1, p1 := stat_game('LA1_1', '16.23', 5, true, 40, [1, 2, 2])
	m2, p2 := stat_game('LA1_2', '16.23', 2, false, 42, [1])
	m3, p3 := stat_game('LA1_3', '16.22', 8, true, 40, [])
	assert s.save(m1, p1)!
	assert !s.save(m1, p1)!, 'a match is stored once'
	assert s.save(m2, p2)!
	assert s.save(m3, p3)!
	assert s.unknown(['LA1_9', 'LA1_1', 'LA1_8'])! == ['LA1_9', 'LA1_8']
	assert s.patch_matches('16.23')! == 2
	assert s.patches()!.len == 0, 'nothing aggregated yet'
	s.aggregate('16.23')!
	s.aggregate('16.23')! // rebuilding gives the same numbers
	totals := s.patches()!
	assert totals.map('${it.patch}/${it.bracket}:${it.matches}') == ['16.23/0:2', '16.23/5:1',
		'16.23/7:0']
	all := s.champions('16.23', 0)!
	assert all.len == 11, '10 champions and the second bottom'
	assert find_champion(all, 'TOP', 10) == '2/1'
	assert find_champion(all, 'BOTTOM', 40) == '1/1'
	assert find_champion(all, 'BOTTOM', 42) == '1/0'
	assert find_champion(all, 'BOTTOM', 41) == '2/1'
	emerald := s.champions('16.23', 5)!
	assert emerald.len == 10 && find_champion(emerald, 'BOTTOM', 41) == '1/0'
	assert s.champions('16.23', 7)!.len == 0
	mut bans := s.bans('16.23', 0)!
	bans.sort(a.champion < b.champion)
	assert bans.map('${it.champion}:${it.bans}') == ['1:2', '2:1'], 'a double ban counts once'
	assert s.bans('16.23', 5)!.len == 2
	vs := s.pairs('16.23', 0, pair_vs, 'BOTTOM', 41)!
	assert vs.len == 2 && find_pair(vs, 'BOTTOM', 40) == '1/0'
		&& find_pair(vs, 'BOTTOM', 42) == '1/1'
	assert find_pair(s.pairs('16.23', 0, pair_with, 'BOTTOM', 40)!, 'UTILITY', 50) == '1/1'
	assert find_pair(s.pairs('16.23', 0, pair_with, 'UTILITY', 51)!, 'BOTTOM', 41) == '2/1'
	jungle := s.pairs('16.23', 0, pair_with, 'JUNGLE', 20)!
	assert jungle.len == 2 && find_pair(jungle, 'MIDDLE', 30) == '2/1'
	assert find_pair(jungle, 'TOP', 10) == '2/1'
	assert s.pairs('16.23', 0, pair_with, 'MIDDLE', 30)!.len == 1, 'mid pairs with the jungler only'
	mut adc := s.choices('16.23', 0, 'BOTTOM', 40)!
	adc.sort(a.kind < b.kind)
	assert adc.map('${it.kind}=${it.choice}:${it.games}/${it.wins}') == [
		'core=3031,3046,3094:1/1',
		'spells=4,7:1/1',
	]
	sup := s.choices('16.23', 0, 'UTILITY', 50)!
	assert sup.map('${it.kind}=${it.choice}:${it.games}/${it.wins}') == ['spells=3,4:2/1']
	// Retention: another patch is aggregated, then only 16.23 is kept.
	s.aggregate('16.22')!
	assert s.patches()!.map(it.patch) == ['16.23', '16.23', '16.23', '16.22', '16.22', '16.22']
	assert s.keep_patches(['16.23'])! == 1
	assert s.patches()!.all(it.patch == '16.23')
	assert s.champions('16.22', 0)!.len == 0
	assert s.patch_matches('16.22')! == 0 && s.patch_matches('16.23')! == 2
}

fn test_memory_stats() ! {
	mut s := Stats(new_memory_stats())
	stats_contract(mut s)!
}

fn test_pg_stats() ! {
	mut p := pg_for_tests() or { return }
	defer {
		p.close()
	}
	migrate_up(mut p)!
	// A clean slate: the raw tables (players go with their matches) and the aggregates.
	p.exec('DELETE FROM stat_matches')!
	p.exec('DELETE FROM stat_seeds')!
	p.exec('DELETE FROM stat_totals')!
	p.exec('DELETE FROM stat_champions')!
	p.exec('DELETE FROM stat_bans')!
	p.exec('DELETE FROM stat_pairs')!
	p.exec('DELETE FROM stat_choices')!
	mut s := Stats(new_pg_stats(p))
	stats_contract(mut s)!
}

// V never frees what a closure captures: saving a match must not use one.
fn test_saving_matches_leaves_nothing_in_memory() ! {
	mut p := pg_for_tests() or { return }
	defer {
		p.close()
	}
	migrate_up(mut p)!
	mut s := new_pg_stats(p)
	mut m := new_pg_matches(p)
	game, players := stat_game('LA1_77', '16.23', 5, true, 40, []int{})
	played := []PlayerGame{len: 10, init: PlayerGame{
		match_id: 'LA1_77'
		puuid:    'puuid-${index}'
	}}
	mut before := i64(0)
	for i in 0 .. 1200 {
		if i == 200 {
			before = memory_in_use()
		}
		s.save(game, players.clone())!
		m.save(StoredMatch{ match_id: 'LA1_77', platform: 'la1' }, played.clone())!
	}
	grown := memory_in_use() - before
	p.exec("DELETE FROM stat_matches WHERE match_id = 'LA1_77'")!
	p.exec("DELETE FROM matches WHERE match_id = 'LA1_77'")!
	assert grown < 200_000, '${grown} bytes kept by 1000 matches'
}

fn memory_in_use() i64 {
	gc_collect()
	h := gc_heap_usage()
	return i64(h.heap_size) - i64(h.free_bytes)
}

fn test_patch_order() {
	assert patch_less('16.9', '16.10') && !patch_less('16.10', '16.9') && !patch_less('16.1', '16.1')
	assert patch_less('15.24', '16.1')
	assert stat_tier('emerald') == 5 && stat_tier('CHALLENGER') == 9 && stat_tier('x') == -1
}
