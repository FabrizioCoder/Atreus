module commands

import i18n
import json2
import obs
import render
import riot
import store
import time
import tracking
import veyfert
import veyfert.discord

// Rank roles (#46): one role per tier, created by Atreus in the tier's color, given to members
// by the rank of their primary linked account in one queue. Members get theirs when a tracked
// game changes it, when /rankroles is set up (every tracked, linked member), and when they run
// /rankroles themselves. Discord allows 250 roles per server; Atreus needs Manage Roles.

pub const discord_role_limit = 250

const rank_tiers = ['IRON', 'BRONZE', 'SILVER', 'GOLD', 'PLATINUM', 'EMERALD', 'DIAMOND', 'MASTER',
	'GRANDMASTER', 'CHALLENGER']

// RoleApi is the part of Discord's API rank roles use; DiscordOutbox in production.
pub interface RoleApi {
	// role_ids lists the server's roles.
mut:
	role_ids(guild u64) ![]u64
	create_role(guild u64, name string, color int) !u64
	delete_role(guild u64, role u64) !
	// member_roles is a member's roles; Unreachable when they left the server.
	member_roles(guild u64, user u64) ![]u64
	add_member_role(guild u64, user u64, role u64) !
	remove_member_role(guild u64, user u64, role u64) !
}

struct RoleBrief {
	id string
}

struct MemberBrief {
	roles []string
}

struct NewRole {
	name        string
	color       int
	permissions string = '0'
	hoist       bool
	mentionable bool
}

pub fn (mut o DiscordOutbox) role_ids(guild u64) ![]u64 {
	body := o.client.rest.request(.get, '/guilds/${guild}/roles') or { return outbox_error(err) }
	return json2.decode[[]RoleBrief](body)!.map(it.id.u64())
}

pub fn (mut o DiscordOutbox) create_role(guild u64, name string, color int) !u64 {
	body := o.client.rest.request(.post, '/guilds/${guild}/roles',
		body:   json2.encode(NewRole{
			name:  name
			color: color
		})
		reason: 'Atreus rank roles'
	) or { return outbox_error(err) }
	return json2.decode[RoleBrief](body)!.id.u64()
}

pub fn (mut o DiscordOutbox) delete_role(guild u64, role u64) ! {
	o.client.rest.request(.delete, '/guilds/${guild}/roles/${role}',
		reason: 'Atreus rank roles off'
	) or {
		return outbox_error(err)
	}
}

pub fn (mut o DiscordOutbox) member_roles(guild u64, user u64) ![]u64 {
	body := o.client.rest.request(.get, '/guilds/${guild}/members/${user}') or {
		return outbox_error(err)
	}
	return json2.decode[MemberBrief](body)!.roles.map(it.u64())
}

pub fn (mut o DiscordOutbox) add_member_role(guild u64, user u64, role u64) ! {
	o.client.rest.request(.put, '/guilds/${guild}/members/${user}/roles/${role}',
		reason: 'Atreus rank roles'
	) or { return outbox_error(err) }
}

pub fn (mut o DiscordOutbox) remove_member_role(guild u64, user u64, role u64) ! {
	o.client.rest.request(.delete, '/guilds/${guild}/members/${user}/roles/${role}',
		reason: 'Atreus rank roles'
	) or { return outbox_error(err) }
}

fn tier_index(tier string) int {
	return rank_tiers.index(tier.to_upper())
}

// role_for is the role a tier earns in a setup; 0 below its lowest tier or unranked.
fn role_for(cfg store.RankRoles, tier string) u64 {
	i := tier_index(tier)
	if i < 0 || i < tier_index(cfg.min_tier) {
		return 0
	}
	return cfg.roles[tier.to_upper()] or { 0 }
}

// set_rank_role gives a member the role of `tier` and takes the other rank roles away. It
// reads the member once and changes only what differs. It returns the tier role's ID, 0 when
// none applies.
fn (a &App) set_rank_role(cfg store.RankRoles, user u64, tier string) !u64 {
	mut api := a.role_api or {
		return NotConfigured{
			what: 'the role API'
		}
	}
	want := role_for(cfg, tier)
	has := api.member_roles(cfg.guild_id, user)!
	for _, id in cfg.roles {
		if id != want && id in has {
			api.remove_member_role(cfg.guild_id, user, id)!
		}
	}
	if want != 0 && want !in has {
		api.add_member_role(cfg.guild_id, user, want)!
	}
	return want
}

// sync_rank_role updates the rank role of the member who owns a tracked account, after one of
// its games. Only the owner's primary account counts. It returns the tier's name when the
// member has its role, for the rank-up card; '' otherwise.
pub fn (a &App) sync_rank_role(n tracking.Notice) !string {
	if n.queue == '' || n.after.tier == '' {
		return ''
	}
	mut roles := a.rank_roles
	cfg, on := roles.rank_roles(n.guild_id)!
	if !on || cfg.queue != n.queue {
		return ''
	}
	mut accounts := a.accounts
	owner := accounts.owner(n.puuid)!
	if owner == 0 || !accounts.accounts(owner)!.any(it.puuid == n.puuid && it.is_primary) {
		return ''
	}
	role := a.set_rank_role(cfg, owner, n.after.tier) or {
		if err is Unreachable {
			// Gone from the server, or Atreus lost Manage Roles: nothing to do until they fix it.
			a.log.warn('rank role not set', {
				'guild':  json2.Any(n.guild_id.str())
				'reason': json2.Any(err.msg())
			})
			return ''
		}
		return err
	}
	if role == 0 {
		return ''
	}
	return a.guild_translator(n.guild_id).t('tier.${n.after.tier.to_upper()}', {})
}

pub enum RoleTier {
	iron         @[veyfert.Label: 'Iron']
	bronze       @[veyfert.Label: 'Bronze']
	silver       @[veyfert.Label: 'Silver']
	gold         @[veyfert.Label: 'Gold']
	platinum     @[veyfert.Label: 'Platinum']
	emerald      @[veyfert.Label: 'Emerald']
	diamond      @[veyfert.Label: 'Diamond']
	master       @[veyfert.Label: 'Master']
	grandmaster  @[veyfert.Label: 'Grandmaster']
	challenger   @[veyfert.Label: 'Challenger']
}

@[veyfert.Contexts('guild')]
@[veyfert.Declare(name: 'rankroles', description: 'Roles by rank: set them up, or get yours')]
@[veyfert.Integrations('guild_install')]
@[veyfert.Locale('rankroles')]
pub struct RankRolesCommand {
	app &App
mut:
	queue ?BoardQueue @[veyfert.Desc: 'Set up or change: the queue the roles follow']
	from  ?RoleTier   @[veyfert.Desc: 'The lowest tier with a role; Iron when left out']
	off   ?bool       @[veyfert.Desc: 'Turn rank roles off and delete their roles']
}

fn (c RankRolesCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	guild_id := (info.guild_id or {
		return UserError{
			key: 'error.guild_only'
		}
	}).u64()
	user := info.user_id.u64()
	setup := c.queue != none || c.from != none || (c.off or { false })
	if setup {
		if !can_manage(ctx.InteractionContext) {
			tr := app.translator(info)
			return UserError{
				key:  'error.missing_permissions'
				args: {
					'permissions': permission_names(tr, discord.Permissions.manage_guild)
				}
			}
		}
		bot := discord.Permissions.parse(ctx.interaction.app_permissions or { '0' })
		if !bot.has(.administrator) && !bot.has(.manage_roles) {
			return UserError{
				key: 'rankroles.no_permission'
			}
		}
	}
	queue := c.queue
	from := c.from
	off := c.off or { false }
	app.deferred(mut ctx, 'rankroles', true, fn [app, guild_id, user, setup, queue, from, off] (tr i18n.Translator) !veyfert.MessageOptions {
		text := if off {
			app.rank_roles_off(guild_id, tr)!
		} else if setup {
			app.rank_roles_setup(guild_id, user, queue, from, tr)!
		} else {
			app.rank_roles_mine(guild_id, user, tr)!
		}
		return veyfert.MessageOptions{
			content: text
		}
	})!
}

fn role_color(tier string) int {
	return int(render.tier_color(tier).trim_left('#').parse_int(16, 32) or { 0 })
}

// rank_roles_setup creates the missing tier roles, deletes the ones below the lowest tier, and
// gives every tracked, linked member theirs.
fn (a &App) rank_roles_setup(guild_id u64, user u64, queue ?BoardQueue, from ?RoleTier, tr i18n.Translator) !string {
	mut api := a.role_api or {
		return NotConfigured{
			what: 'the role API'
		}
	}
	mut store_ := a.rank_roles
	old, had := store_.rank_roles(guild_id)!
	q := if picked := queue {
		picked.queue_type()
	} else if had {
		old.queue
	} else {
		riot.queue_solo
	}
	min_tier := if t := from {
		t.str().to_upper()
	} else if had {
		old.min_tier
	} else {
		'IRON'
	}
	existing := api.role_ids(guild_id)!
	mut roles := map[string]u64{}
	mut stale := []u64{}
	for tier, id in old.roles {
		if tier_index(tier) < tier_index(min_tier) {
			stale << id
		} else if id in existing {
			roles[tier] = id
		}
	}
	wanted := rank_tiers[tier_index(min_tier)..].filter(it !in roles)
	if existing.len - stale.len + wanted.len > discord_role_limit {
		return UserError{
			key:  'rankroles.limit'
			args: {
				'needed': wanted.len.str()
				'free':   (discord_role_limit - existing.len + stale.len).str()
			}
		}
	}
	for id in stale {
		api.delete_role(guild_id, id) or {}
	}
	// Highest first: Discord puts each new role at the bottom, so Iron ends lowest.
	for tier in wanted.reverse() {
		roles[tier] = api.create_role(guild_id, tr.t('tier.${tier}', {}), role_color(tier))!
	}
	cfg := store.RankRoles{
		guild_id:   guild_id
		queue:      q
		min_tier:   min_tier
		roles:      roles
		created_by: user
	}
	store_.save_rank_roles(cfg)!
	updated := a.sync_tracked_members(cfg)
	return tr.t('rankroles.saved', {
		'queue':   tr.t(rank_queue_key(q), {})
		'from':    tr.t('tier.${min_tier}', {})
		'created': wanted.len.str()
		'members': updated.str()
	})
}

// sync_tracked_members gives every member who owns an account the server tracks the role of
// its latest standing, and says how many now have a rank role. Riot says the rank of an account
// followed so recently that tracking has not recorded it.
fn (a &App) sync_tracked_members(cfg store.RankRoles) int {
	mut tracked := a.tracking
	mut accounts := a.accounts
	mut snapshots := a.snapshots
	subs := tracked.guild_subscriptions(cfg.guild_id) or { return 0 }
	mut seen := map[u64]bool{}
	mut given := 0
	for sub in subs {
		owner := accounts.owner(sub.puuid) or { continue }
		if owner == 0 || owner in seen {
			continue
		}
		seen[owner] = true
		primary := accounts.accounts(owner) or { continue }.filter(it.is_primary)
		if primary.len == 0 || primary[0].puuid != sub.puuid {
			continue
		}
		snap, found := snapshots.latest_before(sub.puuid, cfg.queue, time.now().add(time.second)) or {
			continue
		}
		tier := if found {
			snap.tier
		} else {
			entry := a.riot_rank(primary[0].platform, sub.puuid, cfg.queue) or {
				a.log.warn('rank role: rank unavailable', obs.err_fields(err))
				continue
			}
			entry.tier
		}
		role := a.set_rank_role(cfg, owner, tier) or {
			a.log.warn('rank role not set', {
				'guild':  json2.Any(cfg.guild_id.str())
				'reason': json2.Any(err.msg())
			})
			continue
		}
		if role != 0 {
			given++
		}
	}
	return given
}

// rank_roles_mine shows the setup and gives the member who ran it their role now, from Riot.
fn (a &App) rank_roles_mine(guild_id u64, user u64, tr i18n.Translator) !string {
	mut store_ := a.rank_roles
	cfg, on := store_.rank_roles(guild_id)!
	if !on {
		return tr.t('rankroles.off_now', {})
	}
	head := tr.t('rankroles.status', {
		'queue': tr.t(rank_queue_key(cfg.queue), {})
		'from':  tr.t('tier.${cfg.min_tier}', {})
	})
	mut accounts := a.accounts
	primary := accounts.accounts(user)!.filter(it.is_primary)
	if primary.len == 0 {
		return head + '\n' + tr.t('rankroles.link_first', {})
	}
	acc := primary[0]
	tier := a.riot_rank(acc.platform, acc.puuid, cfg.queue)!.tier
	role := a.set_rank_role(cfg, user, tier) or {
		if err is Unreachable {
			return head + '\n' + tr.t('rankroles.cannot', {})
		}
		return err
	}
	return head + '\n' + if role == 0 {
		tr.t('rankroles.mine_none', {})
	} else {
		tr.t('rankroles.mine', {
			'role': '<@&${role}>'
		})
	}
}

// rank_roles_off deletes the roles Atreus created and forgets the setup.
fn (a &App) rank_roles_off(guild_id u64, tr i18n.Translator) !string {
	mut store_ := a.rank_roles
	cfg, on := store_.rank_roles(guild_id)!
	if !on {
		return tr.t('rankroles.off_now', {})
	}
	mut api := a.role_api or {
		return NotConfigured{
			what: 'the role API'
		}
	}
	for _, id in cfg.roles {
		api.delete_role(guild_id, id) or {}
	}
	store_.remove_rank_roles(guild_id)!
	return tr.t('rankroles.removed', {})
}
