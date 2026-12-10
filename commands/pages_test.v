module commands

import i18n
import json2
import obs
import render
import store
import time
import veyfert
import veyfert.testing

const owner = '7' // testing.From's default user

fn pages_app() &App {
	r := render.new_renderer() or { panic(err) }
	mut app := &App{
		version: 'test'
		website: ''
		log:     obs.memory_logger()
		metrics: obs.new_metrics()
		kv:      store.new_memory_kv()
	}
	app.paged('demo', fn [r] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		labels := ['Summary', 'Ranked', 'Champions']
		img := render.State{
			command: '/demo'
			kind:    .no_data
			label:   labels[page]
			title:   '${args} page ${page + 1}${if fresh { ' fresh' } else { '' }}'
			body:    'Body'
			trace:   'test'
		}.render(r)!
		return Page{
			image:   img
			alt:     '${args}: ${labels[page]}'
			summary: 'Summary of ${args}'
			labels:  labels
		}
	})
	return app
}

fn pages_bot(app &App) (&veyfert.Client, &testing.Transport) {
	mut api := testing.new_transport()
	mut bot := testing.client(none, api)
	bot.components.add(Pager{
		app: app
	})
	return bot, api
}

// first_page answers like a command would and returns the custom_ids of its controls.
fn first_page(app &App) ![]string {
	tr := i18n.new(i18n.english)
	f := app.pagers['demo'] or { return error('not registered') }
	p := f('sombra arcana#lan', 0, false, tr)!
	msg := app.page_message('demo', 'sombra arcana#lan', owner, 0, p, tr)!
	out := json2.encode(msg.components or { [] })
	assert out.contains('"description":"sombra arcana#lan: Summary"'), 'alt text'
	assert out.contains('Summary of sombra arcana#lan'), 'text fallback'
	assert msg.files.len == 1 && msg.files[0].name == 'card.png'
	mut ids := []string{}
	for part in out.split('"custom_id":"')[1..] {
		ids << part.all_before('"')
	}
	for id in ids {
		assert !id.contains('sombra'), 'custom_id holds no arguments: ${id}'
		assert id.len <= 100
	}
	return ids
}

fn click(mut bot veyfert.Client, id string, values []string, user string) string {
	return bot.handle_http(testing.component_interaction(id, values, user_id: user), 2 * time.second).body
}

fn test_next_page_replaces_the_image() ! {
	app := pages_app()
	ids := first_page(app)!
	next := ids.filter(it.ends_with(':n'))[0]
	assert ids.filter(it.ends_with(':p')).len == 1
	mut bot, mut api := pages_bot(app)
	first := click(mut bot, next, [], owner)
	assert first.contains('"type":6'), 'clicks defer the update: ${first}'
	req := api.wait(1, 2 * time.second) or { panic('no edit') }
	assert req.method == .patch && req.url.ends_with('/webhooks/1/token/messages/@original')
	// One attachment, the new one: old pages never pile up on the message.
	assert req.body.contains('"attachments":[{"id":"0","filename":"card.png"')
	assert req.body.contains('2 / 3')
	assert req.body.contains('"parse":[]')
	assert req.body.contains('\x89PNG')
}

fn test_select_jumps_and_the_last_page_disables_next() ! {
	app := pages_app()
	ids := first_page(app)!
	sel := ids.filter(it.ends_with(':s'))[0]
	mut bot, mut api := pages_bot(app)
	click(mut bot, sel, ['2'], owner)
	req := api.wait(1, 2 * time.second) or { panic('no edit') }
	assert req.body.contains('3 / 3')
	next := req.body.all_after(':n"').all_before('}')
	assert next.contains('"disabled":true'), 'next is disabled on the last page'
}

fn test_another_user_cannot_turn_the_pages() ! {
	app := pages_app()
	ids := first_page(app)!
	mut bot, mut api := pages_bot(app)
	out := click(mut bot, ids.filter(it.ends_with(':n'))[0], [], '8')
	assert out.contains('belong to whoever ran the command')
	assert out.contains('"flags":64')
	time.sleep(100 * time.millisecond)
	assert api.requests().len == 0, 'nothing is edited'
}

fn test_expired_controls_are_taken_away() ! {
	app := pages_app()
	ids := first_page(app)!
	next := ids.filter(it.ends_with(':n'))[0]
	// Age the state past Discord's 15 minutes.
	c := parse_page_id(next) or { panic('bad id') }
	mut kv := app.kv
	key := state_key(c.command, c.hash)
	mut st := json2.decode[PageState](kv.get(key)!.value)!
	kv.set(key, json2.encode(PageState{ ...st, created: time.now().unix() - 16 * 60 }), time.hour)!
	mut bot, _ := pages_bot(app)
	out := click(mut bot, next, [], owner)
	assert out.contains('"type":7'), out
	assert out.contains('controls expired')
	assert !out.contains('"custom_id"'), 'no controls are left'
	assert out.contains('attachment://card.png'), 'the image stays'
}

fn test_refresh_skips_caches() ! {
	app := pages_app()
	ids := first_page(app)!
	mut bot, mut api := pages_bot(app)
	click(mut bot, ids.filter(it.ends_with(':r'))[0], [], owner)
	req := api.wait(1, 2 * time.second) or { panic('no edit') }
	assert req.body.contains('1 / 3')
	assert req.body.contains('Summary of')
}
