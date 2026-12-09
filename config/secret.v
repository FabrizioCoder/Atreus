module config

import sync

// Secret holds a credential. It prints as `[redacted]`, and every secret value is registered so
// that `redact` can scrub it from logs and error messages.
pub struct Secret {
	value string
}

// Secret.new wraps a credential and registers it for redaction.
pub fn Secret.new(value string) Secret {
	v := value.trim_space()
	register(v)
	return Secret{
		value: v
	}
}

// reveal returns the credential, for the one place that sends it (an HTTP header, a connection
// string). Never log or format what it returns.
pub fn (s Secret) reveal() string {
	return s.value
}

pub fn (s Secret) is_empty() bool {
	return s.value == ''
}

pub fn (s Secret) str() string {
	return '[redacted]'
}

struct Registry {
mut:
	mu     &sync.RwMutex = sync.new_rwmutex()
	values []string
}

const registry = &Registry{}

// Values shorter than this are not scrubbed: they would replace ordinary words and numbers.
const min_secret_len = 8

fn register(value string) {
	if value.len < min_secret_len {
		return
	}
	mut r := registry
	r.mu.lock()
	if value !in r.values {
		r.values << value
	}
	r.mu.unlock()
}

// redact replaces every registered secret in `text` with `[redacted]`, plus anything shaped like
// a Riot API key or a Discord bot token, registered or not.
pub fn redact(text string) string {
	mut out := text
	mut r := registry
	r.mu.rlock()
	for v in r.values {
		if out.contains(v) {
			out = out.replace(v, '[redacted]')
		}
	}
	r.mu.runlock()
	return redact_patterns(out)
}

// redact_patterns scrubs RGAPI-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx keys and three-part
// base64url Discord tokens without regular expressions.
fn redact_patterns(text string) string {
	mut out := text
	for {
		i := out.index('RGAPI-') or { break }
		mut j := i + 6
		for j < out.len && (out[j].is_hex_digit() || out[j] == `-`) {
			j++
		}
		out = out[..i] + '[redacted]' + out[j..]
	}
	return redact_discord_tokens(out)
}

fn is_b64url(c u8) bool {
	return c.is_alnum() || c == `-` || c == `_`
}

// A Discord bot token is base64(user id) . 6+ chars . 27+ chars, all base64url.
fn redact_discord_tokens(text string) string {
	mut out := []u8{cap: text.len}
	mut i := 0
	for i < text.len {
		if is_b64url(text[i]) && (i == 0 || !is_b64url(text[i - 1])) {
			mut j := i
			mut parts := [0, 0, 0]
			mut p := 0
			for j < text.len && p < 3 {
				if is_b64url(text[j]) {
					parts[p]++
				} else if text[j] == `.` && p < 2 && parts[p] > 0 {
					p++
				} else {
					break
				}
				j++
			}
			if p == 2 && parts[0] >= 18 && parts[1] >= 6 && parts[2] >= 27 {
				out << '[redacted]'.bytes()
				i = j
				continue
			}
		}
		out << text[i]
		i++
	}
	return out.bytestr()
}
