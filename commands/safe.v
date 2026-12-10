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

// edit_reply edits the deferred answer of a click with mentions disabled.
pub fn edit_reply(mut ctx veyfert.InteractionContext, opts veyfert.MessageOptions) ! {
	ctx.edit_response(safe(opts))!
}

// followup sends another message after the interaction was answered, mentions disabled.
pub fn followup(mut ctx veyfert.InteractionContext, opts veyfert.MessageOptions) ! {
	ctx.followup(safe(opts))!
}

// post sends a message to a channel outside an interaction, mentions disabled, and returns it.
pub fn post(mut client veyfert.Client, channel discord.Snowflake, opts veyfert.MessageOptions) !discord.Message {
	return client.messages.write(channel, safe(opts))!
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

// MessageEdit is an edit of an interaction's message that also says which attachments stay.
struct MessageEdit {
	components       []discord.Component
	attachments      []AttachmentRef // the ones to keep; empty removes every image
	allowed_mentions discord.AllowedMentions = no_mentions()
}

// replace_message edits the message of a clicked component, with a new image or none.
// veyfert's edits cannot set `attachments`, and without it Discord keeps every old image next
// to the new one (10 at most), so this sends the edit itself. veyfert#4.
fn replace_message(mut ctx veyfert.InteractionContext, edit MessageEdit, file ?discord.File) ! {
	i := ctx.interaction
	ctx.client.rest.request(.patch, '/webhooks/${i.application_id}/${i.token}/messages/@original',
		body:  json2.encode(edit)
		files: if f := file { [f] } else { []discord.File{} }
	)!
}

// card_file is a rendered card as an attachment.
fn card_file(name string, img render.Image) discord.File {
	return discord.File{
		name:         name
		data:         img.png
		content_type: 'image/png'
	}
}
