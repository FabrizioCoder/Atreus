module commands

import veyfert

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'about', description: 'What Atreus is, and the legal notice')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('about')]
pub struct About {
	app &App
}

fn (a About) run(mut ctx veyfert.CommandContext) ! {
	tr := a.app.translator(info_of(ctx))
	lines := [
		'**${tr.t('about.title', {})}** · ${tr.t('about.version', {
			'version': a.app.version
		})}',
		tr.t('about.body', {}),
		tr.t('about.links', {
			'website': a.app.website
			'source':  a.app.source
		}),
		'-# ${tr.t('legal.disclaimer', {})}',
	]
	reply(mut ctx, content: lines.join('\n'), ephemeral: true)!
}
