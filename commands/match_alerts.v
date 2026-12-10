module commands

import crypto.sha256
import i18n
import json2
import obs
import stats
import store
import time
import tracking
import veyfert
import veyfert.discord

// Match alerts (#43): the worker posts each game of a tracked player in the channel that follows
// them, with the /match summary card (#32) and its LP change. One alert per player: two
// tracked players in the same game get one card each, each drawn from that player's side. The
// buttons under the card answer privately with the scoreboard or the timeline, so the shared
// post never changes under anyone.

pub const feed_match = 'match' // the feed_posts kind of match alerts

const alert_prefix = 'al:'
const alert_ttl = 7 * 24 * time.hour

fn alert_key(hash string) string {
	return 'atreus:alerts:${hash}'
}

// alert_id: al:<arguments hash>:<page>.
fn alert_id(hash string, page int) string {
	return '${alert_prefix}${hash}:${page}'
}

fn (a &App) guild_translator(guild_id u64) i18n.Translator {
	mut guilds := a.guilds
	s := guilds.settings(guild_id) or { store.GuildSettings{} }
	return i18n.new(i18n.parse(s.locale) or { i18n.english })
}

// alert_message draws the alert of a notice in the guild's language.
fn (a &App) alert_message(n tracking.Notice) !FeedMessage {
	tr := a.guild_translator(n.guild_id)
	mut rc := a.riot_client()!
	m := rc.match_by_id(n.match_id)!
	me := stats.participant(m, n.puuid) or { return error('alert: player not in ${n.match_id}') }
	args := json2.encode(MatchArgs{
		platform:  n.platform
		game_name: me.riot_id_game_name
		tag_line:  me.riot_id_tagline
		puuid:     n.puuid
		match_id:  n.match_id
		number:    1
	})
	p := a.match_page(args, 0, false, tr)!
	hash := sha256.hexhash(args)[..12]
	mut kv := a.kv
	kv.set(alert_key(hash), args, alert_ttl)!
	mut buttons := []discord.Component{}
	for i in 1 .. p.labels.len {
		buttons << discord.button(label: p.labels[i], custom_id: alert_id(hash, i))
	}
	return FeedMessage{
		content:    p.summary
		card:       p.image
		alt:        p.alt
		components: if buttons.len > 0 { [discord.action_row(...buttons)] } else { [] }
	}
}

// match_alert posts a notice once per guild, with the /match summary of the game.
pub fn (a &App) match_alert(n tracking.Notice, mut out Outbox) ! {
	a.post_once(n, feed_match, '${n.match_id}:${n.puuid}', mut out, fn [a, n] () !FeedMessage {
		return a.alert_message(n)
	})!
}

// post_once posts what a notice announces once per guild: the post is claimed in feed_posts
// first, so a job that runs twice, or two channels of one guild following the player, post it
// once. A failed send gives the claim back and fails the job, which retries; a channel that is
// gone stops following the player. It says whether this call posted.
fn (a &App) post_once(n tracking.Notice, kind string, item string, mut out Outbox, draw fn () !FeedMessage) !bool {
	mut feeds := a.feeds
	claim := store.FeedPost{
		guild_id:   n.guild_id
		kind:       kind
		item:       item
		channel_id: n.channel_id
	}
	if !feeds.claim(claim)! {
		return false
	}
	msg := draw() or {
		feeds.unclaim(n.guild_id, kind, item)!
		return err
	}
	id := out.send(n.channel_id, msg) or {
		if err is Unreachable {
			feeds.mark(store.FeedPost{ ...claim, version: store.feed_closed })!
			mut t := a.tracking
			t.untrack(n.guild_id, n.channel_id, n.puuid)!
			a.log.warn('alert channel gone: stopped following', {
				'guild': json2.Any(n.guild_id.str())
				'error': json2.Any(err.msg())
			})
			return false
		}
		feeds.unclaim(n.guild_id, kind, item)!
		return err
	}
	feeds.mark(store.FeedPost{ ...claim, message_id: id })!
	mut metrics := a.metrics
	metrics.inc('alerts_total', 'Alerts posted', {
		'kind': kind
	}, 1)
	return true
}

// MatchAlerts works the notice jobs of the tracking engine in the worker.
@[heap]
pub struct MatchAlerts {
	app &App
mut:
	out Outbox
}

pub fn new_match_alerts(app &App, out Outbox) &MatchAlerts {
	return &MatchAlerts{
		app: app
		out: out
	}
}

pub fn (mut m MatchAlerts) handle(job store.Job) ! {
	n := tracking.decode_notice(job.payload)!
	m.app.match_alert(n, mut m.out)!
	// The rank role first, so the announcement can say it was given (#46).
	role := m.app.sync_rank_role(n)!
	// After the game it came from; a retry finds the game posted and tries the rank again.
	m.app.rank_alert(n, role, mut m.out)!
}

// AlertPages answers a click under an alert with that page of the match, privately.
@[veyfert.CustomIdPrefix('al:')]
pub struct AlertPages {
	app &App
}

pub fn (h AlertPages) run(mut ctx veyfert.ComponentContext) ! {
	app := h.app
	tr := app.translator(info_of_interaction(ctx.InteractionContext))
	parts := ctx.custom_id.all_after(alert_prefix).split(':')
	if parts.len != 2 {
		return
	}
	mut kv := app.kv
	got := kv.get(alert_key(parts[0]))!
	if !got.found {
		private(mut ctx.InteractionContext, tr.t('alerts.match.expired', {}))!
		return
	}
	ctx.defer_reply(true)!
	p := app.match_page(got.value, parts[1].int(), false, tr) or {
		edit_reply(mut ctx.InteractionContext, content: app.error_text(tr, err, obs.request_id()))!
		return
	}
	edit_reply(mut ctx.InteractionContext,
		components: [
			discord.text_display(p.summary),
			discord.media_gallery(discord.MediaItem{
				media:       discord.Media{
					url: 'attachment://${page_file}'
				}
				description: p.alt
			}),
		]
		files:      [page_png(p.image)]
	)!
}
