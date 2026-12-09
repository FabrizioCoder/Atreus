module edge

import os
import store
import time
import veyfert
import veyfert.discord

// Registration says where commands go: a development guild, where changes apply at once and
// nothing global is touched, or global.
pub struct Registration {
pub:
	dev_guild ?discord.Snowflake
}

pub fn (r Registration) scope() string {
	if g := r.dev_guild {
		return 'guild:${g}'
	}
	return 'global'
}

// register_commands uploads the bot's commands only when they changed since the last upload of
// any process. veyfert compares the commands with a stamp file (`cache_path`); the stamp lives
// in Redis so every process and every deployment shares it, and a lock lets one process upload
// at a time. It returns whether an upload happened.
pub fn register_commands(mut bot veyfert.Client, mut kv store.Kv, reg Registration) !bool {
	lock_key := 'atreus:commands:lock'
	stamp_key := 'atreus:commands:stamp:${reg.scope()}'
	if !kv.set_nx(lock_key, os.getpid().str(), time.minute)! {
		return false // another process is registering right now
	}
	defer {
		kv.del(lock_key) or {}
	}
	path := os.join_path(os.temp_dir(), 'atreus-commands-${os.getpid()}.stamp')
	os.rm(path) or {}
	defer {
		os.rm(path) or {}
	}
	before := kv.get(stamp_key)!
	if before.found {
		os.write_file(path, before.value)!
	}
	bot.upload_commands(guild_id: reg.dev_guild, cache_path: path)!
	after := os.read_file(path)!
	if before.found && after == before.value {
		return false
	}
	kv.set(stamp_key, after, 90 * 24 * time.hour)!
	return true
}
