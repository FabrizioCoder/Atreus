module commands

import veyfert
import veyfert.discord

// no_mentions lets a message ping nobody: no @everyone, @here, roles or users, whatever its text
// contains. Every message Atreus sends uses it unless it names the users to ping (#12).
pub fn no_mentions() discord.AllowedMentions {
	return discord.AllowedMentions{
		parse:        []string{}
		replied_user: false
	}
}

// only_users lets a message ping exactly these users and nothing else.
pub fn only_users(ids []discord.Snowflake) discord.AllowedMentions {
	return discord.AllowedMentions{
		parse: []string{}
		users: ids
	}
}

// safe returns `opts` with allowed_mentions set to no_mentions() when it was not set.
pub fn safe(opts veyfert.MessageOptions) veyfert.MessageOptions {
	if _ := opts.allowed_mentions {
		return opts
	}
	return veyfert.MessageOptions{
		...opts
		allowed_mentions: no_mentions()
	}
}

// reply answers an interaction with mentions disabled.
pub fn reply(mut ctx veyfert.CommandContext, opts veyfert.MessageOptions) ! {
	ctx.write(safe(opts))!
}

// edit edits the deferred or first answer with mentions disabled.
pub fn edit(mut ctx veyfert.CommandContext, opts veyfert.MessageOptions) ! {
	ctx.edit_response(safe(opts))!
}
