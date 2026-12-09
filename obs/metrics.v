module obs

import math
import strings
import sync
import time

// Metrics is a small Prometheus registry: counters, gauges and histograms with labels, exposed
// in the text format by `expose`.
@[heap]
pub struct Metrics {
mut:
	mu         &sync.Mutex = sync.new_mutex()
	help       map[string]string
	kinds      map[string]string
	values     map[string]f64       // series key (name + labels text) -> value
	histograms map[string]Histogram // series key -> histogram
	buckets    map[string][]f64
}

struct Histogram {
mut:
	counts []u64
	sum    f64
	count  u64
}

pub const default_buckets = [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0]

pub fn new_metrics() &Metrics {
	return &Metrics{}
}

// Labels are written sorted by name, so equal sets always make the same series.
pub type Labels = map[string]string

fn labels_text(labels Labels) string {
	if labels.len == 0 {
		return ''
	}
	mut keys := labels.keys()
	keys.sort()
	mut parts := []string{}
	for k in keys {
		v := labels[k].replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')
		parts << '${k}="${v}"'
	}
	return '{' + parts.join(',') + '}'
}

fn (mut m Metrics) declare(name string, kind string, help string) {
	if name !in m.kinds {
		m.kinds[name] = kind
		m.help[name] = help
	}
}

// inc adds `by` to a counter.
pub fn (mut m Metrics) inc(name string, help string, labels Labels, by f64) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.declare(name, 'counter', help)
	key := name + labels_text(labels)
	m.values[key] = m.values[key] + by
}

// set sets a gauge.
pub fn (mut m Metrics) set(name string, help string, labels Labels, value f64) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.declare(name, 'gauge', help)
	m.values[name + labels_text(labels)] = value
}

// observe records a value (seconds, bytes…) in a histogram.
pub fn (mut m Metrics) observe(name string, help string, labels Labels, value f64) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.declare(name, 'histogram', help)
	if name !in m.buckets {
		m.buckets[name] = default_buckets
	}
	bounds := m.buckets[name]
	key := name + labels_text(labels)
	mut h := m.histograms[key] or {
		Histogram{
			counts: []u64{len: bounds.len}
		}
	}
	for i, b in bounds {
		if value <= b {
			h.counts[i]++
		}
	}
	h.sum += value
	h.count++
	m.histograms[key] = h
}

// since observes the seconds elapsed from `start`.
pub fn (mut m Metrics) since(name string, help string, labels Labels, start time.Time) {
	m.observe(name, help, labels, f64(time.since(start).microseconds()) / 1e6)
}

// value returns a counter or gauge, for tests and health checks.
pub fn (mut m Metrics) value(name string, labels Labels) f64 {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.values[name + labels_text(labels)] or { 0 }
}

// expose returns every series in Prometheus' text format.
pub fn (mut m Metrics) expose() string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut sb := strings.new_builder(4096)
	mut names := m.kinds.keys()
	names.sort()
	for name in names {
		sb.writeln('# HELP ${name} ${m.help[name]}')
		sb.writeln('# TYPE ${name} ${m.kinds[name]}')
		if m.kinds[name] == 'histogram' {
			bounds := m.buckets[name]
			for key in series_of(m.histograms.keys(), name) {
				h := m.histograms[name + key] or { continue }
				inner := if key == '' { '' } else { key[1..key.len - 1] + ',' }
				for i, b in bounds {
					sb.writeln('${name}_bucket{${inner}le="${fmt_float(b)}"} ${h.counts[i]}')
				}
				sb.writeln('${name}_bucket{${inner}le="+Inf"} ${h.count}')
				sb.writeln('${name}_sum${key} ${fmt_float(h.sum)}')
				sb.writeln('${name}_count${key} ${h.count}')
			}
			continue
		}
		for key in series_of(m.values.keys(), name) {
			sb.writeln('${name}${key} ${fmt_float(m.values[name + key])}')
		}
	}
	return sb.str()
}

fn fmt_float(x f64) string {
	if x == math.floor(x) && math.abs(x) < 1e15 {
		return i64(x).str()
	}
	return x.str()
}

// series_of returns the label texts of every series of metric `name`, sorted.
fn series_of(keys []string, name string) []string {
	mut out := []string{}
	for k in keys {
		if k == name || (k.starts_with(name) && k[name.len] == `{`) {
			out << k[name.len..]
		}
	}
	out.sort()
	return out
}
