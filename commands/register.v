module commands

import time
import veyfert

// add_all adds every command to the bot and localizes them from the catalogs.
pub fn add_all(mut bot veyfert.Client, app &App) {
	install_defaults(mut bot, app)
	bot.commands.add(About{
		app: app
	})
	bot.commands.add(Link{
		app: app
		cd:  cooldown(app, 5, 10 * time.minute)
	})
	bot.commands.add(AccountsCommand{
		app: app
	})
	bot.commands.add(Unlink{
		app: app
	})
	bot.commands.add(Language{
		app: app
	})
	bot.commands.add(Settings{
		app: app
	})
	bot.commands.add(Privacy{
		app: app
	})
	bot.components.add(Pager{
		app: app
	})
	bot.components.add(LinkButtons{
		app: app
	})
	bot.components.add(AccountsSelect{
		app: app
	})
	bot.components.add(PrivacyButtons{
		app: app
	})
	bot.commands.localize(*langs())
}
