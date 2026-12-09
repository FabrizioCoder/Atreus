module i18n

import json2
import log

// A message is plain text with `{name}` placeholders, or plural forms keyed by CLDR category.
struct Message {
	text   string
	plural map[string]string // one, other
}

struct Catalog {
	messages map[string]Message
}

const catalogs = load_catalogs()

fn load_catalogs() map[Lang]Catalog {
	return {
		Lang.en: parse_catalog($embed_file('locales/en.json').to_string()) or { panic(err) }
		Lang.es: parse_catalog($embed_file('locales/es.json').to_string()) or { panic(err) }
	}
}

fn parse_catalog(text string) !Catalog {
	root := json2.decode[json2.Any](text)!.as_map()
	mut messages := map[string]Message{}
	for key, value in root {
		if key.starts_with('_') {
			continue // comments
		}
		if value is string {
			messages[key] = Message{
				text: value
			}
		} else {
			forms := value.as_map()
			if forms.len == 0 {
				return error('i18n: `${key}` is neither a string nor plural forms')
			}
			mut plural := map[string]string{}
			for form, v in forms {
				plural[form] = v.str()
			}
			messages[key] = Message{
				plural: plural
			}
		}
	}
	return Catalog{
		messages: messages
	}
}

// Args are the values of a message's placeholders.
pub type Args = map[string]string

// Translator answers in one locale.
pub struct Translator {
pub:
	locale Locale
}

pub fn new(locale Locale) Translator {
	return Translator{
		locale: locale
	}
}

// t returns the message `key` with its placeholders filled. A missing key returns the key itself
// and logs it, so a gap shows in tests instead of crashing a reply.
pub fn (tr Translator) t(key string, args Args) string {
	msg := tr.lookup(key) or { return key }
	if msg.plural.len > 0 {
		return fill(msg.plural['other'] or { key }, args)
	}
	return fill(msg.text, args)
}

// p returns the plural message `key` for `count`, with `{count}` formatted for the locale.
pub fn (tr Translator) p(key string, count i64, args Args) string {
	msg := tr.lookup(key) or { return key }
	mut all := args.clone()
	all['count'] = tr.int(count)
	if msg.plural.len == 0 {
		return fill(msg.text, all)
	}
	form := plural_category(tr.locale.lang, count)
	return fill(msg.plural[form] or { msg.plural['other'] or { key } }, all)
}

// has tells whether the catalog of this locale has `key`.
pub fn (tr Translator) has(key string) bool {
	return key in catalogs[tr.locale.lang].messages
}

fn (tr Translator) lookup(key string) ?Message {
	if msg := catalogs[tr.locale.lang].messages[key] {
		return msg
	}
	if msg := catalogs[Lang.en].messages[key] {
		log.warn('i18n: `${key}` missing in ${tr.locale.lang}')
		return msg
	}
	log.error('i18n: unknown key `${key}`')
	return none
}

fn fill(text string, args Args) string {
	if !text.contains('{') {
		return text
	}
	mut out := text
	for name, value in args {
		out = out.replace('{${name}}', value)
	}
	return out
}

// plural_category is CLDR's cardinal rule for integers in English and Spanish.
fn plural_category(lang Lang, n i64) string {
	return match lang {
		.en, .es {
			if n == 1 { 'one' } else { 'other' }
		}
	}
}

// keys returns every key of a language's catalog, for the parity test and tools.
pub fn keys(lang Lang) []string {
	mut ks := catalogs[lang].messages.keys()
	ks.sort()
	return ks
}
