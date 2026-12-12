module commands

import veyfert

// LanguageChoice is a reply language; `auto` follows the server, then Discord (#11).
pub enum LanguageChoice {
	auto  @[veyfert.Label: 'Automatic']
	en    @[veyfert.Label: 'English']
	es    @[veyfert.Label: 'Español']
}

fn (l LanguageChoice) saved() string {
	return if l == .auto { '' } else { l.str() }
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'language', description: 'The language Atreus answers you in')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('language')]
pub struct Language {
	app &App
mut:
	language LanguageChoice @[veyfert.Desc: 'Automatic follows the server, then your Discord language']
}

fn (l Language) run(mut ctx veyfert.CommandContext) ! {
	app := l.app
	info := info_of(ctx)
	mut accounts := app.accounts
	accounts.set_locale(info.user_id.u64(), l.language.saved())!
	app.forget_locale(info.user_id)
	// Answer in the language just chosen.
	tr := app.translator(info)
	key := if l.language == .auto { 'language.auto' } else { 'language.saved' }
	reply(mut ctx, content: tr.t(key, {}), ephemeral: true)!
}
