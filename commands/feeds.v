module commands

import crypto.sha256
import i18n
import json2
import obs
import render
import riot
import staticdata
import store
import time
import veyfert
import veyfert.discord
import veyfert.rest

// The /alerts posts, made by the worker (#38, #41, #37). Every item (an incident, a patch, a
// rotation) is claimed in the store before it is posted, so it goes out once per channel even
// with several workers or a restart. Status posts are edited when Riot updates the incident
// and once more when it is resolved.

// FeedMessage is one post: a line of text and the card under it.
pub struct FeedMessage {
pub:
	content    string
	card       render.Image
	alt        string
	components []discord.Component // buttons under the card (match alerts)
}

// Outbox sends and edits channel messages; DiscordOutbox in production, a fake in tests.
pub interface Outbox {
mut:
	send(channel u64, m FeedMessage) !u64
	edit(channel u64, message u64, m FeedMessage) !
}

// Unreachable: Discord refused for good (403 or 404): the channel or message is gone, or the
// bot lost access. The poster stops trying that item instead of retrying every round.
pub struct Unreachable {
	Error
	reason string
}

pub fn (e Unreachable) msg() string {
	return 'unreachable: ${e.reason}'
}

fn outbox_error(err IError) IError {
	if err is rest.DiscordError {
		if err.status in [403, 404] {
			return Unreachable{
				reason: err.msg()
			}
		}
	}
	return err
}

// DiscordOutbox posts over Discord's REST API, without a gateway connection.
@[heap]
pub struct DiscordOutbox {
mut:
	client &veyfert.Client
}

pub fn new_discord_outbox(token string) &DiscordOutbox {
	return &DiscordOutbox{
		client: veyfert.new_client(token: token)
	}
}

pub fn (mut o DiscordOutbox) send(channel u64, m FeedMessage) !u64 {
	sent := post(mut o.client, discord.Snowflake.parse(channel.str())!, veyfert.MessageOptions{
		content:    m.content
		files:      [card_file(page_file, m.card)]
		components: m.components
	}) or { return outbox_error(err) }
	return sent.id.str().u64()
}

struct GuildBrief {
	name string
}

// guild_name reads a server's name; '' when Discord does not say.
pub fn (mut o DiscordOutbox) guild_name(id u64) string {
	body := o.client.rest.request(.get, '/guilds/${id}') or { return '' }
	g := json2.decode[GuildBrief](body) or { return '' }
	return g.name
}

// ChannelEdit replaces a message's text and image; `attachments` keeps only the new upload.
struct ChannelEdit {
	content          string
	attachments      []AttachmentRef
	allowed_mentions discord.AllowedMentions = no_mentions()
}

pub fn (mut o DiscordOutbox) edit(channel u64, message u64, m FeedMessage) ! {
	o.client.rest.request(.patch, '/channels/${channel}/messages/${message}',
		body:  json2.encode(ChannelEdit{
			content:     m.content
			attachments: [AttachmentRef{
				id:          0
				filename:    page_file
				description: m.alt
			}]
		})
		files: [card_file(page_file, m.card)]
	) or { return outbox_error(err) }
}

// FeedReport counts what a round did.
pub struct FeedReport {
pub mut:
	posted int
	edited int
	failed int
}

@[heap]
pub struct FeedPoster {
	app &App
mut:
	out Outbox
}

pub fn new_feed_poster(app &App, out Outbox) &FeedPoster {
	return &FeedPoster{
		app: app
		out: out
	}
}

fn feed_translator(f store.ChannelFeed) i18n.Translator {
	return i18n.new(i18n.parse(f.locale) or { i18n.english })
}

// round runs every feed once.
pub fn (mut p FeedPoster) round(now time.Time) FeedReport {
	mut report := FeedReport{}
	p.status_round(now, mut report) or {
		p.app.log.warn('status feeds failed', obs.err_fields(err))
		report.failed++
	}
	p.rotation_round(mut report) or {
		p.app.log.warn('rotation feeds failed', obs.err_fields(err))
		report.failed++
	}
	p.patch_round(mut report) or {
		p.app.log.warn('patch feeds failed', obs.err_fields(err))
		report.failed++
	}
	p.leaderboard_round(now, mut report) or {
		p.app.log.warn('leaderboard feeds failed', obs.err_fields(err))
		report.failed++
	}
	p.panel_round(now, mut report) or {
		p.app.log.warn('live panels failed', obs.err_fields(err))
		report.failed++
	}
	p.recap_round(now, mut report) or {
		p.app.log.warn('recaps failed', obs.err_fields(err))
		report.failed++
	}
	return report
}

// keep_posting runs a round now and then every `every`, until `stop` closes.
pub fn (mut p FeedPoster) keep_posting(every time.Duration, stop chan bool) {
	for {
		r := p.round(time.utc())
		mut metrics := p.app.metrics
		for result, n in {
			'posted': r.posted
			'edited': r.edited
			'failed': r.failed
		} {
			if n > 0 {
				metrics.inc('feed_posts_total', 'Channel feed posts by result', {
					'result': result
				}, n)
			}
		}
		select {
			_ := <-stop {
				return
			}
			every {
			}
		}
	}
}

// post sends an item once: claim, send, then record the message. A failed send gives the
// claim back, so the next round tries again.
fn (mut p FeedPoster) post(f store.ChannelFeed, item string, version string, m FeedMessage, mut report FeedReport) ! {
	mut feeds := p.app.feeds
	claim := store.FeedPost{
		guild_id:   f.guild_id
		kind:       f.kind
		item:       item
		channel_id: f.channel_id
		version:    version
	}
	if !feeds.claim(claim)! {
		return
	}
	id := p.out.send(f.channel_id, m) or {
		if err is Unreachable {
			// The item is skipped in this channel; the next one tries again.
			feeds.mark(store.FeedPost{ ...claim, version: store.feed_closed })!
		} else {
			feeds.unclaim(f.guild_id, f.kind, item)!
		}
		p.app.log.warn('feed post failed', {
			'guild': json2.Any(f.guild_id.str())
			'kind':  json2.Any(f.kind)
			'error': json2.Any(err.msg())
		})
		report.failed++
		return
	}
	feeds.mark(store.FeedPost{ ...claim, message_id: id })!
	report.posted++
}

// edit replaces a post when its version changed.
fn (mut p FeedPoster) edit(old store.FeedPost, version string, m FeedMessage, mut report FeedReport) ! {
	mut feeds := p.app.feeds
	p.out.edit(old.channel_id, old.message_id, m) or {
		if err is Unreachable {
			// The message was deleted or the channel closed: stop editing it.
			feeds.mark(store.FeedPost{ ...old, version: store.feed_closed })!
		}
		p.app.log.warn('feed edit failed', {
			'guild': json2.Any(old.guild_id.str())
			'kind':  json2.Any(old.kind)
			'error': json2.Any(err.msg())
		})
		report.failed++
		return
	}
	feeds.mark(store.FeedPost{ ...old, version: version })!
	report.edited++
}

// status_item names an incident or maintenance of a region across rounds.
fn status_item(platform riot.Platform, e riot.StatusEntry) string {
	kind := if e.maintenance_status != '' { 'maintenance' } else { 'incident' }
	return '${platform}:${kind}-${e.id}'
}

// status_version changes whenever Riot publishes an update or moves a maintenance along.
fn status_version(e riot.StatusEntry) string {
	last := if u := latest_update(e) { u.id.str() } else { '0' }
	return '${last}.${e.updates.len}.${e.maintenance_status}.${e.incident_severity}'
}

struct StatusCards {
mut:
	cards map[string]render.Image // platform/locale
}

fn (mut p FeedPoster) status_round(now time.Time, mut report FeedReport) ! {
	mut feeds := p.app.feeds
	all := feeds.feeds_of(store.feed_status)!
	if all.len == 0 {
		return
	}
	mut rc := p.app.riot_client()!
	mut statuses := map[string]riot.PlatformStatus{}
	mut cards := StatusCards{}
	for f in all {
		platform := riot.parse_platform(f.platform) or { continue }
		if f.platform !in statuses {
			// A region Riot does not answer for is skipped this round: nothing is closed.
			statuses[f.platform] = rc.status(platform) or {
				p.app.log.warn('status unavailable', obs.err_fields(err))
				continue
			}
		}
		st := statuses[f.platform] or { continue }
		p.status_feed(f, platform, st, now, mut cards, mut report) or {
			p.app.log.warn('status feed failed', obs.err_fields(err))
			report.failed++
		}
	}
}

fn (mut p FeedPoster) status_feed(f store.ChannelFeed, platform riot.Platform, st riot.PlatformStatus, now time.Time, mut cards StatusCards, mut report FeedReport) ! {
	tr := feed_translator(f)
	key := '${platform}/${tr.locale.tag}'
	card := cards.cards[key] or {
		img := p.app.status_card(platform, st, now, tr).render(p.app.card_renderer()!)!
		cards.cards[key] = img
		img
	}
	alt := tr.t('status.alt', {
		'region': platform.short()
		'rows':   status_headline(st, tr)
	})
	locale := riot_locale(tr)
	mut feeds := p.app.feeds
	mut live := map[string]bool{}
	for e in status_entries(st) {
		item := status_item(platform, e)
		live[item] = true
		version := status_version(e)
		row := status_row(e, locale, now, tr)
		m := FeedMessage{
			content: tr.t('alerts.status.post', {
				'region': platform.short()
				'state':  row.label.to_lower()
				'title':  row.name
			})
			card:    card
			alt:     alt
		}
		old := feeds.post_of(f.guild_id, f.kind, item)!
		if old.message_id == 0 && old.channel_id == 0 {
			p.post(f, item, version, m, mut report)!
		} else if old.message_id != 0 && old.version != version && old.version != store.feed_closed {
			p.edit(old, version, FeedMessage{
				...m
				content: tr.t('alerts.status.updated', {
					'region': platform.short()
					'state':  row.label.to_lower()
					'title':  row.name
				})
			}, mut report)!
		}
	}
	// What Riot no longer lists is over: its post shows the current card, marked resolved.
	// Posts about another region (the feed moved) are left as they are.
	for old in feeds.open_posts(f.guild_id, f.kind)! {
		if old.item in live || !old.item.starts_with('${platform}:') {
			continue
		}
		p.edit(old, store.feed_closed, FeedMessage{
			content: tr.t('alerts.status.resolved', {
				'region': platform.short()
			})
			card:    card
			alt:     alt
		}, mut report)!
	}
}

fn riot_locale(tr i18n.Translator) string {
	return if tr.locale.lang == .es { 'es_MX' } else { 'en_US' }
}

// rotation_round posts each new free rotation once per channel; the champions are the item, so
// a late update from Riot is not posted twice.
fn (mut p FeedPoster) rotation_round(mut report FeedReport) ! {
	mut feeds := p.app.feeds
	all := feeds.feeds_of(store.feed_rotation)!
	if all.len == 0 {
		return
	}
	mut rc := p.app.riot_client()!
	for f in all {
		platform := riot.parse_platform(f.platform) or { continue }
		rot := rc.rotation(platform) or {
			p.app.log.warn('rotation unavailable', obs.err_fields(err))
			continue
		}
		item := sha256.hexhash(rot.free_ids().map(it.str()).join(','))[..16]
		if feeds.post_of(f.guild_id, f.kind, item)!.channel_id != 0 {
			continue
		}
		tr := feed_translator(f)
		page := p.app.rotation_page(json2.encode(RotationArgs{
			platform: platform.str()
		}), 0, false, tr) or {
			p.app.log.warn('rotation card failed', obs.err_fields(err))
			report.failed++
			continue
		}
		p.post(f, item, '', FeedMessage{
			content: tr.t('alerts.rotation.post', {
				'region': platform.short()
			}) + '\n' + page.summary
			card:    page.image
			alt:     page.alt
		}, mut report)!
	}
}

// patch_round posts the newest patch's notes once per channel, as soon as the sync has them.
fn (mut p FeedPoster) patch_round(mut report FeedReport) ! {
	mut feeds := p.app.feeds
	all := feeds.feeds_of(store.feed_patch)!
	if all.len == 0 {
		return
	}
	patches := p.app.notes_patches()
	if patches.len == 0 {
		return
	}
	patch := patches[0]
	for f in all {
		if feeds.post_of(f.guild_id, f.kind, patch)!.channel_id != 0 {
			continue
		}
		tr := feed_translator(f)
		page := p.app.patchnotes_page(json2.encode(PatchArgs{
			patch: patch
		}), 0, false, tr) or {
			p.app.log.warn('patch notes card failed', obs.err_fields(err))
			report.failed++
			continue
		}
		p.post(f, patch, '', FeedMessage{
			content: tr.t('alerts.patch.post', {
				'patch': staticdata.short_patch(patch)
				'url':   page.link_url
			}) + '\n' + page.summary
			card:    page.image
			alt:     page.alt
		}, mut report)!
	}
}
