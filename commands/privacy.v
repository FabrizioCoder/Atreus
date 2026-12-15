module commands

import i18n
import json2
import store
import veyfert
import veyfert.discord

// /privacy says what Atreus keeps about the user and deletes all of it on request (#28).

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'privacy', description: 'What Atreus stores about you, and deleting it')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('privacy')]
pub struct Privacy {
	app &App
}

// PrivacyChoices are what the user agreed to.
struct PrivacyChoices {
	accounts int
	h2h      bool
	duo      bool
}

fn (a &App) privacy_choices(user u64) !PrivacyChoices {
	mut accounts := a.accounts
	return PrivacyChoices{
		accounts: accounts.accounts(user)!.len
		h2h:      accounts.head_to_head(user)!
		duo:      accounts.duo_visible(user)!
	}
}

fn privacy_components(user u64, c PrivacyChoices, tr i18n.Translator) []discord.Component {
	return [
		discord.text_display(tr.t('privacy.body', {
			'accounts':  tr.int(c.accounts)
			'snapshots': tr.int(store.retention_snapshots_days)
			'matches':   tr.int(store.retention_matches_days)
		})),
		discord.text_display(tr.t(if c.h2h { 'privacy.h2h_on' } else { 'privacy.h2h_off' }, {})),
		discord.text_display(tr.t(if c.duo { 'privacy.duo_on' } else { 'privacy.duo_off' }, {})),
		discord.action_row(discord.button(
			label:     tr.t(if c.h2h { 'privacy.h2h_stop' } else { 'privacy.h2h_allow' }, {})
			custom_id: 'pv:${if c.h2h { 'h0' } else { 'h1' }}:${user}'
		), discord.button(
			label:     tr.t(if c.duo { 'privacy.duo_stop' } else { 'privacy.duo_allow' }, {})
			custom_id: 'pv:${if c.duo { 'u0' } else { 'u1' }}:${user}'
		), discord.button(
			style:     .danger
			label:     tr.t('privacy.delete', {})
			custom_id: 'pv:d:${user}'
		)),
	]
}

fn (p Privacy) run(mut ctx veyfert.CommandContext) ! {
	info := info_of(ctx)
	tr := p.app.translator(info)
	user := info.user_id.u64()
	reply(mut ctx,
		components: privacy_components(user, p.app.privacy_choices(user)!, tr)
		ephemeral:  true
	)!
}

// PrivacyButtons asks once more, then deletes.
@[veyfert.CustomIdPrefix('pv:')]
pub struct PrivacyButtons {
	app &App
}

pub fn (h PrivacyButtons) run(mut ctx veyfert.ComponentContext) ! {
	app := h.app
	info := info_of_interaction(ctx.InteractionContext)
	tr := app.translator(info)
	parts := ctx.custom_id.split(':')
	if parts.len != 3 {
		return
	}
	user := info.user_id.u64()
	if parts[2].u64() != user {
		private(mut ctx.InteractionContext, tr.t('link.not_yours', {}))!
		return
	}
	match parts[1] {
		'd' {
			update(mut ctx.InteractionContext,
				components: [
					discord.text_display(tr.t('privacy.confirm', {})),
					discord.action_row(discord.button(
						style:     .danger
						label:     tr.t('privacy.confirm_button', {})
						custom_id: 'pv:y:${user}'
					), discord.button(
						label:     tr.t('privacy.keep', {})
						custom_id: 'pv:k:${user}'
					)),
				]
			)!
		}
		// Head-to-head (#39) and /duo suggestions (#78): 1 turns it on, 0 off; the panel redraws.
		'h1', 'h0', 'u1', 'u0' {
			mut accounts := app.accounts
			on := parts[1].ends_with('1')
			if parts[1].starts_with('h') {
				accounts.set_head_to_head(user, on)!
			} else {
				accounts.set_duo_visible(user, on)!
			}
			update(mut ctx.InteractionContext,
				components: privacy_components(user, app.privacy_choices(user)!, tr)
			)!
		}
		'k' {
			update(mut ctx.InteractionContext,
				components: [
					discord.text_display(tr.t('privacy.kept', {})),
				]
			)!
		}
		'y' {
			n := app.forget_user(info.user_id)!
			// The data is gone, the language preference too: answer in the interaction's.
			after := app.translator(info)
			update(mut ctx.InteractionContext,
				components: [
					discord.text_display(after.p('privacy.deleted', n, {})),
				]
			)!
		}
		else {}
	}
}

// forget_user deletes everything about a user: accounts and what derives from them, the
// challenge, the language, and their entries in the shared caches. It returns how many accounts
// were removed.
pub fn (a &App) forget_user(user_id string) !int {
	user := user_id.u64()
	mut accounts := a.accounts
	mine := accounts.accounts(user)!
	n := accounts.forget(user)!
	for acc in mine {
		a.forget_player_cache(acc)
	}
	a.forget_locale(user_id)
	mut kv := a.kv
	kv.del(last_link_key(user)) or {}
	a.log.info('user data deleted', {
		'accounts': json2.Any(n)
	})
	return n
}
