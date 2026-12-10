module main

import config
import crawl
import json2
import obs
import riot
import staticdata
import stats
import store
import sync
import time

// The statistics crawler (#54): off unless STATS_CRAWL is set. One thread per platform reads
// the ladder and the games of its players with the crawler share of the budget (#60); another
// rebuilds the aggregates of the patches with new matches every hour and drops old patches.

// Kinds sorts the items of a patch with the Data Dragon items of that patch, or of the current
// one when the patch is not on disk.
@[heap]
struct Kinds {
mut:
	dragon &staticdata.Store
	mu     &sync.Mutex = sync.new_mutex()
	cache  map[string]stats.ItemKinds
}

fn (mut k Kinds) of(patch string) stats.ItemKinds {
	k.mu.lock()
	defer {
		k.mu.unlock()
	}
	if kinds := k.cache[patch] {
		return kinds
	}
	mut version := ''
	for p in k.dragon.patches() {
		if p.starts_with(patch + '.') {
			version = p
			break
		}
	}
	data := k.dragon.data(version, 'en_US') or { return stats.ItemKinds{} }
	kinds := stats.item_kinds(data.items)
	k.cache[patch] = kinds
	return kinds
}

// start_crawler starts the crawler when STATS_CRAWL is set; the returned channel stops it.
fn start_crawler(db &store.Pg, client &riot.Client, dragon &staticdata.Store, log &obs.Logger, metrics &obs.Metrics) !chan bool {
	stop := chan bool{}
	if !config.bool_or('STATS_CRAWL', false)! {
		return stop
	}
	platforms := config.get_or('STATS_PLATFORMS', 'la1').split(',').map(it.trim_space()).filter(it != '')
	for p in platforms {
		riot.parse_platform(p) or { return error('STATS_PLATFORMS: unknown platform ${p}') }
	}
	mut kinds := &Kinds{
		dragon: dragon
	}
	mut c := crawl.new_crawler(store.new_pg_stats(db), crawl.new_riot_source(client),
		matches_per_hour: config.int_or('STATS_MATCHES_PER_HOUR', 600)!
		patch_cap:        config.int_or('STATS_PATCH_CAP', 150_000)!
		timelines:        config.bool_or('STATS_TIMELINES', true)!
		kinds:            fn [mut kinds] (patch string) stats.ItemKinds {
			return kinds.of(patch)
		}
		log:              log
		metrics:          metrics
	)
	for p in platforms {
		spawn c.keep_crawling(p, stop)
	}
	spawn c.keep_aggregating(time.hour, stop)
	log.info('crawl: started', {
		'platforms': json2.Any(platforms.join(','))
		'per_hour':  json2.Any(c.matches_per_hour)
	})
	return stop
}
