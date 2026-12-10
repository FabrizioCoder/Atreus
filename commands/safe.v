module commands

import json2
import render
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

// private tells only the user who clicked or ran the command: a new private answer, or a private
// followup when the interaction was already answered.
pub fn private(mut ctx veyfert.InteractionContext, text string) ! {
	opts := safe(content: text, ephemeral: true)
	ctx.write(opts) or { ctx.followup(opts)! }
}

// update edits the message of a clicked component, as the answer to the click.
pub fn update(mut ctx veyfert.InteractionContext, opts veyfert.MessageOptions) ! {
	ctx.update(safe(opts))!
}

struct AttachmentRef {
	id          int
	filename    string
	description string
}

struct PageEdit {
	components       []discord.Component
	attachments      []AttachmentRef
	allowed_mentions discord.AllowedMentions = no_mentions()
}

// replace_page edits the message with a new image. veyfert's edits cannot set `attachments`,
// and without it Discord keeps every old image next to the new one (10 at most), so this sends
// the edit itself and lists the only attachment to keep: the new one. veyfert#4.
fn replace_page(mut ctx veyfert.InteractionContext, edit PageEdit, img render.Image) ! {
	i := ctx.interaction
	ctx.client.rest.request(.patch, '/webhooks/${i.application_id}/${i.token}/messages/@original',
		body:  json2.encode(edit)
		files: [page_png(img)]
	)!
}
