module config

import os
import sync
import time

// RotatingSecret is a credential that can change while the process runs: the Riot API key is
// rotated by writing the new key to the file named by NAME_FILE. `get` always returns the
// current value; `refresh` (called periodically) picks up a changed file.
@[heap]
pub struct RotatingSecret {
	name string
	path string // the NAME_FILE path, or '' when the value came from the environment
mut:
	mu      &sync.RwMutex = sync.new_rwmutex()
	current Secret
	mtime   i64
}

pub fn rotating_secret(name string) !&RotatingSecret {
	s := secret(name)!
	path := (os.getenv_opt('${name}_FILE') or { '' }).trim_space()
	from_env := (os.getenv_opt(name) or { '' }).trim_space() != ''
	return &RotatingSecret{
		name:    name
		path:    if from_env { '' } else { path }
		current: s
		mtime:   if path != '' { os.file_last_mod_unix(path) } else { 0 }
	}
}

pub fn (mut r RotatingSecret) get() Secret {
	r.mu.rlock()
	defer {
		r.mu.runlock()
	}
	return r.current
}

// refresh reloads the file when it changed. It returns true when the value changed.
pub fn (mut r RotatingSecret) refresh() !bool {
	if r.path == '' {
		return false
	}
	mtime := os.file_last_mod_unix(r.path)
	if mtime == r.mtime {
		return false
	}
	text := os.read_file(r.path)!.trim_space()
	if text == '' {
		return error('config: ${r.name}_FILE is empty; keeping the current value')
	}
	r.mu.lock()
	defer {
		r.mu.unlock()
	}
	r.mtime = mtime
	if text == r.current.value {
		return false
	}
	r.current = Secret.new(text)
	return true
}

// watch calls refresh every `interval` and `on_change` after a rotation, until the process ends.
pub fn (mut r RotatingSecret) watch(interval time.Duration, on_change fn (name string)) {
	spawn fn [mut r, interval, on_change] () {
		for {
			time.sleep(interval)
			if changed := r.refresh() {
				if changed {
					on_change(r.name)
				}
			} else {
				eprintln(redact(err.msg()))
			}
		}
	}()
}
