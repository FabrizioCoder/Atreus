module render

import obs
import store

fn test_cache_renders_once_per_key() ! {
	r := new_renderer()!
	mut c := Cache{
		kv:      store.new_memory_kv()
		metrics: obs.new_metrics()
	}
	mut renders := &[]int{}
	st := State{
		command: '/profile'
		kind:    .no_data
		label:   'x'
		title:   'Nothing yet'
		body:    'Play a game.'
		trace:   'test'
	}
	build := fn [r, st, mut renders] () !Image {
		renders << 1
		return st.render(r)
	}
	key := Key{
		command: 'profile'
		args:    'sombra arcana#lan'
		page:    0
		version: 'v1'
		locale:  'es-ES'
	}
	first := c.get_or_render(key, build)!
	second := c.get_or_render(key, build)!
	assert renders.len == 1
	assert first.png == second.png
	assert second.height == height_state, 'a cached image knows its size'
	c.get_or_render(Key{ ...key, locale: 'en-US' }, build)!
	c.get_or_render(Key{ ...key, page: 1 }, build)!
	c.get_or_render(Key{ ...key, version: 'v2' }, build)!
	assert renders.len == 4, 'locale, page and data version are part of the key'
	assert c.metrics.value('render_cache_total', {
		'command': 'profile'
		'result':  'hit'
	}) == 1
	assert !key.redis_key().contains('sombra'), 'keys hold no user text'
}
