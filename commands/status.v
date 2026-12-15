module commands

import i18n
import json2
import render
import riot
import time
import veyfert

// /status (#38): Riot's incidents and maintenance for a region, with the other servers as chips
// so one image answers "is it just me?". Channel alerts (/alerts) post the same card once per
// incident and edit it as Riot updates it.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'status', description: 'Riot incidents and maintenance for a region')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('status')]
pub struct StatusCommand {
	app &App
mut:
	region ?Region @[veyfert.Desc: 'The server; the server default when left out']
	cd     Cooldown
}

struct StatusArgs {
	platform string
}

// The servers shown as chips, most played first; the card's own region is left out.
const status_others = [riot.Platform.na1, .euw1, .la1, .la2, .br1, .kr, .oc1, .eun1, .jp1]

fn (c StatusCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	caller := info.user_id
	platform := app.region_for(c.region, info) or { riot.Platform.na1 }
	app.deferred(mut ctx, 'status', false, fn [app, caller, platform] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(StatusArgs{
			platform: platform.str()
		})
		return app.page_message('status', args, caller, 0, app.status_page(args, 0, false,
			tr)!, tr)!
	})!
}

fn (a &App) status_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[StatusArgs](raw)!
	platform := riot.parse_platform(args.platform) or { riot.Platform.na1 }
	mut rc := a.riot_client()!
	st := rc.status(platform)!
	card := a.status_card(platform, st, time.utc(), tr)
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     tr.t('status.alt', {
			'region': platform.short()
			'rows':   card.rows.map('${it.name}: ${it.label.to_lower()}').join('; ')
		})
		summary: tr.t('status.summary', {
			'region': platform.short()
			'state':  status_headline(st, tr)
		})
		labels:  [tr.t('status.tab', {})]
		refresh: tr.t('status.refresh', {})
	}
}

// status_card builds the card of `st`, asking Riot for the other servers' state; a server that
// does not answer shows as unknown.
fn (a &App) status_card(platform riot.Platform, st riot.PlatformStatus, now time.Time, tr i18n.Translator) render.StatusCard {
	mut others := []render.StatusChip{}
	if mut rc := a.riot_client() {
		for p in status_others {
			if p == platform || others.len == 6 {
				continue
			}
			others << render.StatusChip{
				name:  p.short()
				state: if o := rc.status(p) { status_state(o) } else { .unknown }
			}
		}
	}
	return render.StatusCard{
		command:      card_command('status', tr)
		meta:         tr.t('status.meta', {
			'time': now.hhmm()
		})
		trace:        tr.t('status.trace', {})
		title:        tr.t('status.title', {
			'region': platform.short()
		})
		rows:         status_rows(st, riot_locale(tr), now, tr)
		others_label: tr.t('status.others', {})
		others:       others
	}
}

// status_state sums up a server for its chip: any incident, then maintenance under way.
fn status_state(st riot.PlatformStatus) render.StatusState {
	if st.incidents.len > 0 {
		return .incident
	}
	if st.maintenances.any(it.maintenance_status == 'in_progress') {
		return .maintenance
	}
	return .operational
}

fn severity_rank(s string) int {
	return match s {
		'critical' { 0 }
		'warning' { 1 }
		else { 2 }
	}
}

// status_entries are what the card lists: incidents, worst and newest first, then maintenance
// that is not over.
fn status_entries(st riot.PlatformStatus) []riot.StatusEntry {
	mut incidents := st.incidents.clone()
	incidents.sort_with_compare(fn (a &riot.StatusEntry, b &riot.StatusEntry) int {
		ra, rb := severity_rank(a.incident_severity), severity_rank(b.incident_severity)
		if ra != rb {
			return ra - rb
		}
		return if a.created_at > b.created_at {
			-1
		} else if a.created_at < b.created_at {
			1
		} else {
			0
		}
	})
	mut out := incidents.clone()
	out << st.maintenances.filter(it.maintenance_status != 'complete')
	return out
}

// latest_update is the newest published update of an entry.
fn latest_update(e riot.StatusEntry) ?riot.StatusUpdate {
	mut best := ?riot.StatusUpdate(none)
	for u in e.updates {
		if !u.publish && e.updates.len > 1 {
			continue
		}
		if b := best {
			if u.created_at <= b.created_at {
				continue
			}
		}
		best = u
	}
	return best
}

fn status_time(s string) ?time.Time {
	return time.parse_rfc3339(s) or { return none }
}

fn status_rows(st riot.PlatformStatus, locale string, now time.Time, tr i18n.Translator) []render.StatusRow {
	entries := status_entries(st)
	if entries.len == 0 {
		return [
			render.StatusRow{
				name:    tr.t('status.all', {})
				state:   .operational
				label:   tr.t('status.operational', {})
				message: tr.t('status.no_problems', {})
			},
		]
	}
	return entries.map(status_row(it, locale, now, tr))
}

fn status_row(e riot.StatusEntry, locale string, now time.Time, tr i18n.Translator) render.StatusRow {
	maintenance := e.maintenance_status != ''
	mut message := if u := latest_update(e) { riot.text_for(u.translations, locale) } else { '' }
	if message == '' {
		message = tr.t('status.no_details', {})
	}
	mut since := ''
	if started := status_time(e.created_at) {
		if started <= now {
			since = ago(now - started, tr)
		}
	}
	title := riot.text_for(e.titles, locale)
	return render.StatusRow{
		name:    if title != '' {
			title
		} else {
			tr.t(if maintenance { 'status.maintenance' } else { 'status.incident' }, {})
		}
		state:   if maintenance { .maintenance } else { .incident }
		label:   if !maintenance {
			tr.t('status.incident', {})
		} else if e.maintenance_status == 'scheduled' {
			tr.t('status.scheduled', {})
		} else {
			tr.t('status.maintenance', {})
		}
		since:   since
		message: message
	}
}

// status_headline counts what is going on: '2 incidents', 'all services operational'.
fn status_headline(st riot.PlatformStatus, tr i18n.Translator) string {
	entries := status_entries(st)
	incidents := entries.filter(it.maintenance_status == '').len
	maintenances := entries.len - incidents
	if entries.len == 0 {
		return tr.t('status.all_ok', {})
	}
	mut parts := []string{}
	if incidents > 0 {
		parts << tr.p('status.incidents', incidents, {})
	}
	if maintenances > 0 {
		parts << tr.p('status.maintenances', maintenances, {})
	}
	return parts.join(', ')
}
