module store

// Migration is one versioned schema change with its way back.
pub struct Migration {
pub:
	version int
	name    string
	up      string
	down    string
}

// migrations are embedded, so a binary always carries the schema it expects.
pub const migrations = [
	Migration{
		version: 1
		name:    'init'
		up:      $embed_file('migrations/0001_init.up.sql').to_string()
		down:    $embed_file('migrations/0001_init.down.sql').to_string()
	},
	Migration{
		version: 2
		name:    'feeds'
		up:      $embed_file('migrations/0002_feeds.up.sql').to_string()
		down:    $embed_file('migrations/0002_feeds.down.sql').to_string()
	},
	Migration{
		version: 3
		name:    'head_to_head'
		up:      $embed_file('migrations/0003_head_to_head.up.sql').to_string()
		down:    $embed_file('migrations/0003_head_to_head.down.sql').to_string()
	},
	Migration{
		version: 4
		name:    'tracking'
		up:      $embed_file('migrations/0004_tracking.up.sql').to_string()
		down:    $embed_file('migrations/0004_tracking.down.sql').to_string()
	},
	Migration{
		version: 5
		name:    'rank_roles'
		up:      $embed_file('migrations/0005_rank_roles.up.sql').to_string()
		down:    $embed_file('migrations/0005_rank_roles.down.sql').to_string()
	},
	Migration{
		version: 6
		name:    'live_panel'
		up:      $embed_file('migrations/0006_live_panel.up.sql').to_string()
		down:    $embed_file('migrations/0006_live_panel.down.sql').to_string()
	},
	Migration{
		version: 7
		name:    'stats'
		up:      $embed_file('migrations/0007_stats.up.sql').to_string()
		down:    $embed_file('migrations/0007_stats.down.sql').to_string()
	},
	Migration{
		version: 8
		name:    'lane_check'
		up:      $embed_file('migrations/0008_lane_check.up.sql').to_string()
		down:    $embed_file('migrations/0008_lane_check.down.sql').to_string()
	},
	Migration{
		version: 9
		name:    'seed_seen'
		up:      $embed_file('migrations/0009_seed_seen.up.sql').to_string()
		down:    $embed_file('migrations/0009_seed_seen.down.sql').to_string()
	},
	Migration{
		version: 10
		name:    'duo_visible'
		up:      $embed_file('migrations/0010_duo_visible.up.sql').to_string()
		down:    $embed_file('migrations/0010_duo_visible.down.sql').to_string()
	},
]

// Every process may run migrations at start. Each migration takes a transaction-scoped advisory
// lock first (a session lock could be taken and released on different pooled connections), so
// concurrent starts apply each migration once.
const migrate_lock = '7212024' // any constant, shared by every Atreus process

const create_migrations_table = 'CREATE TABLE IF NOT EXISTS schema_migrations (version int PRIMARY KEY, name text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())'

// applied lists the versions in the database, in order.
pub fn applied(mut p Pg) ![]int {
	p.tx(fn (mut t PgTx) ! {
		t.exec('SELECT pg_advisory_xact_lock($1::bigint)', migrate_lock)!
		t.script('SET LOCAL client_min_messages = warning')! // no NOTICE when the table exists
		t.script(create_migrations_table)!
	})!
	return p.query('SELECT version FROM schema_migrations ORDER BY version')!.map(col(it,
		0).int())
}

// migrate_up applies every pending migration, each in its own transaction, and returns how
// many it applied.
pub fn migrate_up(mut p Pg) !int {
	applied(mut p)!
	mut out := &TxOut{}
	for m in migrations {
		p.tx(fn [m, mut out] (mut t PgTx) ! {
			t.exec('SELECT pg_advisory_xact_lock($1::bigint)', migrate_lock)!
			if t.query('SELECT 1 FROM schema_migrations WHERE version = $1', m.version.str())!.len > 0 {
				return
			}
			t.script(m.up)!
			t.exec('INSERT INTO schema_migrations (version, name) VALUES ($1, $2)', m.version.str(),
				m.name)!
			out.count++
		})!
	}
	return out.count
}

// migrate_down rolls back the last `steps` migrations, newest first, and returns how many it
// rolled back.
pub fn migrate_down(mut p Pg, steps int) !int {
	mut out := &TxOut{}
	for _ in 0 .. steps {
		mut done := applied(mut p)!
		if done.len == 0 {
			break
		}
		last := done.last()
		found := migrations.filter(it.version == last)
		if found.len == 0 {
			return error('migration ${last} is in the database but not in this binary')
		}
		m := found[0]
		p.tx(fn [m, mut out] (mut t PgTx) ! {
			t.exec('SELECT pg_advisory_xact_lock($1::bigint)', migrate_lock)!
			if t.query('SELECT 1 FROM schema_migrations WHERE version = $1', m.version.str())!.len == 0 {
				return
			}
			t.script(m.down)!
			t.exec('DELETE FROM schema_migrations WHERE version = $1', m.version.str())!
			out.count++
		})!
	}
	return out.count
}
