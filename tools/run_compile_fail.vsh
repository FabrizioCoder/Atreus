#!/usr/bin/env -S v

// Compiles each case in tests/compile_fail and checks that it fails with the message on its
// first line (`// expect: ...`). These cases pin down misuse that must never compile, such as
// reading a Secret's value or calling Riot without the shared client.
// Run: v run tools/run_compile_fail.vsh (with the pinned toolchain: . tools/env.sh)
import os

root := os.dir(os.dir(@FILE))
out := os.join_path(os.temp_dir(), 'atreus_compile_fail_${os.getpid()}')
mut failed := 0
mut cases := os.walk_ext(os.join_path(root, 'tests', 'compile_fail'), '.v')
cases.sort()
for file in cases {
	first := os.read_lines(file)![0]
	if !first.starts_with('// expect: ') {
		eprintln('FAIL ${os.file_name(file)}: the first line must be `// expect: <message>`')
		failed++
		continue
	}
	expect := first.all_after('// expect: ')
	res := os.exec([@VEXE, '-o', out, file])
	if res.exit_code == 0 || !res.output.contains(expect) {
		eprintln('FAIL ${os.file_name(file)}: expected an error with `${expect}`, got:\n${res.output}')
		failed++
	} else {
		println('ok   ${os.file_name(file)}')
	}
}
os.rm(out) or {}
if failed > 0 {
	exit(1)
}
