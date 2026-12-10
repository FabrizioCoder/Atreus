module tracking

import obs
import riot
import sync
import time

// The budget guard (#52). Tracking may fill 70% of each request window (the `tracking` class,
// #60); past that its calls wait for a slot and then fail. The guard keeps it under that line
// by spacing the checks out instead: it reads how full each routing value's windows are and
// stretches the polling intervals of the accounts on that platform or region. Alerts arrive
// later; nothing fails and commands keep their share.

@[params]
pub struct GuardOptions {
pub:
	soft f64 = 0.5  // usage where intervals start to stretch
	hard f64 = 0.65 // usage where they are stretched the most (tracking's ceiling is 0.7)
	most f64 = 8.0  // the longest stretch: 8× every interval
	// ease is how fast the stretch comes back down per update once usage falls (it goes up at
	// once): 0.8 takes it from 8× to 1× in about ten updates.
	ease f64 = 0.8
	// routings are the routing values an account's calls count against: its platform and its
	// region (match-v5).
	routings fn (platform string) []string = platform_routings
	// metrics gets riot_budget_used_ratio and tracking_stretch for every routing value (#62).
	metrics &obs.Metrics = obs.new_metrics()
}

pub fn platform_routings(platform string) []string {
	p := riot.parse_platform(platform) or { return [platform] }
	return [platform, '${p.region()}']
}

@[heap]
pub struct Guard {
	GuardOptions
mut:
	usage   fn (routing string) !f64
	mu      &sync.Mutex = sync.new_mutex()
	stretch map[string]f64 // by routing value
}

// new_guard watches the windows through `usage`, which is riot.Limiter.usage in production.
pub fn new_guard(usage fn (routing string) !f64, o GuardOptions) &Guard {
	return &Guard{
		GuardOptions: o
		usage:        usage
	}
}

// target is the stretch a usage calls for.
pub fn (g &Guard) target(usage f64) f64 {
	if usage <= g.soft {
		return 1.0
	}
	if usage >= g.hard {
		return g.most
	}
	return 1.0 + (g.most - 1.0) * (usage - g.soft) / (g.hard - g.soft)
}

// update reads the usage of each routing value and moves its stretch: up to the target at once,
// down towards it gradually, so a quiet moment does not bring back the burst.
pub fn (mut g Guard) update(routings []string) {
	for r in routings {
		u := g.usage(r) or { continue }
		want := g.target(u)
		g.mu.lock()
		now := g.stretch[r] or { 1.0 }
		g.stretch[r] = if want >= now { want } else { f64_max(want, now * g.ease) }
		stretch := g.stretch[r]
		g.mu.unlock()
		mut m := g.metrics
		m.set('riot_budget_used_ratio', 'How full the fullest application rate window is', {
			'routing': r
		}, u)
		m.set('tracking_stretch', 'How much tracking intervals are stretched', {
			'routing': r
		}, stretch)
	}
}

// slowdown is how much to stretch the intervals of an account on `platform`: the most of its
// routing values. It is the engine's EngineOptions.slowdown.
pub fn (g &Guard) slowdown(platform string) f64 {
	mut most := 1.0
	g.mu.lock()
	for r in g.routings(platform) {
		most = f64_max(most, g.stretch[r] or { 1.0 })
	}
	g.mu.unlock()
	return most
}

fn f64_max(a f64, b f64) f64 {
	return if a > b { a } else { b }
}

// keep_watching updates the routing values every `every` until `stop` closes, and publishes the
// stretch of each.
pub fn (mut g Guard) keep_watching(routings []string, every time.Duration, stop chan bool) {
	for {
		g.update(routings)
		select {
			_ := <-stop {
				return
			}
			every {
			}
		}
	}
}

// all_routings is every platform and region Atreus can call.
pub fn all_routings() []string {
	mut out := []string{}
	for p in riot.platforms {
		out << '${p}'
		r := '${p.region()}'
		if r !in out {
			out << r
		}
	}
	return out
}
