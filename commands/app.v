module commands

import i18n
import obs
import render
import riot
import staticdata
import store
import time
import veyfert

// App holds what every command needs. Commands keep a reference to it (`app &App`), so the
// dependencies travel with every copy veyfert makes of a command struct.
@[heap]
pub struct App {
pub:
	version   string
	website   string
	source    string = 'https://github.com/FabrizioCoder/Atreus'
	deadlines Deadlines
	// in_flight counts deferred commands still working; the bot drains it on shutdown (#61).
	in_flight &InFlight = new_in_flight()
	// limits are the cooldown scale, the per-server budget and the blocklists (#64).
	limits Limits
	// lane_check offers /lanecheck (LANE_CHECK); off until Riot audits it (docs/riot-policy.md).
	lane_check bool
pub mut:
	log       &obs.Logger
	metrics   &obs.Metrics
	kv        store.Kv        = store.new_memory_kv() // shared state: cooldowns, page controls
	accounts  store.Accounts  = store.new_memory_accounts()
	guilds    store.Guilds    = store.new_memory_guilds()
	snapshots store.Snapshots = store.new_memory_snapshots() // LP history (#49)
	feeds     store.Feeds     = store.new_memory_feeds()     // /alerts channels and their posts
	tracking  store.Tracking  = store.new_memory_tracking()  // /track: who each server follows (#42)
	matches   store.Matches   = store.new_memory_matches()   // tracked players' games (#47, #48)
	// statistics are Atreus' own aggregates (#55) for /tierlist, /build and the rest.
	statistics store.Stats = store.new_memory_stats()
	riot       ?&riot.Client
	renderer   ?&render.Renderer
	icons      ?&staticdata.Syncer // profile icons, fetched on first use
	pagers     map[string]PageFn   // commands with page controls, by name
	// tracking_quota is how many accounts one server may follow with /track (#52).
	tracking_quota int = 25
	// guild_name finds a server's name for cards that show it (/leaderboard); '' when unknown.
	guild_name ?GuildName
	rank_roles store.RankRoleStore = store.new_memory_rank_roles() // /rankroles setups (#46)
	role_api   ?RoleApi // Discord's role endpoints, for rank roles
}

// check_stores fails when a store was left in memory, the default for tests: the bot and the
// worker share their data, and an empty store of its own would only look like a server where
// nobody linked an account.
pub fn (a &App) check_stores() ! {
	mut left := []string{}
	if a.kv is store.MemoryKv {
		left << 'kv'
	}
	if a.accounts is store.MemoryAccounts {
		left << 'accounts'
	}
	if a.guilds is store.MemoryGuilds {
		left << 'guilds'
	}
	if a.snapshots is store.MemorySnapshots {
		left << 'snapshots'
	}
	if a.feeds is store.MemoryFeeds {
		left << 'feeds'
	}
	if a.tracking is store.MemoryTracking {
		left << 'tracking'
	}
	if a.matches is store.MemoryMatches {
		left << 'matches'
	}
	if a.statistics is store.MemoryStats {
		left << 'statistics'
	}
	if a.rank_roles is store.MemoryRankRoles {
		left << 'rank_roles'
	}
	if left.len > 0 {
		return error('stores not configured: ${left.join(', ')}')
	}
}

pub type GuildName = fn (guild_id u64) string

// NotConfigured: a dependency the command needs was not set up in this process.
struct NotConfigured {
	Error
	what string
}

fn (e NotConfigured) msg() string {
	return '${e.what} is not configured'
}

fn (a &App) riot_client() !&riot.Client {
	return a.riot or {
		return NotConfigured{
			what: 'the Riot client'
		}
	}
}

fn (a &App) card_renderer() !&render.Renderer {
	return a.renderer or {
		return NotConfigured{
			what: 'the renderer'
		}
	}
}

// profile_icon is the file of a profile icon, or '' when it cannot be fetched: cards draw a
// blank tile rather than fail.
fn (a &App) profile_icon(id int) string {
	mut icons := a.icons or { return '' }
	return icons.profile_icon(id) or {
		a.log.warn('profile icon unavailable', obs.err_fields(err))
		''
	}
}

// card_command is how a card names its command, as the reader's Discord shows it: '/perfil'.
fn card_command(name string, tr i18n.Translator) string {
	return '/' + tr.t('cmd.${name}.name', {})
}

const locale_ttl = 10 * time.minute

fn locale_key(user_id string) string {
	return 'atreus:locale:${user_id}'
}

// user_locale is the language the user chose with /language, cached in Kv; none when they
// follow the server.
fn (a &App) user_locale(user_id string) ?string {
	if user_id == '' {
		return none
	}
	mut kv := a.kv
	if got := kv.get(locale_key(user_id)) {
		if got.found {
			return if got.value == '' { none } else { got.value }
		}
	}
	mut accounts := a.accounts
	l := accounts.locale(user_id.u64()) or {
		a.log.warn('user locale unavailable', obs.err_fields(err))
		return none
	}
	kv.set(locale_key(user_id), l, locale_ttl) or {}
	return if l == '' { none } else { l }
}

// forget_locale drops the cached language after the user changes or deletes it.
fn (a &App) forget_locale(user_id string) {
	mut kv := a.kv
	kv.del(locale_key(user_id)) or {}
}

fn (a &App) guild_settings(guild_id ?string) ?store.GuildSettings {
	id := guild_id or { return none }
	mut guilds := a.guilds
	return guilds.settings(id.u64()) or {
		a.log.warn('guild settings unavailable', obs.err_fields(err))
		return none
	}
}

// translator picks the reply language: the user's saved preference, the guild's setting, the
// interaction's locale, then English (#11). A store outage falls back to the interaction.
pub fn (a &App) translator(i InteractionInfo) i18n.Translator {
	guild := if s := a.guild_settings(i.guild_id) {
		if s.locale == '' { none } else { s.locale }
	} else {
		?string(none)
	}
	return i18n.new(i18n.resolve(a.user_locale(i.user_id), guild, i.locale))
}

// InteractionInfo is what locale resolution and logging need from an interaction.
pub struct InteractionInfo {
pub:
	locale   ?string
	guild_id ?string
	user_id  string
}

pub fn info_of(ctx &veyfert.CommandContext) InteractionInfo {
	return info_of_interaction(ctx.InteractionContext)
}

pub fn info_of_interaction(ctx &veyfert.InteractionContext) InteractionInfo {
	i := ctx.interaction
	user := ctx.author()
	return InteractionInfo{
		locale:   i.locale
		guild_id: if g := i.guild_id { g.str() } else { none }
		user_id:  user.id.str()
	}
}
