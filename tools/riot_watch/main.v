// riot_watch compares the Riot endpoints Atreus calls (riot.endpoints) with Riot's published
// API definitions and fails when one is gone or deprecated (#23). The definitions come from
// the community-maintained riotapi-schema, rebuilt daily from Riot's developer portal:
//   v run tools/riot_watch [schema-url]
// The scheduled workflow .github/workflows/riot-contract.yml runs it and opens an issue.
module main

import json2
import net.http
import os
import riot

const schema_url = 'https://www.mingweisamuel.com/riotapi-schema/openapi-3.0.0.json'

fn main() {
	url := if os.args.len > 1 { os.args[1] } else { schema_url }
	resp := http.get(url) or {
		eprintln('cannot fetch ${url}: ${err}')
		exit(2)
	}
	if resp.status_code != 200 {
		eprintln('${url}: HTTP ${resp.status_code}')
		exit(2)
	}
	doc := json2.decode[json2.Any](resp.body) or {
		eprintln('schema is not JSON: ${err}')
		exit(2)
	}
	paths := (doc.as_map()['paths'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	mut problems := []string{}
	for ep in riot.endpoints {
		def := paths[ep.template] or {
			problems << '- `${ep.name}`: `${ep.template}` is no longer in the API'
			continue
		}
		get := (def.as_map()['get'] or { json2.Any(map[string]json2.Any{}) }).as_map()
		if (get['deprecated'] or { json2.Any(false) }).bool() {
			problems << '- `${ep.name}`: `${ep.template}` is deprecated'
		}
	}
	if problems.len == 0 {
		println('all ${riot.endpoints.len} endpoints are current')
		return
	}
	println('Riot API drift:\n' + problems.join('\n'))
	exit(1)
}
