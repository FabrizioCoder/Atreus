module commands

import i18n
import json2
import obs
import os
import render
import riot
import riot.fake
import staticdata
import stats
import store
import time
import tracking

// /status and the /alerts posts, against the fake Riot server (kr has two incidents). V compiles
// each _test.v file alone, so this file has its own setup.
const fd_fixtures = os.join_path(os.dir(os.dir(@FILE)), 'riot', 'fake', 'fixtures')

struct FeedSetup {
mut:
	app    &App
	server &fake.Server
}

fn fd_setup() FeedSetup {
	mut server := fake.start(fd_fixtures) or { panic(err) }
	kv := store.new_memory_kv()
	rc := riot.new_client(riot.HttpTransport{}, riot.new_memory_limiter([
		riot.Limit{100, time.second},
	]), kv, riot.ClientOptions{
		key:      fn () string {
			return 'RGAPI-test' // gitleaks:allow (fake)
		}
		base_url: server.base_url()
	})
	return FeedSetup{
		app:    &App{
			version:  'test'
			website:  ''
			log:      obs.memory_logger()
			metrics:  obs.new_metrics()
			kv:       kv
			riot:     rc
			renderer: render.new_renderer() or { panic(err) }
		}
		server: server
	}
}

fn (mut s FeedSetup) close() {
	s.server.close()
}

struct Sent {
	channel    u64
	message    u64
	content    string
	edit       bool
	components string
}

// FakeOutbox records posts; `fail` refuses the next sends for a while, `gone` for good.
@[heap]
struct FakeOutbox {
mut:
	sent []Sent
	next u64 = 1000
	fail int
	gone bool
}

fn (mut o FakeOutbox) send(channel u64, m FeedMessage) !u64 {
	if o.gone {
		return Unreachable{
			reason: 'Unknown Channel'
		}
	}
	if o.fail > 0 {
		o.fail--
		return error('Missing Access')
	}
	assert m.card.png.len > 0
	o.next++
	o.sent << Sent{
		channel:    channel
		message:    o.next
		content:    m.content
		components: json2.encode(m.components)
	}
	return o.next
}

fn (mut o FakeOutbox) edit(channel u64, message u64, m FeedMessage) ! {
	if o.gone {
		return Unreachable{
			reason: 'Unknown Message'
		}
	}
	o.sent << Sent{
		channel: channel
		message: message
		content: m.content
		edit:    true
	}
}

fn kr_status(mut s FeedSetup) !riot.PlatformStatus {
	mut rc := s.app.riot_client()!
	return rc.status(.kr)!
}

fn test_status_page() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	f := s.app.pagers['status'] or {
		// add_all is not run here: render the page directly.
		fn [s] (args string, page int, fresh bool, tr i18n.Translator) !Page {
			return s.app.status_page(args, page, fresh, tr)
		}
	}
	p := f('{"platform":"kr"}', 0, false, en)!
	assert p.image.width == 1200 && p.image.height == render.height_status
	assert p.summary == '**KR status**: 2 incidents', p.summary
	assert p.alt.contains('Gameplay Issues: incident'), p.alt
	assert p.refresh == 'Refresh'
	es := i18n.new(i18n.latam_spanish)
	assert f('{"platform":"kr"}', 0, false, es)!.summary == '**Estado de KR**: 2 incidentes'
}

fn test_status_rows() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	st := kr_status(mut s)!
	now := time.parse_rfc3339('2026-12-09T18:30:00Z')!
	rows := status_rows(st, 'en_US', now, en)
	assert rows.len == 2
	// Critical before warning, whatever Riot's order.
	assert status_entries(st).map(it.incident_severity) == ['critical', 'warning']
	assert rows[0].state == .incident && rows[0].label == 'Incident'
	assert rows[0].name == 'Gameplay Issues'
	assert rows[0].message == 'We’ve identified a problem impacting gameplay for some players, and are working on a fix.', rows[0].message
	assert rows[0].since == '1 h'
	assert status_rows(st, 'es_MX', now, i18n.new(i18n.latam_spanish))[0].name == 'Problemas de jugabilidad'
	// Nothing going on: one operational row. Finished maintenance does not count.
	calm := riot.PlatformStatus{
		id:           'KR'
		maintenances: [riot.StatusEntry{
			id:                 1
			maintenance_status: 'complete'
		}]
	}
	ok := status_rows(calm, 'en_US', now, en)
	assert ok.len == 1 && ok[0].state == .operational && ok[0].message == 'No problems reported.'
	assert status_headline(calm, en) == 'all services operational'
	assert status_state(calm) == .operational && status_state(st) == .incident
	work := riot.PlatformStatus{
		maintenances: [riot.StatusEntry{
			id:                 2
			maintenance_status: 'in_progress'
		}]
	}
	assert status_state(work) == .maintenance
	assert status_rows(work, 'en_US', now, en)[0].label == 'Maintenance'
	assert status_headline(work, en) == '1 maintenance'
}

fn status_feed_of(guild u64, channel u64) store.ChannelFeed {
	return store.ChannelFeed{
		guild_id:   guild
		kind:       store.feed_status
		channel_id: channel
		platform:   'kr'
		locale:     'en-US'
	}
}

// Alerts post once per incident, are edited when Riot updates it, and once more when resolved.
fn test_status_alerts_post_once_and_follow_the_incident() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut feeds := s.app.feeds
	feeds.set_feed(status_feed_of(1, 10))!
	feeds.set_feed(status_feed_of(2, 20))!
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	now := time.utc()
	r := p.round(now)
	assert r.posted == 4 && r.edited == 0 && r.failed == 0, '${r}'
	assert out.sent.filter(it.channel == 10).map(it.content) == [
		'**KR** · incident: Gameplay Issues',
		'**KR** · incident: Gameplay Issues',
	]
	assert p.round(now) == FeedReport{}, 'nothing new'
	// Riot publishes an update to one incident: its post is edited, in its own channel.
	st := kr_status(mut s)!
	first := st.incidents[0]
	updated := riot.PlatformStatus{
		...st
		incidents: [
			riot.StatusEntry{
				...first
				updates: [
					riot.StatusUpdate{
						id:           first.updates[0].id + 1
						publish:      true
						created_at:   '2026-12-09T19:00:00+00:00'
						translations: [riot.Translation{'en_US', 'A fix is rolling out.'}]
					},
				]
			},
			st.incidents[1],
		]
	}
	mut cards := StatusCards{}
	mut report := FeedReport{}
	f1 := status_feed_of(1, 10)
	p.status_feed(f1, .kr, updated, now, mut cards, mut report)!
	assert report.edited == 1 && report.posted == 0
	assert out.sent.last().edit && out.sent.last().channel == 10
	assert out.sent.last().content == '**KR** · incident, updated: Gameplay Issues'
	p.status_feed(f1, .kr, updated, now, mut cards, mut report)!
	assert report.edited == 1, 'the same version is not edited again'
	// The second incident is gone: its post says resolved, and is never touched again.
	gone := riot.PlatformStatus{
		...updated
		incidents: [updated.incidents[0]]
	}
	p.status_feed(f1, .kr, gone, now, mut cards, mut report)!
	assert report.edited == 2
	assert out.sent.last().content == '**KR** · resolved. The current status:'
	p.status_feed(f1, .kr, gone, now, mut cards, mut report)!
	assert report.edited == 2
	assert feeds.open_posts(1, store.feed_status)!.len == 1
}

// A post Discord refuses is not lost: the next round tries again.
fn test_status_alert_retries_after_a_failed_post() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut feeds := s.app.feeds
	feeds.set_feed(status_feed_of(1, 10))!
	mut out := &FakeOutbox{
		fail: 1
	}
	mut p := new_feed_poster(s.app, out)
	r := p.round(time.utc())
	assert r.posted == 1 && r.failed == 1, '${r}'
	assert p.round(time.utc()).posted == 1
	assert p.round(time.utc()).posted == 0
	assert out.sent.len == 2
}

// A channel or message that is gone is not retried every round.
fn test_status_alerts_stop_on_a_gone_channel_or_message() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut feeds := s.app.feeds
	feeds.set_feed(status_feed_of(1, 10))!
	mut out := &FakeOutbox{
		gone: true
	}
	mut p := new_feed_poster(s.app, out)
	assert p.round(time.utc()).failed == 2
	assert p.round(time.utc()) == FeedReport{}, 'not retried'
	// A message deleted by a moderator: the resolve edit fails once, then it is left alone.
	feeds.set_feed(status_feed_of(2, 20))!
	out.gone = false
	assert p.round(time.utc()).posted == 2
	out.gone = true
	mut cards := StatusCards{}
	mut report := FeedReport{}
	calm := riot.PlatformStatus{
		id: 'KR'
	}
	p.status_feed(status_feed_of(2, 20), .kr, calm, time.utc(), mut cards, mut report)!
	assert report.failed == 2
	p.status_feed(status_feed_of(2, 20), .kr, calm, time.utc(), mut cards, mut report)!
	assert report.failed == 2
	assert feeds.open_posts(2, store.feed_status)!.len == 0
}

// A feed moved to another region leaves the old region's posts alone.
fn test_status_alerts_of_another_region_are_not_resolved() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut feeds := s.app.feeds
	feeds.set_feed(status_feed_of(1, 10))!
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	assert p.round(time.utc()).posted == 2
	mut cards := StatusCards{}
	mut report := FeedReport{}
	p.status_feed(store.ChannelFeed{ ...status_feed_of(1, 10), platform: 'euw1' }, .euw1,
		riot.PlatformStatus{}, time.utc(), mut cards, mut report)!
	assert report == FeedReport{}
	assert feeds.open_posts(1, store.feed_status)!.len == 2
}

fn test_rotation_feed_posts_each_rotation_once() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut feeds := s.app.feeds
	feeds.set_feed(store.ChannelFeed{
		guild_id:   1
		kind:       store.feed_rotation
		channel_id: 10
		platform:   'kr'
		locale:     'es-419'
	})!
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	assert p.round(time.utc()).posted == 1
	assert p.round(time.utc()).posted == 0
	assert out.sent[0].content.starts_with('**KR** · nueva rotación gratuita\n**20 campeones gratis**'), out.sent[0].content
}

// with_notes gives the app a static store holding patch notes for 16.24.1 and 16.23.1.
fn with_notes(mut s FeedSetup) !string {
	dir := os.join_path(os.vtmp_dir(), 'atreus-notes-${os.getpid()}')
	os.rmdir_all(dir) or {}
	mut st := staticdata.new_store(dir)
	for patch in ['16.24.1', '16.23.1'] {
		for locale in staticdata.locales {
			n := staticdata.PatchNotes{
				patch:     patch
				previous:  '16.22.1'
				locale:    locale
				seen:      if patch == '16.24.1' { '2026-12-02' } else { '' }
				champions: [
					staticdata.Subject{
						kind:    'champion'
						id:      'Ahri'
						name:    'Ahri'
						changes: [staticdata.Change{
							field:  'cooldown'
							slot:   'Q'
							before: '7–5'
							after:  '6–4'
							sign:   1
						}]
					},
					staticdata.Subject{
						kind:    'champion'
						id:      'Leona'
						name:    'Leona'
						changes: [staticdata.Change{
							field:  'stat.armor'
							before: '43'
							after:  '38'
							sign:   -1
						}, staticdata.Change{
							field:  'stat.hp'
							before: '646'
							after:  '640'
							sign:   -1
						}]
					},
				]
				items:     [
					staticdata.Subject{
						kind:    'item'
						id:      '3031'
						name:    'Infinity Edge'
						changes: [staticdata.Change{
							field:  'gold'
							before: '3450'
							after:  '3500'
							sign:   -1
						}, staticdata.Change{
							field:  'item.stat'
							label:  'Attack Damage'
							before: '65'
							after:  '70'
							sign:   1
						}]
					},
				]
			}
			file := st.notes_file(patch, locale)
			os.mkdir_all(os.dir(file))!
			os.write_file(file, json2.encode(n))!
		}
	}
	mut app := unsafe { s.app }
	app.icons = staticdata.new_syncer(mut st, fn (url string) ![]u8 {
		return error('offline')
	}, staticdata.SyncOptions{})
	return dir
}

fn test_patchnotes_page() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	dir := with_notes(mut s)!
	defer {
		os.rmdir_all(dir) or {}
	}
	assert s.app.notes_patch(none)! == '16.24.1'
	assert s.app.notes_patch('16.23')! == '16.23.1'
	s.app.notes_patch('15.1') or {
		assert err.msg() == 'patch.unknown'
		assert (err as UserError).args['list'] == '16.24, 16.23'
	}
	en := i18n.new(i18n.english)
	p := s.app.patchnotes_page('{"patch":"16.24.1"}', 0, false, en)!
	assert p.image.width == 1200 && p.image.height == render.height_build
	assert p.summary == '**Patch 16.24**: Ahri goes up; Leona goes down.', p.summary
	assert p.alt == 'Patch 16.24. Buffs: Ahri. Nerfs: Leona. Adjustments: Infinity Edge.', p.alt
	assert p.link_url == 'https://www.leagueoflegends.com/en-us/news/game-updates/'
	es := i18n.new(i18n.latam_spanish)
	pe := s.app.patchnotes_page('{"patch":"16.24.1"}', 0, false, es)!
	assert pe.summary == '**Parche 16.24**: Ahri sube; Leona baja.'
	assert pe.link_url.contains('/es-mx/')
}

fn test_patch_change_texts() {
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.latam_spanish)
	cd := staticdata.Change{
		field:  'cooldown'
		slot:   'R'
		before: '130–90'
		after:  '130–110'
	}
	assert change_text(cd, 'champion', en) == 'R cooldown 130–90\u00a0→\u00a0130–110 s'
	assert change_text(cd, 'champion', es).starts_with('Enfriamiento de R 130–90')
	armor := staticdata.Change{
		field:  'stat.armorperlevel'
		before: '4.2'
		after:  '4.6'
	}
	assert change_text(armor, 'champion', es) == 'Armadura por nivel 4.2\u00a0→\u00a04.6'
	assert change_text(staticdata.Change{ field: 'new' }, 'item', en) == 'New item'
	assert change_text(staticdata.Change{ field: 'item.stat', label: 'Armor', after: '30' },
		'item', en) == 'New: 30 Armor'
	two := staticdata.Subject{
		kind:    'champion'
		changes: [armor, cd]
	}
	assert subject_text(two, en) == 'Armor per level 4.2\u00a0→\u00a04.6 (+1\u00a0more)'
	assert patch_headline([], [], 0, en) == 'A light patch: no champion or item numbers changed.'
	assert patch_headline([], [], 3, es) == '3 ajustes, sin mejoras ni debilitamientos claros.'
	assert patch_headline(['Ahri', 'Jinx'], [], 0, es) == 'Ahri y Jinx suben.'
}

// The patch-day post goes out once per patch per channel.
fn test_patch_feed_posts_each_patch_once() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	dir := with_notes(mut s)!
	defer {
		os.rmdir_all(dir) or {}
	}
	mut feeds := s.app.feeds
	for guild in [u64(1), 2] {
		feeds.set_feed(store.ChannelFeed{
			guild_id:   guild
			kind:       store.feed_patch
			channel_id: guild * 10
			locale:     if guild == 1 { 'en-US' } else { 'es-419' }
		})!
	}
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	assert p.round(time.utc()).posted == 2
	assert p.round(time.utc()).posted == 0
	assert out.sent[0].content.starts_with('**Patch 16.24 is out** · [Riot’s full notes](<https://www.leagueoflegends.com/en-us/news/game-updates/>)\n**Patch 16.24**:'), out.sent[0].content
	assert out.sent[1].content.starts_with('**Ya salió el parche 16.24**')
	assert feeds.post_of(2, store.feed_patch, '16.24.1')!.message_id != 0
}

// Match alerts (#43): one post per guild, whatever the retries and the channels following.
fn test_match_alerts_post_once_per_guild() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut out := &FakeOutbox{}
	puuid := 'fake-puuid-002-${'x'.repeat(60)}'
	n := tracking.Notice{
		kind:       'match'
		guild_id:   1
		channel_id: 10
		puuid:      puuid
		platform:   'kr'
		match_id:   'KR_1000000001'
		queue:      'RANKED_SOLO_5x5'
	}
	s.app.match_alert(n, mut out)!
	s.app.match_alert(n, mut out)! // the job ran again
	s.app.match_alert(tracking.Notice{ ...n, channel_id: 11 }, mut out)! // another channel, same guild
	assert out.sent.len == 1
	assert out.sent[0].channel == 10
	assert out.sent[0].content.contains('Player 3'), out.sent[0].content
	// Scoreboard and Timeline answer privately; the alert itself never changes.
	assert out.sent[0].components.count('al:') == 2, out.sent[0].components
	mut feeds := s.app.feeds
	assert feeds.post_of(1, feed_match, 'KR_1000000001:${puuid}')!.message_id == out.sent[0].message

	s.app.match_alert(tracking.Notice{ ...n, guild_id: 2, channel_id: 20 }, mut out)!
	assert out.sent.len == 2

	// A failed send fails the job, which retries and posts.
	out.fail = 1
	g3 := tracking.Notice{
		...n
		guild_id:   3
		channel_id: 30
	}
	if _ := s.app.match_alert(g3, mut out) {
		assert false, 'the send failed'
	}
	s.app.match_alert(g3, mut out)!
	assert out.sent.len == 3

	// A channel that is gone stops following the player.
	mut t := s.app.tracking
	t.track(store.Subscription{ guild_id: 4, channel_id: 40, puuid: puuid, created_by: 1 },
		store.TrackedAccount{ platform: 'kr' })!
	out.gone = true
	s.app.match_alert(tracking.Notice{ ...n, guild_id: 4, channel_id: 40 }, mut out)!
	assert t.subscriptions(puuid)!.len == 0
}

// /track refuses a new account past the server's quota, with the quota in the message (#52).
fn test_track_quota() ! {
	mut t := store.Tracking(store.new_memory_tracking())
	for i in 0 .. 2 {
		t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: 'p${i}', created_by: 1 },
			store.TrackedAccount{ platform: 'kr' })!
	}
	check_quota(mut t, 1, 'p2', 3)!
	check_quota(mut t, 1, 'p0', 2)! // already followed: another channel needs no room
	check_quota(mut t, 2, 'p2', 2)! // the quota is per server
	check_quota(mut t, 1, 'p2', 2) or {
		assert err is UserError
		e := err as UserError
		assert e.key == 'track.quota' && e.args['quota'] == '2'
		en := i18n.new(i18n.english)
		assert en.t(e.key, e.args).contains('already follows 2 players')
		lines := [TrackLine{
			riot_id:  'A#1'
			channels: [u64(10)]
		}]
		assert track_text(lines, 2, en).contains('1 of 2')
		return
	}
	assert false, 'over the quota'
}

// Rank announcements (#44): a promotion posts its card once per guild, a series in progress
// posts nothing, and placements and demotions are announced too.
fn test_rank_alerts() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut out := &FakeOutbox{}
	puuid := 'fake-puuid-002-${'x'.repeat(60)}'
	mut t := s.app.tracking
	t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: puuid, created_by: 1 },
		store.TrackedAccount{
			puuid:     puuid
			platform:  'kr'
			game_name: 'Sombra'
			tag_line:  'KR1'
		})!
	mut snaps := s.app.snapshots
	now := time.now()
	for i, st in [['EMERALD', 'II', '40', '10', '8'], ['EMERALD', 'I', '20', '13', '9'],
		['EMERALD', 'I', '100', '16', '9'], ['DIAMOND', 'IV', '0', '17', '9']] {
		snaps.record(store.LpSnapshot{
			puuid:    puuid
			queue:    'RANKED_SOLO_5x5'
			taken_at: now.add(-(9 - i * 3) * 24 * time.hour)
			tier:     st[0]
			division: st[1]
			lp:       st[2].int()
			wins:     st[3].int()
			losses:   st[4].int()
		})!
	}
	n := tracking.Notice{
		kind:       'match'
		guild_id:   1
		channel_id: 10
		puuid:      puuid
		platform:   'kr'
		match_id:   'KR_1000000001'
		queue:      'RANKED_SOLO_5x5'
		before:     tracking.Standing{'EMERALD', 'I', 100, 16, 9}
		after:      tracking.Standing{'DIAMOND', 'IV', 0, 17, 9}
	}
	s.app.rank_alert(n, '', mut out)!
	s.app.rank_alert(n, '', mut out)! // the job ran again
	assert out.sent.len == 1
	assert out.sent[0].content == '**Sombra\\#KR1** reached **Diamond IV** in Solo/Duo.', out.sent[0].content
	mut feeds := s.app.feeds
	assert feeds.post_of(1, feed_rank, '${puuid}:RANKED_SOLO_5x5:KR_1000000001')!.message_id == out.sent[0].message
	// The ladder: the last three steps, the oldest dropped.
	ladder := climb(snaps.history(puuid, 'RANKED_SOLO_5x5', now.add(-rank_history))!, n.after,
		now, i18n.new(i18n.english))
	assert ladder.map(it.tier) == ['Emerald II', 'Emerald I', 'Diamond IV'], ladder.str()
	assert ladder.map(it.when) == ['9 days ago', '6 days ago', 'today'], ladder.str()
	// The week counts from the record a week ago: 10W 8L then, 17W 9L now.
	assert s.app.rank_week(n, now, i18n.new(i18n.english)) == '8 games · 7W 1L · 87.5% this week'
	// Within a division, or a series in progress: nothing.
	s.app.rank_alert(tracking.Notice{
		...n
		match_id: 'KR_2'
		before:   tracking.Standing{'DIAMOND', 'IV', 0, 17, 9}
		after:    tracking.Standing{'DIAMOND', 'IV', 21, 18, 9}
	}, '', mut out)!
	assert out.sent.len == 1
	// Placed after placements, and dropped back.
	s.app.rank_alert(tracking.Notice{
		...n
		match_id: 'KR_3'
		queue:    'RANKED_FLEX_SR'
		before:   tracking.Standing{}
		after:    tracking.Standing{'GOLD', 'II', 0, 6, 4}
	}, '', mut out)!
	assert out.sent[1].content.contains('placed in **Gold II** in Flex'), out.sent[1].content
	s.app.rank_alert(tracking.Notice{
		...n
		match_id: 'KR_4'
		before:   tracking.Standing{'DIAMOND', 'IV', 0, 17, 9}
		after:    tracking.Standing{'EMERALD', 'I', 75, 17, 10}
	}, '', mut out)!
	assert out.sent[2].content.contains('dropped to **Emerald I**'), out.sent[2].content
	// Unranked games announce nothing.
	s.app.rank_alert(tracking.Notice{ ...n, match_id: 'KR_5', queue: '' }, '', mut out)!
	assert out.sent.len == 3
}

// The leaderboard (#45): tracked players ranked from their snapshots, ties sharing a place and
// unranked players counted apart; the weekly post edits one message.
fn test_leaderboard() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut t := s.app.tracking
	mut snaps := s.app.snapshots
	now := time.now()
	for i, p in [['ana', 'Ana', 'EMERALD', 'II', '40'], ['beto', 'Beto', 'DIAMOND', 'IV', '0'],
		['caro', 'Caro', 'EMERALD', 'II', '40'], ['dani', 'Dani', '', '', '0']] {
		t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: p[0], created_by: 1 },
			store.TrackedAccount{ puuid: p[0], platform: 'kr', game_name: p[1], tag_line: 'KR1' })!
		if p[2] == '' {
			continue
		}
		snaps.record(store.LpSnapshot{
			puuid:    p[0]
			queue:    riot.queue_solo
			taken_at: now.add(-8 * 24 * time.hour)
			tier:     'EMERALD'
			division: 'III'
			lp:       10 * i
			wins:     20
			losses:   20
		})!
		snaps.record(store.LpSnapshot{
			puuid:    p[0]
			queue:    riot.queue_solo
			taken_at: now.add(-time.hour)
			tier:     p[2]
			division: p[3]
			lp:       p[4].int()
			wins:     25 + i
			losses:   21
		})!
	}
	// A second channel following Ana counts her once.
	t.track(store.Subscription{ guild_id: 1, channel_id: 11, puuid: 'ana', created_by: 1 },
		store.TrackedAccount{ puuid: 'ana', platform: 'kr', game_name: 'Ana', tag_line: 'KR1' })!
	en := i18n.new(i18n.english)
	args := json2.encode(BoardArgs{
		guild_id: 1
		queue:    riot.queue_solo
		board:    'rank'
	})
	page := s.app.leaderboard_page(args, 0, false, en)!
	assert page.summary == '**Server leaderboard** · Solo/Duo · 1. Beto (0 LP) · 2. Ana (40 LP) · 2. Caro (40 LP)', page.summary
	assert page.labels.len == 1
	players, _ := s.app.board_players(1, riot.queue_solo, now)!
	assert players.len == 4
	// The server name comes from Discord when it can.
	s.app.guild_name = fn (id u64) string {
		return 'La Grieta'
	}
	assert s.app.leaderboard_page(args, 0, false, en)!.summary.starts_with('**La Grieta**')
	games := s.app.leaderboard_page(json2.encode(BoardArgs{ ...json2.decode[BoardArgs](args)!, board: 'games' }),
		0, false, en)!
	assert games.summary.ends_with('1. Caro (8 games) · 2. Beto (7 games) · 3. Ana (6 games)'), games.summary

	// The weekly post: once, then the same message edited the next Monday.
	mut feeds := s.app.feeds
	feeds.set_feed(store.ChannelFeed{
		guild_id:   1
		kind:       store.feed_leaderboard
		channel_id: 10
		platform:   'kr'
		locale:     'en-US'
	})!
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	monday := time.parse('2026-12-07 10:00:00')!
	assert p.round(monday).posted == 1
	assert p.round(monday.add(2 * 24 * time.hour)) == FeedReport{}, 'the same week'
	r := p.round(monday.add(7 * 24 * time.hour))
	assert r.edited == 1 && r.posted == 0, '${r}'
	assert out.sent.len == 2 && out.sent[1].edit && out.sent[1].message == out.sent[0].message
	// Before 09:00 on Monday it is still last week.
	assert p.round(monday.add(14 * 24 * time.hour - 2 * time.hour)) == FeedReport{}
	// A deleted message is posted again the next week.
	out.gone = true
	assert p.round(monday.add(14 * 24 * time.hour)).failed == 1
	out.gone = false
	assert p.round(monday.add(21 * 24 * time.hour)).posted == 1
}

fn test_iso_weeks() {
	for date, want in {
		'2026-12-07 10:00:00': [2026, 50]
		'2026-01-01 00:00:00': [2026, 1]
		'2027-01-01 00:00:00': [2026, 53]
		'2024-12-30 12:00:00': [2025, 1]
	} {
		y, w := iso_week(time.parse(date) or { panic(err) })
		assert [y, w] == want, date
	}
	assert board_pages(0) == 1 && board_pages(8) == 1 && board_pages(9) == 2 && board_pages(19) == 2
		&& board_pages(20) == 3
}

// FakeRoles is a server's roles and members' roles; `left` members are gone from the server.
@[heap]
struct FakeRoles {
mut:
	next    u64 = 500
	roles   []u64
	names   map[u64]string
	members map[u64][]u64
	left    []u64
	calls   int
}

fn (mut f FakeRoles) role_ids(guild u64) ![]u64 {
	return f.roles.clone()
}

fn (mut f FakeRoles) create_role(guild u64, name string, color int) !u64 {
	f.next++
	f.roles << f.next
	f.names[f.next] = name
	return f.next
}

fn (mut f FakeRoles) delete_role(guild u64, role u64) ! {
	f.roles = f.roles.filter(it != role)
}

fn (mut f FakeRoles) member_roles(guild u64, user u64) ![]u64 {
	if user in f.left {
		return Unreachable{
			reason: 'Unknown Member'
		}
	}
	return f.members[user] or { []u64{} }
}

fn (mut f FakeRoles) add_member_role(guild u64, user u64, role u64) ! {
	f.calls++
	mut has := f.members[user] or { []u64{} }
	has << role
	f.members[user] = has
}

fn (mut f FakeRoles) remove_member_role(guild u64, user u64, role u64) ! {
	f.calls++
	f.members[user] = (f.members[user] or { []u64{} }).filter(it != role)
}

fn (f &FakeRoles) role_names(user u64) []string {
	return (f.members[user] or { []u64{} }).map(f.names[it] or { '?' })
}

// Rank roles (#46): set up from a tier, given to tracked and linked members, moved after a rank
// change, kept within Discord's role limit, and deleted when turned off.
fn test_rank_roles() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut api := &FakeRoles{}
	s.app.role_api = api
	en := i18n.new(i18n.english)
	mut t := s.app.tracking
	mut snaps := s.app.snapshots
	mut accounts := s.app.accounts
	for i, p in [['ana', 'GOLD'], ['beto', 'SILVER'], ['caro', 'DIAMOND']] {
		t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: p[0], created_by: 1 },
			store.TrackedAccount{ puuid: p[0], platform: 'kr', game_name: p[0], tag_line: 'KR1' })!
		snaps.record(store.LpSnapshot{
			puuid:    p[0]
			queue:    riot.queue_solo
			taken_at: time.now().add(-time.hour)
			tier:     p[1]
			division: 'II'
			lp:       10
			wins:     10
			losses:   10
		})!
		accounts.link(store.LinkedAccount{
			discord_id: u64(100 + i)
			puuid:      p[0]
			platform:   'kr'
			game_name:  p[0]
			tag_line:   'KR1'
		})!
	}
	// Caro's tracked account is not her primary one: it gives no role.
	accounts.link(store.LinkedAccount{
		discord_id: 102
		puuid:      'caro-main'
		platform:   'kr'
		game_name:  'caro2'
		tag_line:   'KR1'
	})!
	_ := accounts.set_primary(102, 'caro-main')!

	text := s.app.rank_roles_setup(1, 7, BoardQueue.solo, RoleTier.gold, en)!
	assert text.contains('Roles created: 7. Members with a role: 1.'), text
	assert api.names.values() == ['Challenger', 'Grandmaster', 'Master', 'Diamond', 'Emerald',
		'Platinum', 'Gold'], 'highest first, so Iron… Gold end lowest'
	assert api.role_names(100) == ['Gold'], 'Ana: Gold'
	assert api.role_names(101) == [], 'Beto: Silver is below Gold'
	assert api.role_names(102) == [], 'Caro: not her primary account'

	// Eva was followed a moment ago, so nothing is recorded yet: Riot says her rank.
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/league/v4/entries/by-puuid/eva'
		status: 200
		times:  -1
		body:   '[{"queueType":"RANKED_SOLO_5x5","tier":"EMERALD","rank":"I","leaguePoints":1,"wins":9,"losses":8}]'
	})
	t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: 'eva', created_by: 1 }, store.TrackedAccount{
		puuid:     'eva'
		platform:  'kr'
		game_name: 'eva'
		tag_line:  'KR1'
	})!
	accounts.link(store.LinkedAccount{ discord_id: 103, puuid: 'eva', platform: 'kr', game_name: 'eva', tag_line: 'KR1' })!
	with_eva := s.app.rank_roles_setup(1, 7, none, none, en)!
	assert with_eva.contains('Members with a role: 2.'), with_eva
	assert api.role_names(103) == ['Emerald']

	// A game moves Ana to Platinum: the Gold role goes, the Platinum one comes.
	n := tracking.Notice{
		kind:       'match'
		guild_id:   1
		channel_id: 10
		puuid:      'ana'
		platform:   'kr'
		match_id:   'KR_9'
		queue:      riot.queue_solo
		before:     tracking.Standing{'GOLD', 'I', 90, 10, 10}
		after:      tracking.Standing{'PLATINUM', 'IV', 5, 11, 10}
	}
	assert s.app.sync_rank_role(n)! == 'Platinum'
	assert api.role_names(100) == ['Platinum']
	before := api.calls
	assert s.app.sync_rank_role(n)! == 'Platinum'
	assert api.calls == before, 'nothing to change, nothing sent'
	// Flex games and members who left change nothing.
	assert s.app.sync_rank_role(tracking.Notice{ ...n, queue: riot.queue_flex })! == ''
	api.left << 100
	assert s.app.sync_rank_role(n)! == ''

	// Running it again keeps the roles; a higher lowest tier deletes the ones below.
	again := s.app.rank_roles_setup(1, 7, none, RoleTier.emerald, en)!
	assert again.contains('Roles created: 0.'), again
	assert api.roles.len == 5

	// Discord's limit: 248 roles leave room for 2, and Iron and up needs 5 more.
	for _ in 0 .. 243 {
		api.roles << 1
	}
	if _ := s.app.rank_roles_setup(1, 7, none, RoleTier.iron, en) {
		assert false, 'over the limit'
	} else {
		assert err is UserError && (err as UserError).key == 'rankroles.limit'
	}
	api.roles = api.roles.filter(it != 1)

	// Off deletes them.
	assert s.app.rank_roles_off(1, en)!.contains('deleted')
	assert api.roles.len == 0
	assert s.app.sync_rank_role(tracking.Notice{ ...n, puuid: 'caro' })! == ''
}

fn test_live_panel() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut t := s.app.tracking
	mut acc := s.app.accounts
	mut snaps := s.app.snapshots
	mut ms := s.app.matches
	now := time.parse('2026-12-09 21:42:10')!
	for p in [['ana', 'Ana'], ['smurf', 'Smurf'], ['beto', 'Beto'], ['caro', 'Caro'], ['dani',
		'Dani']] {
		t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: p[0], created_by: 1 },
			store.TrackedAccount{ puuid: p[0], platform: 'kr', game_name: p[1], tag_line: 'KR1' })!
	}
	// Ana linked both accounts: her smurf goes by her primary account's name.
	acc.link(store.LinkedAccount{ discord_id: 5, puuid: 'ana', platform: 'kr', game_name: 'Ana', tag_line: 'KR1' })!
	acc.link(store.LinkedAccount{ discord_id: 5, puuid: 'smurf', platform: 'kr', game_name: 'Smurf', tag_line: 'KR1' })!
	play := fn [mut t] (puuid string, game i64, queue int, champion int, start time.Time) ! {
		a, _ := t.account(puuid)!
		t.save(store.TrackedAccount{
			...a
			tier:          store.tier_in_game
			game_id:       game
			game_queue:    queue
			game_champion: champion
			game_start:    start
		})!
	}
	play('smurf', 77, 440, 103, now.add(-(12 * time.minute + 40 * time.second)))!
	play('beto', 77, 440, 64, now.add(-(12 * time.minute + 40 * time.second)))!
	play('caro', 78, 420, 222, now.add(-27 * time.minute))!
	play('dani', 79, 420, 1, time.Time{})! // still loading
	// Ana won a ranked game an hour ago; Beto lost an ARAM.
	end := now.add(-time.hour)
	ms.save(store.StoredMatch{
		match_id:   'KR_1'
		platform:   'kr'
		queue_id:   420
		game_start: end.add(-30 * time.minute)
		duration_s: 1800
	}, [store.PlayerGame{ match_id: 'KR_1', puuid: 'ana', champion_id: 103, win: true }])!
	ms.save(store.StoredMatch{
		match_id:   'KR_2'
		platform:   'kr'
		queue_id:   450
		game_start: end.add(-50 * time.minute)
		duration_s: 1200
	}, [store.PlayerGame{ match_id: 'KR_2', puuid: 'beto', champion_id: 64 }])!
	// An old game is left out.
	ms.save(store.StoredMatch{
		match_id:   'KR_0'
		platform:   'kr'
		queue_id:   420
		game_start: now.add(-30 * time.hour)
		duration_s: 1800
	}, [store.PlayerGame{ match_id: 'KR_0', puuid: 'caro', champion_id: 1 }])!
	for at, lp in {
		'-2h': 47
		'+1m': 67
	} {
		snaps.record(store.LpSnapshot{
			puuid:    'ana'
			queue:    riot.queue_solo
			taken_at: if at == '-2h' { end.add(-time.hour) } else { end.add(time.minute) }
			tier:     'EMERALD'
			division: 'II'
			lp:       lp
			wins:     if at == '-2h' { 10 } else { 11 }
			losses:   9
		})!
	}
	en := i18n.new(i18n.english)
	panel := s.app.live_panel(1, now, en)!
	c := panel.card
	assert c.title == '4 playing now', 'people, not games: the smurf and Beto play together'
	assert c.updated == 'Updated 21:42 UTC'
	assert c.playing.map(it.names) == ['Caro', 'Ana · Beto', 'Dani'], 'longest running first'
	assert c.playing[0].elapsed == '27:00' && c.playing[0].queue == 'Solo/Duo'
	assert c.playing[1].elapsed == '12:40' && c.playing[1].queue == 'Flex · duo'
	assert c.playing[1].member && !c.playing[0].member, 'a linked member is outlined'
	assert c.playing[2].elapsed == '', 'a game still loading has no time'
	assert c.more == ''
	assert c.recent.len == 2
	assert c.recent[0].name == 'Ana' && c.recent[0].detail == 'Victory · Emerald II 67 LP'
	assert c.recent[0].change == '+20' && c.recent[0].up
	assert c.recent[1].name == 'Beto' && c.recent[1].detail == 'Defeat · ARAM'
	assert c.recent[1].change == ''
	assert c.trace == 'Updates by itself · 5 accounts followed'
	assert panel.summary == '**4** playing now · updated <t:${now.unix()}:R>'
	assert s.app.live_panel(1, now.add(5 * time.second), en)!.version == panel.version, 'the same minute'

	// The feed: posted once, edited while the game times move, left alone when nothing changes.
	mut feeds := s.app.feeds
	feeds.set_feed(store.ChannelFeed{
		guild_id:   1
		kind:       store.feed_live
		channel_id: 10
		platform:   'kr'
		locale:     'en-US'
	})!
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	assert p.round(now).posted == 1
	assert p.round(now.add(5 * time.second)) == FeedReport{}, 'nothing changed'
	assert p.round(now.add(2 * time.minute)).edited == 1, 'the game times moved'
	for puuid in ['smurf', 'beto', 'caro', 'dani'] {
		a, _ := t.account(puuid)!
		t.save(store.TrackedAccount{ ...a, tier: store.tier_active, game_id: 0 })!
	}
	assert p.round(now.add(4 * time.minute)).edited == 1, 'the games ended'
	quiet := s.app.live_panel(1, now.add(4 * time.minute), en)!
	assert quiet.card.title == 'Nobody is playing now' && quiet.card.recent.len == 2
	assert p.round(now.add(10 * time.minute)) == FeedReport{}, 'nothing moves'
	assert p.round(now.add(20 * time.minute)).edited == 1, 'every half hour it shows it is alive'
	assert out.sent.len == 4 && out.sent.all(it.message == out.sent[0].message)
	// A deleted panel is posted again.
	out.gone = true
	assert p.round(now.add(21 * time.minute)).failed == 0, 'unchanged: not even tried'
	assert p.round(now.add(50 * time.minute)).failed == 1
	out.gone = false
	assert p.round(now.add(51 * time.minute)).posted == 1
}

fn test_live_panel_crowd() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut t := s.app.tracking
	now := time.parse('2026-12-09 21:42:10')!
	for i in 0 .. 5 {
		id := 'p${i}'
		t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: id, created_by: 1 },
			store.TrackedAccount{ puuid: id, platform: 'kr', game_name: 'P${i}', tag_line: 'KR1' })!
		a, _ := t.account(id)!
		t.save(store.TrackedAccount{
			...a
			tier:       store.tier_in_game
			game_id:    i64(100 + i)
			game_queue: 420
			game_start: now.add(-(i + 1) * time.minute)
		})!
	}
	c := s.app.live_panel(1, now, i18n.new(i18n.english))!.card
	assert c.playing.len == 3 && c.more == '+2 more games'
	assert c.playing.map(it.names) == ['P4', 'P3', 'P2']
	assert c.title == '5 playing now'
}

fn test_recap_windows() ! {
	due := fn (at string) []string {
		return recaps_due(time.parse(at) or { panic(err) }).map(it.item)
	}
	assert due('2026-12-07 08:59:00') == [], 'Monday before 09:00'
	assert due('2026-12-07 10:00:00') == ['week:2026-W49']
	assert due('2026-12-08 08:00:00') == ['week:2026-W49'], 'all Monday, until Tuesday 09:00'
	assert due('2026-12-08 09:30:00') == []
	assert due('2026-12-09 23:30:00') == ['day:2026-12-09']
	assert due('2026-12-10 00:30:00') == ['day:2026-12-09'], 'two hours to post the day'
	assert due('2026-12-10 01:30:00') == []
	w := recaps_due(time.parse('2026-12-07 10:00:00')!)[0]
	assert w.start == time.parse('2026-11-30 00:00:00')! && w.end == time.parse('2026-12-07 00:00:00')!
}

fn test_recaps() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	s.app.guild_name = fn (id u64) string {
		return 'La Grieta'
	}
	mut t := s.app.tracking
	mut acc := s.app.accounts
	mut snaps := s.app.snapshots
	mut ms := s.app.matches
	for p in [['ana', 'Ana'], ['smurf', 'Smurf'], ['beto', 'Beto'], ['idle', 'Idle']] {
		t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: p[0], created_by: 1 },
			store.TrackedAccount{ puuid: p[0], platform: 'kr', game_name: p[1], tag_line: 'KR1' })!
	}
	acc.link(store.LinkedAccount{ discord_id: 5, puuid: 'ana', platform: 'kr', game_name: 'Ana', tag_line: 'KR1' })!
	acc.link(store.LinkedAccount{ discord_id: 5, puuid: 'smurf', platform: 'kr', game_name: 'Smurf', tag_line: 'KR1' })!
	week := time.parse('2026-11-30 00:00:00')!
	mut n := 0
	game := fn [mut ms, mut n] (puuid string, at time.Time, win bool, k int, d int, champion int) ! {
		n++
		ms.save(store.StoredMatch{
			match_id:   'KR_${n}'
			platform:   'kr'
			queue_id:   420
			game_start: at
			duration_s: 1800
		}, [
			store.PlayerGame{
				match_id:    'KR_${n}'
				puuid:       puuid
				champion_id: champion
				win:         win
				kills:       k
				deaths:      d
			},
		])!
	}
	// Ana plays on both accounts: one person with three games.
	game('ana', week.add(24 * time.hour), true, 10, 2, 103)!
	game('smurf', week.add(48 * time.hour), true, 4, 2, 103)!
	game('ana', week.add(72 * time.hour), false, 6, 2, 1)!
	game('beto', week.add(25 * time.hour), false, 1, 5, 122)!
	game('beto', week.add(26 * time.hour), false, 2, 6, 122)!
	// Outside the week: left out.
	game('beto', week.add(-2 * time.hour), true, 9, 0, 122)!
	game('beto', week.add(7 * 24 * time.hour + time.hour), true, 9, 0, 122)!
	snap := fn [mut snaps] (puuid string, at time.Time, tier string, division string, lp int) ! {
		snaps.record(store.LpSnapshot{
			puuid:    puuid
			queue:    riot.queue_solo
			taken_at: at
			tier:     tier
			division: division
			lp:       lp
			wins:     lp
			losses:   1
		})!
	}
	snap('ana', week.add(-time.hour), 'EMERALD', 'II', 40)!
	snap('ana', week.add(80 * time.hour), 'EMERALD', 'I', 10)! // +70 across a division
	snap('beto', week.add(-time.hour), 'GOLD', 'I', 50)!
	snap('beto', week.add(30 * time.hour), 'GOLD', 'I', 20)!
	snap('beto', week.add(7 * 24 * time.hour + 2 * time.hour), 'GOLD', 'I', 99)! // next week
	en := i18n.new(i18n.english)
	monday := time.parse('2026-12-07 10:00:00')!
	post := s.app.recap_post(1, recaps_due(monday)[0], en)!
	c := post.card
	assert post.games == 5
	assert post.summary == '**La Grieta** played 5 games this week. Biggest climber: **Ana**, +70 LP.'
	assert c.meta == 'Week 49 · 30 Nov – 6 Dec', c.meta
	assert c.title == 'The week on the Rift'
	assert c.tiles.map('${it.label}: ${it.value} ${it.name}') == [
		'Biggest climber: +70 LP Ana',
		'Most games: 3 Ana',
		'Best KDA: 3.3 Ana',
		'Tilt streak: 2 losses in a row Beto',
	]
	assert c.race.map('${it.name}:${it.lp}') == ['Ana:70', 'Beto:-30'], 'Idle has no snapshot'

	// The feed posts the week once.
	mut feeds := s.app.feeds
	feeds.set_feed(store.ChannelFeed{
		guild_id:   1
		kind:       store.feed_recap
		channel_id: 10
		platform:   'kr'
		locale:     'en-US'
	})!
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	assert p.round(monday).posted == 1
	assert p.round(monday.add(2 * time.minute)) == FeedReport{}
	assert out.sent.len == 1 && out.sent[0].content.starts_with('**La Grieta** played 5 games')
	// A day without games posts nothing, and is not looked at again.
	quiet := time.parse('2026-12-09 23:30:00')!
	assert p.round(quiet) == FeedReport{}
	old := feeds.post_of(1, store.feed_recap, 'day:2026-12-09')!
	assert old.version == recap_nothing
	assert out.sent.len == 1
}

fn test_graph_lp() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	mut t := s.app.tracking
	mut snaps := s.app.snapshots
	t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: 'ana', created_by: 1 },
		store.TrackedAccount{ puuid: 'ana', platform: 'kr', game_name: 'Ana', tag_line: 'KR1' })!
	now := time.now()
	for i, st in [['PLATINUM', 'I', '80'], ['EMERALD', 'IV', '10'], ['EMERALD', 'III', '40'],
		['EMERALD', 'IV', '70']] {
		snaps.record(store.LpSnapshot{
			puuid:    'ana'
			queue:    riot.queue_solo
			taken_at: now.add_days(-40 + i * 10)
			tier:     st[0]
			division: st[1]
			lp:       st[2].int()
			wins:     20 + i * 3
			losses:   10
		})!
	}
	en := i18n.new(i18n.english)
	args := json2.encode(GraphArgs{
		platform:  'kr'
		game_name: 'Ana'
		tag_line:  'KR1'
		puuid:     'ana'
		queue:     riot.queue_solo
	})
	page := s.app.graph_page(args, 1, false, en)!
	assert page.labels == ['30 days', '90 days', 'Season']
	assert page.summary == '**Ana#KR1** · +90 LP net in 90 days · peak Emerald III', page.summary
	// 30 days back sees the last two snapshots: down 70.
	month := s.app.graph_page(args, 0, false, en)!
	assert month.summary == '**Ana#KR1** · -70 LP net in 30 days · peak Emerald III', month.summary
	// Nobody follows Bo: Atreus has no history and says why.
	bo := s.app.graph_page(json2.encode(GraphArgs{ ...json2.decode[GraphArgs](args)!, puuid: 'bo', game_name: 'Bo' }),
		1, false, en)!
	assert bo.summary == '**Bo#KR1** · No LP history: Atreus records it for players a server follows with /track.'
	// Ticks: four dates for 30 days, month starts for longer.
	to := time.parse('2026-12-09 12:00:00')!
	assert graph_ticks(to.add_days(-30), to, en).map(it.label) == ['9 Nov', '19 Nov', '29 Nov',
		'9 Dec']
	assert graph_ticks(to.add_days(-90), to, en).map(it.label) == ['Oct', 'Nov', 'Dec']
	assert period_start(.season, to) == time.parse('2026-01-01 00:00:00')!
}

fn test_scout() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	args := json2.encode(ScoutArgs{
		platform: 'kr'
		players:  ['Player 1#FAKE', 'Nobody#NONE']
		team:     'Los Cuervos'
	})
	page := s.app.scout_page(args, 0, false, en)!
	assert page.labels == ['Los Cuervos']
	assert page.summary.starts_with('**Los Cuervos** · Average '), page.summary
	// The unknown Riot ID has no data; the fixtures list matches that were never recorded, so
	// Player 1 is incomplete too.
	assert page.summary.ends_with(' · 2 incomplete'), page.summary
	assert page.summary.contains('Average Diamond I · 50% WR'), 'Player 1 is still read'
	assert page.image.width == 1200 && page.image.height == render.height_scout
	// Bounded: per player an account, a league, at most two match lists and the matches.
	assert s.server.calls('/') <= 2 * (4 + scout_games), '${s.server.calls('/')} calls'
}

fn test_team_entry_parsing() ! {
	m := parse_team_entry('<@123> adc')!
	assert m.member == 123 && m.prefs == ['BOTTOM']
	assert parse_team_entry('<@!123>')!.member == 123
	r := parse_team_entry('  Sombra Arcana#LAN mid/top ')!
	assert r.member == 0 && r.id.game_name == 'Sombra Arcana' && r.id.tag_line == 'LAN'
	assert r.prefs == ['MIDDLE', 'TOP']
	assert parse_team_entry('Ana#LAN jungla, sup jg')!.prefs == ['JUNGLE', 'UTILITY']
	assert parse_team_entry('Ana#LAN mid fill')!.prefs == [], 'fill takes any role'
	assert parse_team_entry('Ana#LAN')!.prefs == []
	for bad in ['Ana#LAN feeder', '<@&55> top'] {
		parse_team_entry(bad) or {
			assert err is UserError
			key := (err as UserError).key
			assert key == if bad.starts_with('<') { 'teams.bad_player' } else { 'teams.bad_role' }
			continue
		}
		assert false, '${bad} is an error'
	}
}

fn test_team_entries() ! {
	mut s := fd_setup()
	defer { s.close() }
	mut accounts := s.app.accounts
	accounts.link(store.LinkedAccount{
		discord_id: 7
		puuid:      'p7'
		platform:   'kr'
		game_name:  'Ana'
		tag_line:   'KR1'
	})!
	en := i18n.new(i18n.english)
	info := InteractionInfo{
		user_id: '7'
	}
	mut raws := ['<@7> mid', 'Beto#KR1 adc/sup']
	for i in 3 .. 11 {
		raws << 'Player${i}#KR1'
	}
	entries := s.app.team_entries(raws, Region.kr, info)!
	assert entries.len == 10
	assert entries[0].riot_id == 'Ana#KR1' && entries[0].you && entries[0].prefs == ['MIDDLE']
	assert entries[1].riot_id == 'Beto#KR1' && !entries[1].you && entries[1].platform == 'kr'
	assert entries[1].prefs == ['BOTTOM', 'UTILITY']
	// Ana typed by her Riot ID is still the caller, and still only once.
	mut twice := raws.clone()
	twice[2] = 'ana#kr1'
	if _ := s.app.team_entries(twice, Region.kr, info) {
		assert false, 'a player twice is an error'
	} else {
		assert s.app.error_text(en, err, '') == 'ana is in the list twice.'
	}
	mut unlinked := raws.clone()
	unlinked[4] = '<@99>'
	s.app.team_entries(unlinked, Region.kr, info) or {
		assert s.app.error_text(en, err, '').starts_with('Player 5 has no linked Riot account')
		return
	}
	assert false, 'a member without an account is an error'
}

fn test_teams() ! {
	mut s := fd_setup()
	defer { s.close() }
	en := i18n.new(i18n.english)
	mut players := [TeamsEntry{'kr', 'Player 1#FAKE', ['TOP'], true}]
	for i in 2 .. 11 {
		players << TeamsEntry{'kr', 'Nobody${i}#NONE', if i == 2 { ['TOP'] } else { []string{} }, false}
	}
	args := json2.encode(TeamsArgs{ players: players })
	page := s.app.teams_page(args, 0, false, en)!
	assert page.labels == ['Best split', 'Split 2', 'Split 3', 'Split 4', 'Split 5']
	// Nine players without a rank share Player 1's score: the teams are even, and both who
	// asked for top get it, on opposite teams.
	assert page.summary.starts_with('**Balanced teams** · Difference '), page.summary
	assert page.summary.ends_with(' · 10 of 10 in their preferred role'), page.summary
	assert page.alt.contains('Top Player 1') && page.alt.contains('Top Nobody2')
	assert page.image.width == 1200 && page.image.height == render.height_default
	again := s.app.teams_page(args, 0, false, en)!
	assert again.alt == page.alt, 'the same input gives the same teams'
	other := s.app.teams_page(args, 1, false, en)!
	assert other.alt != page.alt, 'the menu shows another split'
	assert s.server.calls('/') <= 2 * 10 * (4 + teams_games), '${s.server.calls('/')} calls'
}

// moment_server tracks four accounts in guild 1: Ana (two accounts), Beto and Caro agree to
// head-to-head, Dani is linked but did not, and Eva is not linked.
fn moment_server(mut s FeedSetup) ! {
	mut t := s.app.tracking
	mut acc := s.app.accounts
	s.app.guild_name = fn (id u64) string {
		return 'La Grieta'
	}
	for p in ['ana', 'smurf', 'beto', 'caro', 'dani', 'eva'] {
		t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: p, created_by: 1 },
			store.TrackedAccount{ puuid: p, platform: 'kr', game_name: p.capitalize(), tag_line: 'KR1' })!
	}
	for puuid, user in {
		'ana':   u64(5)
		'smurf': 5
		'beto':  6
		'caro':  7
		'dani':  8
	} {
		acc.link(store.LinkedAccount{ discord_id: user, puuid: puuid, platform: 'kr', game_name: puuid.capitalize(), tag_line: 'KR1' })!
	}
	for user in [u64(5), 6, 7] {
		acc.set_head_to_head(user, true)!
	}
}

// played stores a Solo/Duo game: each player is 'name side position', the blue side wins.
fn played(mut ms store.Matches, id string, at time.Time, blue_wins bool, players ...string) ! {
	mut rows := []store.PlayerGame{}
	for i, p in players {
		f := p.split(' ')
		blue := f[1] == 'blue'
		rows << store.PlayerGame{
			match_id:    id
			puuid:       f[0]
			team_id:     if blue { 100 } else { 200 }
			position:    f[2]
			champion_id: 103 + i
			win:         blue == blue_wins
			kills:       5
			deaths:      4
			assists:     6
			damage:      20000 - i * 100
		}
	}
	ms.save(store.StoredMatch{
		match_id:   id
		platform:   'kr'
		queue_id:   420
		game_start: at
		duration_s: 1930
	}, rows)!
}

fn test_moment_texts() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	moment_server(mut s)!
	mut ms := s.app.matches
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.latam_spanish)
	monday := time.parse('2026-12-07 00:00:00')!
	summary := fn [s] (id string, tr i18n.Translator) !string {
		p, ok := s.app.moment_post(1, id, tr)!
		return if ok { p.summary } else { '' }
	}
	// Last week does not count for "this week", but it does for the record.
	played(mut ms, 'M0', monday.add(-5 * time.hour), true, 'ana blue MIDDLE', 'beto red MIDDLE')!
	played(mut ms, 'M1', monday.add(5 * time.hour), true, 'ana blue MIDDLE', 'beto red MIDDLE')!
	assert summary('M1', en)! == '**Ana** beat **Beto** in mid. Head to head: 2 – 0'
	// Ana's second account is Ana.
	played(mut ms, 'M2', monday.add(8 * time.hour), false, 'beto blue TOP', 'smurf red MIDDLE')!
	assert summary('M2', en)! == '**Ana** beat **Beto** for the 2nd time this week. Head to head: 3 – 0'
	assert summary('M2', es)! == '**Ana** venció a **Beto** por 2.ª vez esta semana. Cara a cara: 3 – 0'
	// A job that runs late counts what had happened by then.
	assert summary('M1', en)! == '**Ana** beat **Beto** in mid. Head to head: 2 – 0'
	p, _ := s.app.moment_post(1, 'M1', es)!
	assert p.card.label == 'Duelo en mid' && p.card.score == '2 – 0' && p.card.note == ''
	assert p.card.meta == 'Solo/Dúo · 32:10', p.card.meta
	assert p.card.left.rows[0].detail == '5/4/6 · #103' && p.card.right.result == 'Derrota'
	// Together, with a streak from the third.
	for i in 0 .. 3 {
		played(mut ms, 'T${i}', monday.add((10 + i) * time.hour), true, 'beto blue BOTTOM',
			'caro blue UTILITY')!
	}
	assert summary('T1', en)! == '**Beto** and **Caro** won together. As a team: 2W · 0L'
	assert summary('T2', en)! == '**Beto** and **Caro** won together. As a team: 3W · 0L, 3 wins in a row'
	// Three members: the record is the one of the pair it is about.
	played(mut ms, 'G1', monday.add(20 * time.hour), true, 'ana blue TOP', 'beto blue JUNGLE',
		'caro red JUNGLE')!
	assert summary('G1', es)! == '**Beto** y **Ana** vencieron a **Caro**. Cara a cara entre **Beto** y **Caro**: 1 – 0'
	// Dani did not agree and Eva is not linked: nobody else met, so there is no moment, and
	// their names never show next to others.
	played(mut ms, 'D1', monday.add(22 * time.hour), true, 'ana blue TOP', 'dani red TOP',
		'eva red MIDDLE')!
	assert summary('D1', en)! == ''
	played(mut ms, 'D2', monday.add(23 * time.hour), true, 'ana blue TOP', 'dani red TOP',
		'beto red MIDDLE')!
	d := summary('D2', en)!
	assert d.contains('**Ana** beat **Beto**') && !d.contains('Dani'), d
	// A game that was not stored (a remake) has none.
	assert summary('X', en)! == ''
	// Turning it off takes the person out at once.
	mut acc := s.app.accounts
	acc.set_head_to_head(6, false)!
	assert summary('M1', en)! == ''
}

fn test_moments_post_once_per_guild() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	moment_server(mut s)!
	mut ms := s.app.matches
	at := time.parse('2026-12-08 10:00:00')!
	played(mut ms, 'M1', at, true, 'ana blue MIDDLE', 'beto red MIDDLE')!
	mut out := &FakeOutbox{}
	mut p := new_feed_poster(s.app, out)
	n := tracking.MomentNotice{
		guild_id: 1
		match_id: 'M1'
	}
	p.moment(n)!
	assert out.sent.len == 0, 'off until the server picks a channel'
	mut feeds := s.app.feeds
	feeds.set_feed(store.ChannelFeed{
		guild_id:   1
		kind:       store.feed_moment
		channel_id: 77
		platform:   'kr'
		locale:     'es-419'
	})!
	// A failed post fails the job, and the retry posts it; running it again posts nothing.
	out.fail = 1
	if _ := p.moment(n) {
		assert false, 'the send failed'
	}
	p.handle_moment(store.Job{ payload: '{"guild_id":1,"match_id":"M1"}' })!
	p.moment(n)!
	assert out.sent.len == 1 && out.sent[0].channel == 77
	assert out.sent[0].content == '**Ana** venció a **Beto** en mid. Cara a cara: 1 – 0', out.sent[0].content
	// A channel that is gone skips the moment instead of retrying for ever.
	played(mut ms, 'M2', at.add(time.hour), true, 'ana blue MIDDLE', 'beto red MIDDLE')!
	out.gone = true
	p.moment(tracking.MomentNotice{ ...n, match_id: 'M2' })!
	p.moment(tracking.MomentNotice{ ...n, match_id: 'M2' })!
	assert out.sent.len == 1
}

fn test_recap_pair_of_the_week() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	moment_server(mut s)!
	mut ms := s.app.matches
	week := time.parse('2026-11-30 00:00:00')!
	period := recaps_due(time.parse('2026-12-07 10:00:00')!)[0]
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.latam_spanish)
	for i in 0 .. 3 {
		played(mut ms, 'T${i}', week.add((10 + i) * time.hour), i > 0, 'beto blue BOTTOM',
			'caro blue UTILITY')!
	}
	// Dani meets Ana every day, but did not agree.
	for i in 0 .. 5 {
		played(mut ms, 'D${i}', week.add((30 + i) * time.hour), true, 'ana blue TOP', 'dani red TOP')!
	}
	duo := s.app.recap_post(1, period, en)!
	pair := duo.card.pair?
	assert pair.label == 'Duo of the week' && pair.score == '2W · 1L', pair.str()
	assert duo.summary.ends_with('Duo of the week: **Beto** and **Caro**, 2W · 1L.'), duo.summary
	assert !duo.summary.contains('Dani')
	// Two games against each other make a rivalry; the winner goes first. Next week's is out.
	played(mut ms, 'R1', week.add(50 * time.hour), true, 'ana blue TOP', 'beto red TOP')!
	played(mut ms, 'R2', week.add(51 * time.hour), false, 'ana blue TOP', 'beto red TOP')!
	played(mut ms, 'R3', week.add(52 * time.hour), false, 'smurf blue TOP', 'beto red TOP')!
	played(mut ms, 'R4', week.add(8 * 24 * time.hour), true, 'ana blue TOP', 'beto red TOP')!
	r := s.app.recap_post(1, period, es)!
	assert r.summary.ends_with('Rivalidad de la semana: **Beto** 2 – 1 **Ana**.'), r.summary
	// A day has no pair.
	day := recaps_due(time.parse('2026-12-02 23:30:00')!)[0]
	assert s.app.recap_post(1, day, en)!.card.pair == none
}

fn duo_args(user u64, queue string) string {
	return json2.encode(DuoArgs{
		guild_id: 1
		user_id:  user
		queue:    queue
	})
}

// /duo (#78): only members who agreed, whose rank can queue with the caller's, from stored data.
fn test_duo() ! {
	mut s := fd_setup()
	defer {
		s.close()
	}
	moment_server(mut s)!
	mut acc := s.app.accounts
	mut snaps := s.app.snapshots
	mut ms := s.app.matches
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.latam_spanish)
	now := time.now()
	ask := fn [s, en] (user u64, queue string) !string {
		return s.app.duo_page(duo_args(user, queue), 0, false, en)!.summary
	}
	// What Riot says of the accounts tracking does not know: an unranked one answers no entries.
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/league/v4/entries/by-puuid/solo'
		status: 200
		times:  -1
		body:   '[{"queueType":"RANKED_SOLO_5x5","tier":"GOLD","rank":"III","leaguePoints":40,"wins":9,"losses":8}]'
	})
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/league'
		status: 200
		times:  -1
		body:   '[]'
	})
	// Without an account, and without a rank in Solo/Duo.
	for user, key in {
		u64(99): 'duo.no_account'
		5:       'duo.no_rank'
	} {
		if _ := ask(user, riot.queue_solo) {
			assert false, key
		} else {
			assert err.msg() == key
		}
	}
	// Linked, but no server follows the account: Riot says the rank, once. The one recorded when
	// a server followed it, long ago, does not count.
	acc.link(store.LinkedAccount{ discord_id: 10, puuid: 'solo', platform: 'kr', game_name: 'Solo', tag_line: 'KR1' })!
	snaps.record(store.LpSnapshot{
		puuid:    'solo'
		queue:    riot.queue_solo
		taken_at: now.add(-200 * 24 * time.hour)
		tier:     'DIAMOND'
		division: 'I'
	})!
	solo := s.app.duo_find(DuoArgs{ guild_id: 1, user_id: 10, queue: riot.queue_solo }, now)!
	assert solo.rank == stats.DuoRank{'GOLD', 'III', 40}, solo.rank.str()
	ask(10, riot.queue_solo)!
	assert s.server.calls('/kr/lol/league/v4/entries/by-puuid/solo') == 1
	for r in ['ana GOLD II', 'smurf IRON I', 'beto GOLD IV', 'caro PLATINUM IV', 'dani DIAMOND I'] {
		f := r.split(' ')
		snaps.record(store.LpSnapshot{
			puuid:    f[0]
			queue:    riot.queue_solo
			taken_at: now.add(-time.hour)
			tier:     f[1]
			division: f[2]
			lp:       20
			wins:     10
			losses:   10
		})!
	}
	for i in 0 .. 4 {
		played(mut ms, 'D${i}', now.add(-(i + 2) * time.hour), i > 0, 'ana blue BOTTOM',
			'caro blue UTILITY', 'beto red BOTTOM', 'dani red UTILITY')!
	}
	// Head-to-head is another consent: nobody agreed to this one yet.
	none_yet := ask(5, riot.queue_solo)!
	assert none_yet.contains('Nobody in this server has agreed') && none_yet.contains('/privacy'), none_yet
	for user in [u64(5), 7, 8] {
		acc.set_duo_visible(user, true)!
	}
	calls := s.server.calls('/kr/lol/league')
	one := ask(5, riot.queue_solo)!
	assert s.server.calls('/kr/lol/league') == calls, 'the recorded rank is enough'
	// Someone no server follows gets suggestions too.
	assert ask(10, riot.queue_solo)!.contains('1. **Ana** (Gold II) · 2. **Caro** (Platinum IV)')
	assert one == '**Duos for Ana** · Solo/Duo · 1. **Caro** (4 games together, 75%, Bot + Support, Platinum IV)', one
	acc.set_duo_visible(6, true)!
	two := s.app.duo_page(duo_args(5, riot.queue_solo), 0, false, es)!
	assert two.summary.contains('ADC + Soporte, Platino IV) · 2. **Beto** (Mismo rol, Oro IV)'), two.summary
	assert !two.summary.contains('Dani'), 'Diamond cannot queue with Gold'
	// In Flex anyone below Master can, also without a rank there.
	flex := ask(5, riot.queue_flex)!
	assert flex.contains('Dani') && flex.contains('Unranked'), flex
	// Dani's only partner would be out of rank.
	dani := ask(8, riot.queue_solo)!
	assert dani.contains('Nobody available can queue with you'), dani
	// An account on another region cannot queue with them.
	mut t := s.app.tracking
	acc.link(store.LinkedAccount{ discord_id: 9, puuid: 'far', platform: 'euw1', game_name: 'Far', tag_line: 'EUW' })!
	acc.set_duo_visible(9, true)!
	t.track(store.Subscription{ guild_id: 1, channel_id: 10, puuid: 'far', created_by: 1 }, store.TrackedAccount{
		puuid:     'far'
		platform:  'euw1'
		game_name: 'Far'
		tag_line:  'EUW'
	})!
	assert !ask(5, riot.queue_flex)!.contains('Far')
	// Another server does not follow them.
	assert s.app.duo_page(json2.encode(DuoArgs{ guild_id: 2, user_id: 5, queue: riot.queue_solo }),
		0, false, en)!.summary.contains('Nobody in this server')
	// Turning it off takes the person out at once.
	acc.set_duo_visible(7, false)!
	assert !ask(5, riot.queue_solo)!.contains('Caro')
}
