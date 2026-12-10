module commands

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

// edit_post edits a message Atreus sent to a channel, mentions disabled, and returns it.
pub fn edit_post(mut client veyfert.Client, channel discord.Snowflake, message discord.Snowflake, opts veyfert.MessageOptions) !discord.Message {
	return client.messages.edit(channel, message, safe(opts))!
}

// update edits the message of a clicked component, as the answer to the click.
pub fn update(mut ctx veyfert.InteractionContext, opts veyfert.MessageOptions) ! {
	ctx.update(safe(opts))!
}

// replace_message edits the message of a clicked component (after defer_update): its
// components, and its image replaced by `file` or removed. `attachments: []` keeps none of the
// old images, so they do not pile up next to the new one.
fn replace_message(mut ctx veyfert.InteractionContext, components []discord.Component, file ?discord.File) ! {
	edit_reply(mut ctx, veyfert.MessageOptions{
		components:  components
		attachments: []discord.AttachmentRef{}
		files:       if f := file { [f] } else { []discord.File{} }
	})!
}

// card_file is a rendered card as an attachment, with its alt text.
fn card_file(name string, img render.Image, alt string) discord.File {
	return discord.File{
		name:         name
		data:         img.png
		content_type: 'image/png'
		description:  alt
	}
}
