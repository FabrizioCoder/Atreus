module store

import config
import json2
import obs

// pg_from_env opens the pool at DATABASE_URL with DATABASE_POOL connections (default 8).
pub fn pg_from_env() !&Pg {
	url := config.secret('DATABASE_URL')!
	pool := config.int_or('DATABASE_POOL', 8)!
	return connect_pg(url.reveal(), pool) or {
		return error('cannot connect to PostgreSQL: ${config.redact(err.msg())}')
	}
}

// migrate_on_start applies pending migrations unless MIGRATE_ON_START=false. Every process
// may do it at once: the advisory lock in migrate_up applies each migration once.
pub fn migrate_on_start(mut p Pg, log &obs.Logger) ! {
	if !config.bool_or('MIGRATE_ON_START', true)! {
		return
	}
	n := migrate_up(mut p)!
	if n > 0 {
		log.info('database migrated', {
			'applied': json2.Any(n)
			'version': json2.Any(migrations.last().version)
		})
	}
}
