module store

import db.pg

// Pg is the PostgreSQL pool (ADR-002). Every statement goes through libpq's parameterized
// calls (PQexecParams): values travel separately from the SQL text, so no query is ever built
// from user input (#24). `stmt` must be a constant; use $1, $2… for every value.
@[heap]
pub struct Pg {
mut:
	db &pg.DB
}

// connect_pg opens a pool of at most `pool` connections.
pub fn connect_pg(url string, pool int) !&Pg {
	db := pg.connect_with_conninfo(url, pg.PoolConfig{
		max_open_conns: pool
		max_idle_conns: pool
	})!
	return &Pg{
		db: db
	}
}

// query runs one statement with its values and returns the rows.
pub fn (mut p Pg) query(stmt string, args ...string) ![]pg.Row {
	return p.db.exec_param_many(stmt, args)
}

// exec runs one statement with its values.
pub fn (mut p Pg) exec(stmt string, args ...string) ! {
	p.db.exec_param_many(stmt, args)!
}

// script runs constant SQL with several statements, such as a migration. It takes no values.
fn (mut p Pg) script(stmt string) ! {
	p.db.exec(stmt)!
}

// tx runs `f` in a READ COMMITTED transaction (PostgreSQL's default; V's driver would pick
// REPEATABLE READ, whose snapshot is taken by the first statement, so a row committed while
// waiting on a lock stays invisible): committed when `f` succeeds, rolled back when it fails.
//
// V never frees what a closure captures, so each call with a capturing `f` keeps its captures for
// as long as the process runs. What runs once per match uses begin instead.
pub fn (mut p Pg) tx(f fn (mut t PgTx) !) ! {
	mut t := p.begin()!
	f(mut t) or {
		t.rollback()
		return err
	}
	t.commit()!
}

// begin opens the same transaction as tx. It must end with commit or rollback, which give the
// connection back to the pool.
fn (mut p Pg) begin() !PgTx {
	return PgTx{
		tx: p.db.begin(transaction_level: .read_committed)!
	}
}

pub fn (mut p Pg) ping() ! {
	p.db.exec('SELECT 1')!
}

pub fn (mut p Pg) close() {
	p.db.close() or {}
}

// PgTx is a transaction in progress; it has the same rules as Pg.
pub struct PgTx {
mut:
	tx &pg.Tx
}

pub fn (mut t PgTx) query(stmt string, args ...string) ![]pg.Row {
	return t.tx.exec_param_many(stmt, args)
}

pub fn (mut t PgTx) exec(stmt string, args ...string) ! {
	t.tx.exec_param_many(stmt, args)!
}

fn (mut t PgTx) commit() ! {
	t.tx.commit()!
}

fn (mut t PgTx) rollback() {
	t.tx.rollback() or {}
}

fn (mut t PgTx) script(stmt string) ! {
	t.tx.exec(stmt)!
}

// col reads a column of a row; NULL reads as ''.
pub fn col(row pg.Row, i int) string {
	return row.val_opt(i) or { '' }
}
