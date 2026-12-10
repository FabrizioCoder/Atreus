#!/usr/bin/env -S v

// Fails when a Markdown file under docs/ is not linked from docs/README.md, or when a relative
// link in any doc points to a file that does not exist. Run: v run tools/check_docs.vsh
import os

root := os.dir(os.dir(@FILE))
docs := os.join_path(root, 'docs')
index := os.read_file(os.join_path(docs, 'README.md'))!
mut errors := []string{}
for file in os.walk_ext(docs, '.md') {
	rel := file.replace(docs + os.path_separator, '')
	if rel == 'README.md' {
		continue
	}
	if !index.contains('(${rel})') {
		errors << 'docs/README.md does not link ${rel}'
	}
}
mut all := os.walk_ext(docs, '.md')
all << os.join_path(root, 'README.md')
for file in all {
	text := os.read_file(file)!
	mut rest := text
	for rest.contains('](') {
		target := rest.all_after('](').all_before(')')
		rest = rest.all_after('](')
		if target.starts_with('http') || target.starts_with('#') || target.starts_with('mailto:') {
			continue
		}
		path := target.all_before('#')
		if path == '' {
			continue
		}
		full := os.norm_path(os.join_path(os.dir(file), path))
		if !full.starts_with(root) {
			continue // a GitHub page outside the repository, such as ../../issues
		}
		if !os.exists(os.join_path(os.dir(file), path)) {
			errors << '${file.replace(root + os.path_separator, '')}: broken link ${target}'
		}
	}
}
if errors.len > 0 {
	for e in errors {
		eprintln(e)
	}
	exit(1)
}
println('docs ok')
