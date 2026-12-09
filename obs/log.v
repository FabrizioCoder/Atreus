module obs

import config
import crypto.rand
import json2
import os
import sync
import time

pub enum Level {
	debug
	info
	warn
	error
}

pub fn parse_level(s string) Level {
	return match s.to_lower() {
		'debug' { .debug }
		'warn', 'warning' { .warn }
		'error' { .error }
		else { .info }
	}
}

// Fields are the structured context of a log line.
pub type Fields = map[string]json2.Any

// Logger writes one JSON object per line: ts, level, msg, the logger's fields and the call's
// fields. Every string goes through config.redact, so secrets never reach the output.
@[heap]
pub struct Logger {
	fields Fields
	sink   &Sink
}

@[heap]
struct Sink {
mut:
	mu    &sync.Mutex = sync.new_mutex()
	out   os.File
	level Level
	lines []string // kept in memory instead of written, for tests
	keep  bool
}

// new_logger writes to stderr from `level` up.
pub fn new_logger(level Level) &Logger {
	return &Logger{
		sink: &Sink{
			out:   os.stderr()
			level: level
		}
	}
}

// memory_logger keeps the lines for tests to read with `lines()`.
pub fn memory_logger() &Logger {
	return &Logger{
		sink: &Sink{
			level: .debug
			keep:  true
		}
	}
}

// with returns a logger that adds `fields` to every line.
pub fn (l &Logger) with(fields Fields) &Logger {
	mut all := l.fields.clone()
	for k, v in fields {
		all[k] = v
	}
	return &Logger{
		fields: all
		sink:   l.sink
	}
}

pub fn (l &Logger) set_level(level Level) {
	mut s := l.sink
	s.mu.lock()
	s.level = level
	s.mu.unlock()
}

pub fn (l &Logger) debug(msg string, fields Fields) {
	l.write(.debug, msg, fields)
}

pub fn (l &Logger) info(msg string, fields Fields) {
	l.write(.info, msg, fields)
}

pub fn (l &Logger) warn(msg string, fields Fields) {
	l.write(.warn, msg, fields)
}

pub fn (l &Logger) error(msg string, fields Fields) {
	l.write(.error, msg, fields)
}

pub fn (l &Logger) lines() []string {
	mut s := l.sink
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.lines.clone()
}

fn (l &Logger) write(level Level, msg string, fields Fields) {
	mut s := l.sink
	if int(level) < int(s.level) {
		return
	}
	mut obj := map[string]json2.Any{}
	obj['ts'] = json2.Any(time.utc().format_rfc3339_micro())
	obj['level'] = json2.Any(level.str())
	obj['msg'] = json2.Any(config.redact(msg))
	for k, v in l.fields {
		obj[k] = scrub(v)
	}
	for k, v in fields {
		obj[k] = scrub(v)
	}
	line := json2.encode(obj)
	s.mu.lock()
	if s.keep {
		s.lines << line
	} else {
		s.out.writeln(line) or {}
		s.out.flush()
	}
	s.mu.unlock()
}

fn scrub(v json2.Any) json2.Any {
	if v is string {
		return json2.Any(config.redact(v))
	}
	return v
}

// request_id returns a new random id (12 hex characters) for correlating the log lines, metrics
// and Riot calls of one interaction or job.
pub fn request_id() string {
	b := rand.bytes(6) or { return time.now().unix_nano().hex() }
	return b.hex()
}

// err_fields is the conventional field set for an error.
pub fn err_fields(err IError) Fields {
	return {
		'err': json2.Any(config.redact(err.msg()))
	}
}
