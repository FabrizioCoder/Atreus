module staticdata

import json2
import net.http
import obs
import os
import sync
import time

// Fetch downloads a URL. Tests pass a fake CDN.
pub type Fetch = fn (url string) ![]u8

// Prepare turns a downloaded image into the file a card reads: 'splash' resizes splash art,
// 'emblem' crops a rank emblem's transparent padding. The rasterizer lives in render/, a layer
// above, so the worker passes it in. Without it images are stored as downloaded.
pub type Prepare = fn (kind string, data []u8, dst string) !

pub const tiers = ['iron', 'bronze', 'silver', 'gold', 'platinum', 'emerald', 'diamond', 'master',
	'grandmaster', 'challenger']

const stat_mods = ['StatModsAdaptiveForceIcon', 'StatModsAttackSpeedIcon', 'StatModsCDRScalingIcon',
	'StatModsHealthPlusIcon', 'StatModsHealthScalingIcon', 'StatModsMovementSpeedIcon',
	'StatModsTenacityIcon', 'StatModsArmorIcon', 'StatModsMagicResIcon']

@[params]
pub struct SyncOptions {
pub:
	ddragon string = 'https://ddragon.leagueoflegends.com'
	cdragon string = 'https://raw.communitydragon.org/latest'
	workers int    = 8
	prepare ?Prepare
}

@[heap]
pub struct Syncer {
	SyncOptions
pub mut:
	store &Store
	fetch Fetch @[required]
}

pub fn new_syncer(mut store Store, fetch Fetch, o SyncOptions) &Syncer {
	return &Syncer{
		SyncOptions: o
		store:       store
		fetch:       fetch
	}
}

// versions are the patches Data Dragon publishes, newest first.
pub fn (s &Syncer) versions() ![]string {
	versions := json2.decode[[]string]((s.fetch)('${s.ddragon}/api/versions.json')!.bytestr())!
	if versions.len == 0 {
		return error('data dragon lists no versions')
	}
	return versions
}

// latest is the newest patch Data Dragon publishes.
pub fn (s &Syncer) latest() !string {
	return s.versions()![0]
}

// SyncResult says what a sync did.
pub struct SyncResult {
pub:
	patch    string
	ingested bool // a new patch was downloaded
	images   int  // images written
	notes    int  // patch notes computed (#41)
	failed   []string
}

// sync ingests the newest patch when it is not on disk, keeps the previous one, and fills in
// the images that are not versioned (splash art, emblems). Running it again is cheap.
pub fn (mut s Syncer) sync() !SyncResult {
	versions := s.versions()!
	patch := versions[0]
	dir := s.store.dir
	os.mkdir_all(dir)!
	mut failed := []string{}
	mut images := 0
	mut ingested := false
	if s.store.current() or { '' } != patch || !os.is_dir(os.join_path(dir, patch)) {
		images, failed = s.ingest(patch)!
		ingested = true
	}
	n, more := s.unversioned(patch)
	images += n
	failed << more
	dn, dmore := s.champion_details(patch)
	images += dn
	failed << dmore
	an, amore := s.sync_augments()
	images += an
	failed << amore
	notes, nmore := s.patch_notes(versions)
	failed << nmore
	s.prune()
	return SyncResult{
		patch:    patch
		ingested: ingested
		images:   images
		notes:    notes
		failed:   failed
	}
}

fn (mut s Syncer) ingest(patch string) !(int, []string) {
	// The bot and the worker share the directory, and on a fresh volume both ingest at once:
	// each works in its own temporary directory, and a patch already installed is kept.
	tmp := os.join_path(s.store.dir, '${patch}.${obs.random_u64()}.tmp')
	defer {
		os.rmdir_all(tmp) or {}
	}
	for locale in locales {
		os.mkdir_all(os.join_path(tmp, locale))!
		for f in ['champion', 'item', 'runesReforged', 'summoner'] {
			body := (s.fetch)('${s.ddragon}/cdn/${patch}/data/${locale}/${f}.json')!
			os.write_file(os.join_path(tmp, locale, '${f}.json'), body.bytestr())!
		}
	}
	queues := (s.fetch)('https://static.developer.riotgames.com/docs/lol/queues.json') or { '[]'.bytes() }
	os.write_file(os.join_path(tmp, 'queues.json'), queues.bytestr())!
	en := tmp + '/en_US'
	d := parse(patch, 'en_US', os.read_file('${en}/champion.json')!, os.read_file('${en}/item.json')!,
		os.read_file('${en}/runesReforged.json')!, os.read_file('${en}/summoner.json')!, '[]')!
	mut jobs := []Download{}
	for _, c in d.champions {
		jobs << Download{'${s.ddragon}/cdn/${patch}/img/champion/${c.image.full}', '${tmp}/img/champion/${c.image.full}', ''}
	}
	for id, _ in d.items {
		jobs << Download{'${s.ddragon}/cdn/${patch}/img/item/${id}.png', '${tmp}/img/item/${id}.png', ''}
	}
	for _, sp in d.spells {
		jobs << Download{'${s.ddragon}/cdn/${patch}/img/spell/${sp.image.full}', '${tmp}/img/spell/${sp.image.full}', ''}
	}
	for t in d.trees {
		jobs << Download{'${s.ddragon}/cdn/img/${t.icon}', '${tmp}/img/${t.icon}', ''}
		for slot in t.slots {
			for r in slot.runes {
				jobs << Download{'${s.ddragon}/cdn/img/${r.icon}', '${tmp}/img/${r.icon}', ''}
			}
		}
	}
	for m in stat_mods {
		jobs << Download{'${s.ddragon}/cdn/img/perk-images/StatMods/${m}.png', '${tmp}/img/perk-images/StatMods/${m}.png', 'optional'}
	}
	n, failed := s.download_all(jobs)
	// Missing data images break cards; give up on this patch and try again next time.
	if failed.any(!it.contains('StatMods')) {
		return error('static data ${patch}: ${failed.len} images failed, first ${failed[0]}')
	}
	final := os.join_path(s.store.dir, patch)
	if s.store.current() or { '' } == patch && os.is_dir(final) {
		return n, failed
	}
	os.rmdir_all(final) or {}
	os.rename(tmp, final) or {
		// Another process installed it between the two calls.
		if !os.is_dir(final) {
			return err
		}
	}
	cur := os.join_path(s.store.dir, 'current')
	os.write_file(cur + '.tmp', patch)!
	os.rename(cur + '.tmp', cur)!
	return n, failed
}

// unversioned fetches splash art and rank emblems that are not on disk yet.
fn (mut s Syncer) unversioned(patch string) (int, []string) {
	d := s.store.data(patch, 'en_US') or { return 0, ['load ${patch}: ${err}'] }
	mut jobs := []Download{}
	for _, c in d.champions {
		dst := s.store.splash(c, 0)
		if !os.exists(dst) {
			jobs << Download{'${s.ddragon}/cdn/img/champion/splash/${c.id}_0.jpg', dst, 'splash'}
		}
	}
	for tier in tiers {
		dst := s.store.emblem(tier)
		if !os.exists(dst) {
			jobs << Download{'${s.cdragon}/plugins/rcp-fe-lol-static-assets/global/default/images/ranked-emblem/emblem-${tier}.png', dst, 'emblem'}
		}
	}
	return s.download_all(jobs)
}

// champion_details fetches championFull.json per locale and the ability and passive icons when
// they are not on disk. It runs on every sync rather than in ingest, so patches synced before
// the file was needed get it too.
fn (mut s Syncer) champion_details(patch string) (int, []string) {
	mut failed := []string{}
	for locale in locales {
		dst := s.store.details_file(patch, locale)
		if os.exists(dst) {
			continue
		}
		body := (s.fetch)('${s.ddragon}/cdn/${patch}/data/${locale}/championFull.json') or {
			failed << 'championFull ${locale}: ${err.msg()}'
			continue
		}
		tmp := '${dst}.${obs.random_u64()}.tmp'
		os.write_file(tmp, body.bytestr()) or {
			failed << 'championFull ${locale}: ${err.msg()}'
			continue
		}
		os.rename(tmp, dst) or { failed << 'championFull ${locale}: ${err.msg()}' }
	}
	d := s.store.details(patch, 'en_US') or {
		failed << 'details ${patch}: ${err.msg()}'
		return 0, failed
	}
	mut jobs := []Download{}
	for _, c in d.champions {
		for a in c.spells {
			dst := s.store.ability_icon(patch, a)
			if !os.exists(dst) {
				jobs << Download{'${s.ddragon}/cdn/${patch}/img/spell/${a.image.full}', dst, ''}
			}
		}
		dst := s.store.passive_icon(patch, c.passive)
		if c.passive.image.full != '' && !os.exists(dst) {
			jobs << Download{'${s.ddragon}/cdn/${patch}/img/passive/${c.passive.image.full}', dst, ''}
		}
	}
	n, more := s.download_all(jobs)
	failed << more
	return n, failed
}

// skin_splash returns a skin's splash art, downloading it the first time: only the base skins
// are fetched per patch.
pub fn (mut s Syncer) skin_splash(id string, num int) !string {
	dst := s.store.skin_splash(id, num)
	if os.exists(dst) {
		return dst
	}
	os.mkdir_all(os.dir(dst))!
	s.download(Download{'${s.ddragon}/cdn/img/champion/splash/${id}_${num}.jpg', dst, 'splash'})!
	return dst
}

// profile_icon returns the icon's file, downloading it the first time. There are thousands of
// icons and players change them, so they are fetched when a card first needs one rather than
// per patch.
pub fn (mut s Syncer) profile_icon(id int) !string {
	dst := s.store.profile_icon(id)
	if os.exists(dst) {
		return dst
	}
	patch := s.store.current() or { return error('static data: not synced yet') }
	data := (s.fetch)('${s.ddragon}/cdn/${patch}/img/profileicon/${id}.png')!
	os.mkdir_all(os.dir(dst))!
	// Two cards may fetch the same icon at once: each writes its own file, and the rename is
	// atomic.
	tmp := '${dst}.${obs.random_u64()}.tmp'
	os.write_file(tmp, data.bytestr())!
	os.rename(tmp, dst)!
	return dst
}

// prune keeps the current patch and the one before it.
fn (s &Syncer) prune() {
	for i, p in s.store.patches() {
		if i >= 2 {
			os.rmdir_all(os.join_path(s.store.dir, p)) or {}
		}
	}
	// Left by a process that stopped mid-ingest; an ingest in progress is younger.
	stale := time.now().add(-6 * time.hour).unix()
	for f in os.ls(s.store.dir) or { [] } {
		path := os.join_path(s.store.dir, f)
		if f.ends_with('.tmp') && os.is_dir(path) && os.file_last_mod_unix(path) < stale {
			os.rmdir_all(path) or {}
		}
	}
}

struct Download {
	url  string
	dst  string
	kind string // '', 'optional', 'splash', 'emblem'
}

@[heap]
struct Tally {
mut:
	mu     &sync.Mutex = sync.new_mutex()
	done   int
	failed []string
}

// download_all fetches in parallel and returns how many it wrote and what failed.
fn (s &Syncer) download_all(jobs []Download) (int, []string) {
	// Directories first: workers creating the same one at once would fail.
	mut dirs := map[string]bool{}
	for j in jobs {
		dirs[os.dir(j.dst)] = true
	}
	mut tally := &Tally{}
	for d, _ in dirs {
		os.mkdir_all(d) or { tally.failed << 'mkdir ${d}: ${err.msg()}' }
	}
	ch := chan Download{cap: jobs.len}
	for j in jobs {
		ch <- j
	}
	ch.close()
	mut wg := sync.new_waitgroup()
	for _ in 0 .. s.workers {
		wg.add(1)
		spawn fn [s, ch, mut tally, mut wg] () {
			for {
				j := <-ch or { break }
				s.download(j) or {
					tally.mu.lock()
					tally.failed << '${j.url}: ${err.msg()}'
					tally.mu.unlock()
					continue
				}
				tally.mu.lock()
				tally.done++
				tally.mu.unlock()
			}
			wg.done()
		}()
	}
	wg.wait()
	return tally.done, tally.failed
}

fn (s &Syncer) download(j Download) ! {
	data := (s.fetch)(j.url)!
	if j.kind in ['splash', 'emblem'] {
		if prepare := s.prepare {
			prepare(j.kind, data, j.dst)!
			return
		}
	}
	// A card may fetch the same file as a sync: each writes its own temporary file.
	tmp := '${j.dst}.${obs.random_u64()}.tmp'
	os.write_file(tmp, data.bytestr())!
	os.rename(tmp, j.dst)!
}

// http_fetch is the production Fetch.
pub fn http_fetch(url string) ![]u8 {
	resp := http.fetch(url: url, read_timeout: 30 * time.second)!
	if resp.status_code != 200 {
		return error('HTTP ${resp.status_code}')
	}
	return resp.body.bytes()
}

// sync_logged syncs once and reports the outcome in the log and the metrics.
pub fn (mut s Syncer) sync_logged(log &obs.Logger, mut m obs.Metrics) {
	start := time.now()
	res := s.sync() or {
		m.inc('static_sync_total', 'Static data syncs', {
			'result': 'error'
		}, 1)
		log.warn('static data sync failed', obs.err_fields(err))
		return
	}
	m.inc('static_sync_total', 'Static data syncs', {
		'result': if res.ingested { 'ingested' } else { 'current' }
	}, 1)
	if res.ingested || res.images > 0 || res.failed.len > 0 {
		log.info('static data synced', {
			'patch':    json2.Any(res.patch)
			'ingested': json2.Any(res.ingested)
			'images':   json2.Any(res.images)
			'failed':   json2.Any(res.failed.len)
			'ms':       json2.Any(time.since(start).milliseconds())
		})
	}
	for f in res.failed#[..5] {
		log.warn('static image failed', {
			'detail': json2.Any(f)
		})
	}
}

// keep_synced syncs now and then every `every`, until `stop` is closed.
pub fn (mut s Syncer) keep_synced(every time.Duration, log &obs.Logger, mut metrics obs.Metrics, stop chan bool) {
	spawn fn [mut s, every, log, mut metrics, stop] () {
		for {
			s.sync_logged(log, mut metrics)
			select {
				_ := <-stop {
					return
				}
				every {
				}
			}
		}
	}()
}
