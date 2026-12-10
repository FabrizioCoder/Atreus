#!/usr/bin/env -S v

// Checks that no SQL is built from values (#24). Every statement goes through store.Pg, whose
// calls send values separately ($1, $2…), so the SQL text must be constant:
//   - only `store` imports db.pg;
//   - the first argument of query/exec/script is a string literal without interpolation and
//     without `+`, or one of the constants listed below.
// Run: v run tools/check_sql.vsh
import os

// Identifiers that hold constant SQL: embedded migrations and the wrappers' own parameter.
const constant_sql = ['stmt', 'm.up', 'm.down', 'create_migrations_table']

root := os.dir(os.dir(@FILE))
mut errors := []string{}
mut calls := 0
for file in os.walk_ext(root, '.v') {
	rel := file.replace(root + os.path_separator, '')
	if rel.starts_with('.') {
		continue
	}
	top := rel.all_before(os.path_separator)
	lines := os.read_lines(file) or { panic(err) }
	for n, line in lines {
		code := line.trim_space()
		if code.starts_with('//') {
			continue
		}
		if code == 'import db.pg' && top != 'store' {
			errors << '${rel}:${n + 1}: only the store module talks to PostgreSQL'
		}
		if top != 'store' {
			continue
		}
		for method in ['query', 'exec', 'script', 'exec_param_many', 'exec_param'] {
			mut from := 0
			for {
				idx := line.index_after('.${method}(', from) or { break }
				from = idx + method.len + 2
				calls++
				arg := line[from..].trim_space()
				if arg == '' {
					errors << '${rel}:${n + 1}: put the SQL on the same line as .${method}('
					continue
				}
				q := arg[0]
				if q == `'` || q == `"` {
					end := arg.index_after(q.ascii_str(), 1) or {
						errors << '${rel}:${n + 1}: unterminated SQL literal'
						continue
					}
					literal := arg[1..end]
					rest := arg[end + 1..].trim_space()
					if literal.contains('$' + '{') {
						errors << '${rel}:${n + 1}: SQL built with interpolation; pass values as $1, $2…'
					} else if rest.starts_with('+') {
						errors << '${rel}:${n + 1}: SQL built with `+`; pass values as $1, $2…'
					}
					continue
				}
				ident := arg.all_before(',').all_before(')').trim_space()
				if ident !in constant_sql {
					errors << '${rel}:${n + 1}: .${method}(${ident}…): SQL must be a literal or a known constant (tools/check_sql.vsh)'
				}
			}
		}
	}
}
if errors.len > 0 {
	for e in errors {
		eprintln(e)
	}
	exit(1)
}
println('check_sql: ${calls} statements, all constant')
