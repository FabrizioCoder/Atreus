module commands

import os

// Every message goes through safe.v, which sets allowed_mentions so no user text can ping
// @everyone, @here or a role (#12). This test fails when code in commands/ answers directly.
fn test_every_reply_goes_through_safe() {
	dir := os.dir(@FILE)
	forbidden := ['ctx.write(', '.edit_response(', '.followup(', '.messages.write(', '.messages.edit(',
		'.messages.reply(', '.users.write(']
	mut offenders := []string{}
	for file in os.ls(dir) or { [] } {
		if !file.ends_with('.v') || file.ends_with('_test.v') || file == 'safe.v' {
			continue
		}
		for i, line in os.read_lines(os.join_path(dir, file)) or { [] } {
			for f in forbidden {
				if line.contains(f) {
					offenders << '${file}:${i + 1}: ${line.trim_space()}'
				}
			}
		}
	}
	assert offenders.len == 0, 'answer through commands.reply/edit/followup instead:\n${offenders.join('\n')}'
}

fn test_safe_sets_no_mentions_unless_users_are_named() {
	opts := safe(content: '@everyone hi')
	am := opts.allowed_mentions or { panic('allowed_mentions not set') }
	assert (am.parse or { ['x'] }).len == 0
	assert !(am.replied_user or { true })
}
