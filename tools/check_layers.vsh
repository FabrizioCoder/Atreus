#!/usr/bin/env -S v

// Checks the import rules in docs/architecture.md: a module imports only lower layers, and only
// the Discord edge imports veyfert. Run: v run tools/check_layers.vsh
import os

const layers = {
	'config':     0
	'obs':        1
	'i18n':       2
	'store':      2
	'riot':       3
	'staticdata': 3
	'jobs':       3
	'input':      4
	'render':     4
	'tracking':   5
	'crawl':      6
	'stats':      5
	'commands':   6
	'edge':       6
	'web':        6
	'cmd':        7
	'tools':      7
	'tests':      7
}

const veyfert_allowed = ['commands', 'edge', 'cmd', 'tools', 'tests']

root := os.dir(os.dir(@FILE))
mut errors := []string{}
for file in os.walk_ext(root, '.v') {
	rel := file.replace(root + os.path_separator, '')
	if rel.starts_with('.toolchain') || rel.starts_with('.') {
		continue
	}
	top := rel.all_before(os.path_separator)
	if top !in layers {
		if rel.contains(os.path_separator) {
			errors << '${rel}: module `${top}` is not in the layer table (docs/architecture.md)'
		}
		continue
	}
	own := layers[top]
	for line in os.read_lines(file)! {
		l := line.trim_space()
		if !l.starts_with('import ') {
			continue
		}
		name := l.all_after('import ').all_before(' ').all_before('{').trim_space()
		first := name.all_before('.')
		if first == 'veyfert' && top !in veyfert_allowed {
			errors << '${rel}: only ${veyfert_allowed} may import veyfert'
		}
		if first in layers && first != top {
			if first in ['cmd', 'tools'] || layers[first] >= own {
				errors << '${rel}: `${top}` (layer ${own}) imports `${first}` (layer ${layers[first]})'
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
println('layers ok')
