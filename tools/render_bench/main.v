// render_bench renders the kit's cards many times and prints the render time percentiles that
// docs/rendering.md and the SLOs quote:
//   v -prod run tools/render_bench [runs]
module main

import arrays
import os
import render
import time

fn percentile(sorted []time.Duration, p f64) time.Duration {
	i := int(f64(sorted.len - 1) * p)
	return sorted[i]
}

fn report(name string, mut times []time.Duration, bytes int) {
	times.sort(a < b)
	mean := time.Duration((arrays.sum(times.map(i64(it))) or { 0 }) / times.len)
	println('${name:-18} runs ${times.len:4}  mean ${mean.milliseconds():4} ms  p50 ${percentile(times, 0.5).milliseconds():4} ms  p95 ${percentile(times, 0.95).milliseconds():4} ms  max ${times.last().milliseconds():4} ms  png ${bytes / 1024} KB')
}

fn main() {
	runs := if os.args.len > 1 { os.args[1].int() } else { 200 }
	r := render.new_renderer()!
	state := render.State{
		command: '/profile'
		kind:    .not_found
		label:   'Sin resultados'
		title:   'No encontramos ese Riot ID'
		body:    'Revisa el nombre y el #tag. ¿Quisiste decir Sombra Arcana#LAN o Sombra Arcana#LA1?'
		trace:   'Busca con /profile riot-id:nombre#tag'
	}
	// A 1280 × 755 PNG, the size of a Data Dragon splash, stands in for one.
	splash_png := r.png('<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="755"><defs><radialGradient id="g"><stop offset="0" stop-color="#aa3366"/><stop offset="1" stop-color="#223366"/></radialGradient></defs><rect width="1280" height="755" fill="url(#g)"/></svg>')!
	splash_path := os.join_path(os.temp_dir(), 'atreus-bench-splash.png')
	os.write_file(splash_path, splash_png.png.bytestr())!
	frame := render.Frame{
		command: '/profile'
		tabs:    ['Resumen', 'Clasificatorias', 'Campeones']
		meta:    'LAN · Parche 16.23'
		trace:   'Sombra Arcana#LAN · Datos de Riot Games · 02 dic 21:31'
		splash:  splash_path
	}
	mut a := []time.Duration{}
	mut a_bytes := 0
	mut b := []time.Duration{}
	mut b_bytes := 0
	for _ in 0 .. runs {
		sw := time.new_stopwatch()
		img := state.render(r)!
		a << sw.elapsed()
		a_bytes = img.png.len
		sw2 := time.new_stopwatch()
		img2 := r.png(frame.draw(r).str())!
		b << sw2.elapsed()
		b_bytes = img2.png.len
	}
	report('state 1200x360', mut a, a_bytes)
	report('frame+cut 1200x675', mut b, b_bytes)
	os.rm(splash_path) or {}
}
