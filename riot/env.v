module riot

import config
import json2
import obs
import store
import time

// client_from_env builds the production client: the key from RIOT_API_KEY (or
// RIOT_API_KEY_FILE, reread every 30 s so a rotation needs no restart, #22), the limits from
// RIOT_RATE_LIMIT_SHORT and RIOT_RATE_LIMIT_LONG, and Redis for the limiter, the cache and the
// breakers.
pub fn client_from_env(mut redis store.RedisStore, log &obs.Logger, metrics &obs.Metrics) !&Client {
	mut key := config.rotating_secret('RIOT_API_KEY')!
	key.watch(30 * time.second, fn [log] (name string) {
		log.info('riot key rotated', {
			'secret': json2.Any(name)
		})
	})
	mut limits := parse_limits(config.get_or('RIOT_RATE_LIMIT_SHORT', '500/10s'))!
	limits << parse_limits(config.get_or('RIOT_RATE_LIMIT_LONG', '30000/10m'))!
	max_wait := parse_window(config.get_or('RIOT_MAX_WAIT', '10s'))!
	limiter := new_redis_limiter(mut redis, limits)
	return new_client(HttpTransport{}, limiter, store.Kv(redis), ClientOptions{
		key:      fn [mut key] () string {
			return key.get().reveal()
		}
		log:      log
		metrics:  metrics
		max_wait: max_wait
	})
}
