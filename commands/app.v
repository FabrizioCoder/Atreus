module commands

import i18n
import obs
import store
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
pub mut:
	log     &obs.Logger
	metrics &obs.Metrics
	kv      store.Kv = store.new_memory_kv() // shared state: cooldowns, page controls
	pagers  map[string]PageFn // commands with page controls, by name
}

// translator picks the reply language: the user's saved preference, the guild's setting, the
// interaction's locale, then English (#11).
pub fn (a &App) translator(i InteractionInfo) i18n.Translator {
	return i18n.new(i18n.resolve(none, none, i.locale))
}

// InteractionInfo is what locale resolution and logging need from an interaction.
pub struct InteractionInfo {
pub:
	locale   ?string
	guild_id ?string
	user_id  string
}

pub fn info_of(ctx &veyfert.CommandContext) InteractionInfo {
	i := ctx.interaction
	user := ctx.author()
	return InteractionInfo{
		locale:   i.locale
		guild_id: if g := i.guild_id { g.str() } else { none }
		user_id:  user.id.str()
	}
}
