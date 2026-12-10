module commands

import veyfert

// add_all adds every command to the bot and localizes them from the catalogs.
pub fn add_all(mut bot veyfert.Client, app &App) {
	bot.commands.add(About{
		app: app
	})
	bot.commands.localize(*langs())
}
