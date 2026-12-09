module commands

import veyfert

// add_all adds every command to the bot and localizes them from the catalogs.
pub fn add_all(mut bot veyfert.Client, app &App) {
	install_defaults(mut bot, app)
	bot.commands.add(About{
		app: app
	})
	bot.components.add(Pager{
		app: app
	})
	bot.commands.localize(*langs())
}
