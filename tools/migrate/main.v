// migrate applies or rolls back the database schema (#24). The binaries apply pending
// migrations at start; this tool is for rolling back and for checking a database by hand.
//
//   migrate status     applied and pending versions
//   migrate up         apply every pending migration
//   migrate down [N]   roll back the last N migrations (default 1)
//
// It reads DATABASE_URL like the binaries (docs/configuration.md).
module main

import config
import os
import store

fn main() {
	run(os.args[1..]) or {
		eprintln('migrate: ${config.redact(err.msg())}')
		exit(1)
	}
}

fn run(args []string) ! {
	config.load_dotenv('.env')
	cmd := if args.len > 0 { args[0] } else { 'status' }
	mut p := store.pg_from_env()!
	defer {
		p.close()
	}
	match cmd {
		'status' {
			done := store.applied(mut p)!
			for m in store.migrations {
				state := if m.version in done { 'applied' } else { 'pending' }
				println('${m.version:04} ${m.name:-20} ${state}')
			}
			for v in done {
				if !store.migrations.any(it.version == v) {
					println('${v:04} ${'?':-20} applied, unknown to this binary')
				}
			}
		}
		'up' {
			n := store.migrate_up(mut p)!
			println('applied ${n}')
		}
		'down' {
			steps := if args.len > 1 { args[1].int() } else { 1 }
			if steps < 1 {
				return error('down takes a positive number of steps')
			}
			n := store.migrate_down(mut p, steps)!
			println('rolled back ${n}')
		}
		else {
			return error('unknown command `${cmd}`; use status, up or down [N]')
		}
	}
}
