module commands

import i18n
import time
import veyfert

// add_all adds every command to the bot and localizes them from the catalogs.
pub fn add_all(mut bot veyfert.Client, app &App) {
	install_defaults(mut bot, app)
	bot.commands.use(AbuseGuard{
		app: app
	})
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
	bot.commands.add(Profile{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(Rank{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(History{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(MatchCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(MasteryCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(LastPlayedCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(CompareCommand{
		app: app
		cd:  cooldown(app, 3, time.minute)
	})
	bot.commands.add(LiveCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(TrackCommand{
		app: app
	})
	bot.commands.add(Leaderboard{
		app: app
		cd:  cooldown(app, 3, time.minute)
	})
	bot.commands.add(Duo{
		app: app
		cd:  cooldown(app, 3, time.minute)
	})
	bot.commands.add(ScoutCommand{
		app: app
		cd:  cooldown(app, 2, time.minute)
	})
	bot.commands.add(TeamsCommand{
		app: app
		cd:  cooldown(app, 2, time.minute)
	})
	bot.commands.add(TierlistCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(BestCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(BansCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(BuildCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(CountersCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(SynergiesCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	// Lane Check stays off until Riot has audited it (docs/riot-policy.md).
	if app.lane_check {
		bot.commands.add(LaneCheckCommand{
			app: app
		})
	}
	bot.commands.add(GraphCommand{
		app: app
		lp:  GraphLp{
			app: app
			cd:  cooldown(app, 5, time.minute)
		}
	})
	bot.commands.add(RankRolesCommand{
		app: app
	})
	bot.commands.add(ChampionCommand{
		app: app
	})
	bot.commands.add(AbilitiesCommand{
		app: app
	})
	bot.commands.add(ItemCommand{
		app: app
	})
	bot.commands.add(RuneCommand{
		app: app
	})
	bot.commands.add(RotationCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(StatusCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(PatchnotesCommand{
		app: app
		cd:  cooldown(app, 5, time.minute)
	})
	bot.commands.add(Alerts{
		app: app
	})
	bot.commands.add(Bravery{
		app: app
		cd:  cooldown(app, 10, time.minute)
	})
	// Setup runs once, before the bot serves anything, so registering the page renderers on
	// the shared App here races with nothing.
	register_pagers(app)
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
	bot.components.add(AlertPages{
		app: app
	})
	bot.commands.localize(*langs())
}

// register_pagers records how each paged command renders its pages, so the controls under a
// card (and tools that render cards, like tools/card_preview) can draw any page.
pub fn register_pagers(app &App) {
	mut pagers := unsafe { app }
	pagers.paged('profile', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.profile_page(args, page, fresh, tr)
	})
	pagers.paged('rank', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.rank_page(args, page, fresh, tr)
	})
	pagers.paged('leaderboard', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.leaderboard_page(args, page, fresh, tr)
	})
	pagers.paged('duo', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.duo_page(args, page, fresh, tr)
	})
	pagers.paged('scout', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.scout_page(args, page, fresh, tr)
	})
	pagers.paged('teams', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.teams_page(args, page, fresh, tr)
	})
	pagers.paged('tierlist', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.tierlist_page(args, page, fresh, tr)
	})
	pagers.paged('best', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.best_page(args, page, fresh, tr)
	})
	pagers.paged('bans', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.bans_page(args, page, fresh, tr)
	})
	pagers.paged('build', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.build_page(args, page, fresh, tr)
	})
	pagers.paged('counters', fn [app] (args string, _ int, _ bool, tr i18n.Translator) !Page {
		return app.pairs_page('counters', args, tr)
	})
	pagers.paged('synergies', fn [app] (args string, _ int, _ bool, tr i18n.Translator) !Page {
		return app.pairs_page('synergies', args, tr)
	})
	pagers.paged('graph', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.graph_page(args, page, fresh, tr)
	})
	pagers.paged('history', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.history_page(args, page, fresh, tr)
	})
	pagers.paged('match', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.match_page(args, page, fresh, tr)
	})
	pagers.paged('mastery', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.mastery_page(args, page, fresh, tr)
	})
	pagers.paged('compare', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.compare_page(args, page, fresh, tr)
	})
	pagers.paged('live', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.live_page(args, page, fresh, tr)
	})
	pagers.paged('lastplayed', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.lastplayed_page(args, page, fresh, tr)
	})
	pagers.paged('champion', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.champion_page(args, page, fresh, tr)
	})
	pagers.paged('abilities', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.abilities_page(args, page, fresh, tr)
	})
	pagers.paged('item', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.item_page(args, page, fresh, tr)
	})
	pagers.paged('rune', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.rune_page(args, page, fresh, tr)
	})
	pagers.paged('rotation', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.rotation_page(args, page, fresh, tr)
	})
	pagers.paged('status', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.status_page(args, page, fresh, tr)
	})
	pagers.paged('patchnotes', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.patchnotes_page(args, page, fresh, tr)
	})
	pagers.paged('ultimatebravery', fn [app] (args string, page int, fresh bool, tr i18n.Translator) !Page {
		return app.bravery_page(args, page, fresh, tr)
	})
}
