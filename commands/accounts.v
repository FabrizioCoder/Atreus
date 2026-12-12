module commands

import i18n
import input
import riot
import store
import veyfert
import veyfert.discord

// Several Riot accounts per user, across regions, with a primary one (#26).

// Target is the account a command is about.
pub struct Target {
pub:
	platform  riot.Platform
	game_name string
	tag_line  string
	puuid     string // known when it is a linked account; '' means look it up
}

// target_of picks the account a command is about: the Riot ID typed (in the region chosen, the
// one it is linked in, or the server's default), or else the user's primary account.
pub fn (a &App) target_of(typed ?string, r ?Region, info InteractionInfo) !Target {
	mut accounts := a.accounts
	mine := accounts.accounts(info.user_id.u64())!
	raw := typed or {
		if mine.len == 0 {
			return UserError{
				key: 'account.none'
			}
		}
		primary := mine[0]
		return Target{
			platform:  region_of(primary.platform) or { riot.Platform.na1 }
			game_name: primary.game_name
			tag_line:  primary.tag_line
			puuid:     primary.puuid
		}
	}
	id := input.parse_riot_id(raw)!
	for acc in mine {
		if input.RiotId{acc.game_name, acc.tag_line}.key() == id.key() && r == none {
			return Target{
				platform:  region_of(acc.platform) or { riot.Platform.na1 }
				game_name: acc.game_name
				tag_line:  acc.tag_line
				puuid:     acc.puuid
			}
		}
	}
	p := a.region_for(r, info) or {
		return UserError{
			key: 'link.region_needed'
		}
	}
	return Target{
		platform:  p
		game_name: id.game_name
		tag_line:  id.tag_line
	}
}

fn account_line(i int, acc store.LinkedAccount, tr i18n.Translator) string {
	region := (region_of(acc.platform) or { riot.Platform.na1 }).short()
	mut line := '${i + 1}. **${shown_id(acc.game_name, acc.tag_line)}** · ${region}'
	if acc.is_primary {
		line += ' · ' + tr.t('accounts.primary', {})
	}
	return line
}

// accounts_components lists the accounts, with a select to change the primary one.
fn accounts_components(user u64, mine []store.LinkedAccount, tr i18n.Translator) []discord.Component {
	if mine.len == 0 {
		return [discord.text_display(tr.t('account.none', {}))]
	}
	mut lines := [tr.t('accounts.title', {
		'count': tr.int(mine.len)
		'max':   tr.int(store.max_accounts)
	})]
	for i, acc in mine {
		lines << account_line(i, acc, tr)
	}
	lines << '-# ' + tr.t('accounts.hint', {})
	mut out := [discord.text_display(lines.join('\n'))]
	if mine.len > 1 {
		out << discord.action_row(discord.string_select(
			custom_id:   'ac:p:${user}'
			placeholder: tr.t('accounts.choose_primary', {})
			options:     mine.map(discord.SelectOption{
				label:       '${it.game_name}#${it.tag_line}'
				value:       it.puuid
				description: (region_of(it.platform) or { riot.Platform.na1 }).short()
				default:     it.is_primary
			})
		))
	}
	return out
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'accounts', description: 'Your linked Riot accounts and the primary one')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('accounts')]
pub struct AccountsCommand {
	app &App
}

fn (c AccountsCommand) run(mut ctx veyfert.CommandContext) ! {
	info := info_of(ctx)
	tr := c.app.translator(info)
	user := info.user_id.u64()
	mut accounts := c.app.accounts
	mine := accounts.accounts(user)!
	reply(mut ctx, components: accounts_components(user, mine, tr), ephemeral: true)!
}

// AccountsSelect changes the primary account from /accounts.
@[veyfert.CustomIdPrefix('ac:')]
pub struct AccountsSelect {
	app &App
}

pub fn (h AccountsSelect) run(mut ctx veyfert.ComponentContext) ! {
	app := h.app
	tr := app.translator(info_of_interaction(ctx.InteractionContext))
	owner_id := ctx.custom_id.all_after_last(':').u64()
	user := ctx.author().id.str().u64()
	if user != owner_id || ctx.values.len == 0 {
		private(mut ctx.InteractionContext, tr.t('link.not_yours', {}))!
		return
	}
	mut accounts := app.accounts
	accounts.set_primary(user, ctx.values[0])!
	update(mut ctx.InteractionContext,
		components: accounts_components(user, accounts.accounts(user)!,
			tr)
	)!
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'unlink', description: 'Unlink one of your Riot accounts')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('unlink')]
pub struct Unlink {
	app &App
mut:
	riot_id string @[veyfert.Autocomplete; veyfert.Desc: 'The account to unlink'; veyfert.MaxLength: 64]
}

fn (u Unlink) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	mut accounts := u.app.accounts
	typed := ctx.value.to_lower()
	mine := accounts.accounts(ctx.author().id.str().u64()) or { []store.LinkedAccount{} }
	ctx.respond(mine.filter(it.riot_id().to_lower().contains(typed)).map(veyfert.Choice{
		name:  it.riot_id()
		value: it.riot_id()
	}))!
}

fn (u Unlink) run(mut ctx veyfert.CommandContext) ! {
	app := u.app
	info := info_of(ctx)
	tr := app.translator(info)
	user := info.user_id.u64()
	id := input.parse_riot_id(u.riot_id)!
	mut accounts := app.accounts
	mine := accounts.accounts(user)!
	found := mine.filter(input.RiotId{it.game_name, it.tag_line}.key() == id.key())
	if found.len == 0 {
		return UserError{
			key:  'unlink.none'
			args: {
				'riot_id': input.escape_markdown(id.str())
			}
		}
	}
	acc := found[0]
	accounts.unlink(user, acc.puuid)!
	app.forget_player_cache(acc)
	mut text := tr.t('unlink.done', {
		'riot_id': shown_id(acc.game_name, acc.tag_line)
	})
	left := accounts.accounts(user)!
	if acc.is_primary && left.len > 0 {
		text += '\n' + tr.t('unlink.new_primary', {
			'riot_id': shown_id(left[0].game_name, left[0].tag_line)
		})
	}
	reply(mut ctx, content: text, ephemeral: true)!
}

// forget_player_cache drops what the Riot cache holds about an account the user removed.
fn (a &App) forget_player_cache(acc store.LinkedAccount) {
	mut rc := a.riot or { return }
	p := region_of(acc.platform) or { return }
	rc.forget_player(p, acc.puuid, acc.game_name, acc.tag_line)
}
