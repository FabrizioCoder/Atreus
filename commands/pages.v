module commands

import crypto.sha256
import i18n
import json2
import render
import time
import veyfert
import veyfert.discord

// Page is one rendered page of a paged answer (#15).
pub struct Page {
pub:
	image   render.Image
	alt     string   // alt text of the image: the card in one line
	summary string   // the one-line text fallback shown above the image
	labels  []string // names of every page, translated; their count is the page count
	refresh string   // the Refresh button's label when it means something else ('Otra vez')
	// A link button next to Refresh on single-page cards (Riot's patch notes).
	link_label string
	link_url   string
}

// PageFn renders page `page` of a command for its normalized arguments. `fresh` skips caches:
// the user pressed Refresh.
pub type PageFn = fn (args string, page int, fresh bool, tr i18n.Translator) !Page

const page_prefix = 'pg:'
const page_file = 'card.png'
// Discord lets a component interaction token edit for 15 minutes; after that the controls are
// taken away instead of answering with stale pages.
const page_lifetime = 15 * time.minute

// PageState is what a click needs to render another page; it lives in the shared store.
struct PageState {
	args    string
	alt     string
	labels  []string
	created i64
}

fn args_hash(args string) string {
	return sha256.hexhash(args)[..12]
}

fn state_key(command string, hash string) string {
	return 'atreus:pages:${command}:${hash}'
}

// custom_id: pg:<command>:<args hash>:<owner>:<target page>:<action>. Nothing in it is secret:
// the arguments are hashed and user IDs are public.
fn page_id(command string, hash string, owner string, target int, action string) string {
	return '${page_prefix}${command}:${hash}:${owner}:${target}:${action}'
}

struct PageClick {
	command string
	hash    string
	owner   string
	target  int
	action  string
}

fn parse_page_id(id string) ?PageClick {
	parts := id.all_after(page_prefix).split(':')
	if parts.len != 5 {
		return none
	}
	return PageClick{
		command: parts[0]
		hash:    parts[1]
		owner:   parts[2]
		target:  parts[3].int()
		action:  parts[4]
	}
}

// paged registers how a command renders its pages, so the controls under its image work.
pub fn (mut a App) paged(command string, f PageFn) {
	a.pagers[command] = f
}

// page_message answers with `p` and its controls, and remembers the arguments for the clicks.
pub fn (a &App) page_message(command string, args string, owner string, page int, p Page, tr i18n.Translator) !veyfert.MessageOptions {
	hash := args_hash(args)
	mut kv := a.kv
	kv.set(state_key(command, hash), json2.encode(PageState{
		args:    args
		alt:     p.alt
		labels:  p.labels
		created: time.now().unix()
	}), 24 * time.hour)!
	return veyfert.MessageOptions{
		components: page_components(command, hash, owner, page, p, tr, false)
		files:      [page_png(p.image)]
	}
}

fn page_png(img render.Image) discord.File {
	return card_file(page_file, img)
}

fn page_components(command string, hash string, owner string, page int, p Page, tr i18n.Translator, expired bool) []discord.Component {
	mut out := [
		discord.text_display(p.summary),
		discord.media_gallery(discord.MediaItem{
			media:       discord.Media{
				url: 'attachment://${page_file}'
			}
			description: p.alt
		}),
	]
	if expired {
		out << discord.text_display('-# ' + tr.t('pages.expired', {}))
		return out
	}
	n := p.labels.len
	if n <= 1 {
		// One page still gets Refresh.
		mut buttons := [
			discord.button(
				label:     if p.refresh != '' { p.refresh } else { tr.t('pages.refresh', {}) }
				custom_id: page_id(command, hash, owner, page, 'r')
			),
		]
		if p.link_url != '' {
			buttons << discord.button(label: p.link_label, url: p.link_url)
		}
		out << discord.action_row(...buttons)
		return out
	}
	mut options := []discord.SelectOption{}
	for i, l in p.labels {
		options << discord.SelectOption{
			label:   tr.t('pages.page', {
				'name': l
			})
			value:   i.str()
			default: i == page
		}
	}
	out << discord.action_row(discord.string_select(
		custom_id: page_id(command, hash, owner, page, 's')
		options:   options
	))
	out << discord.action_row(discord.button(
		label:     '◀'
		custom_id: page_id(command, hash, owner, page - 1, 'p')
		disabled:  page == 0
	), discord.button(
		label:     tr.t('pages.position', {
			'page':  (page + 1).str()
			'total': n.str()
		})
		custom_id: page_id(command, hash, owner, page, 'i')
		disabled:  true
	), discord.button(
		style:     .primary
		label:     '▶'
		custom_id: page_id(command, hash, owner, page + 1, 'n')
		disabled:  page >= n - 1
	), discord.button(
		label:     tr.t('pages.refresh', {})
		custom_id: page_id(command, hash, owner, page, 'r')
	))
	return out
}

// Pager handles every click on page controls.
@[veyfert.CustomIdPrefix('pg:')]
pub struct Pager {
	app &App
}

pub fn (h Pager) run(mut ctx veyfert.ComponentContext) ! {
	app := h.app
	tr := app.translator(info_of_interaction(ctx.InteractionContext))
	pid := parse_page_id(ctx.custom_id) or { return }
	// Only who ran the command turns its pages: a click never edits someone else's answer.
	if ctx.author().id.str() != pid.owner {
		private(mut ctx.InteractionContext, tr.t('pages.not_yours', {}))!
		return
	}
	render_page := app.pagers[pid.command] or { return }
	mut kv := app.kv
	got := kv.get(state_key(pid.command, pid.hash))!
	state := if got.found { json2.decode[PageState](got.value)! } else { PageState{} }
	if !got.found || time.now().unix() - state.created > page_lifetime / time.second {
		// Too old: keep the image, take the controls away.
		ctx.update(safe(
			components: page_components(pid.command, pid.hash, pid.owner,
				0, Page{
					alt:     state.alt
					summary: tr.t('pages.expired_summary', {})
				}, tr, true)
		))!
		return
	}
	mut target := pid.target
	if pid.action == 's' && ctx.values.len > 0 {
		target = ctx.values[0].int()
	}
	if target < 0 || target >= state.labels.len {
		target = 0
	}
	ctx.defer_update()!
	p := render_page(state.args, target, pid.action == 'r', tr) or {
		private(mut ctx.InteractionContext, app.error_text(tr, err, ''))!
		return
	}
	replace_message(mut ctx.InteractionContext, MessageEdit{
		components:  page_components(pid.command, pid.hash, pid.owner, target, p, tr, false)
		attachments: [AttachmentRef{
			id:          0
			filename:    page_file
			description: p.alt
		}]
	}, page_png(p.image))!
}
