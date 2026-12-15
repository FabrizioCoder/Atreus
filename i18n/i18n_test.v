module i18n

// Key parity: every key exists in every language, with the same placeholders and plural shape.
fn test_catalogs_have_the_same_keys() {
	en := keys(.en)
	es := keys(.es)
	missing_es := en.filter(it !in es)
	missing_en := es.filter(it !in en)
	assert missing_es.len == 0, 'missing in es.json: ${missing_es}'
	assert missing_en.len == 0, 'missing in en.json: ${missing_en}'
}

fn placeholders(text string) []string {
	mut out := []string{}
	mut rest := text
	for rest.contains('{') {
		name := rest.all_after('{').all_before('}')
		if name !in out {
			out << name
		}
		rest = rest.all_after('}')
	}
	out.sort()
	return out
}

fn message_placeholders(m Message) []string {
	if m.plural.len == 0 {
		return placeholders(m.text)
	}
	mut all := []string{}
	for _, v in m.plural {
		for p in placeholders(v) {
			if p !in all {
				all << p
			}
		}
	}
	all.sort()
	return all
}

fn test_messages_have_the_same_placeholders_and_plural_forms() {
	for key in keys(.en) {
		en := catalogs[Lang.en].messages[key] or { panic(key) }
		es := catalogs[Lang.es].messages[key] or { continue }
		assert message_placeholders(en) == message_placeholders(es), 'placeholders of `${key}` differ'
		assert (en.plural.len == 0) == (es.plural.len == 0), '`${key}` is plural in only one language'
		if en.plural.len > 0 {
			for form in ['one', 'other'] {
				assert form in en.plural && form in es.plural, '`${key}` lacks the `${form}` form'
			}
		}
		assert (if en.plural.len > 0 { en.plural['other'] } else { en.text }).trim_space() != '', '`${key}` is empty in en'
		assert (if es.plural.len > 0 { es.plural['other'] } else { es.text }).trim_space() != '', '`${key}` is empty in es'
	}
}

fn test_resolution_order() {
	assert resolve('es', 'en-US', 'en-US') == spanish
	assert resolve(none, 'es-419', 'en-US') == latam_spanish
	assert resolve(none, none, 'es-ES') == spanish
	assert resolve(none, none, 'pt-BR') == english
	assert resolve('xx', none, 'es-419') == latam_spanish
	assert resolve(none, none, none) == english
	assert parse('es-MX')? == latam_spanish
	assert parse('en-GB')?.tag == 'en-GB'
}

fn test_translation_and_plurals() {
	en := new(english)
	es := new(spanish)
	assert en.t('about.version', {
		'version': '1.2'
	}) == 'Version 1.2'
	assert es.p('unit.games', 1, {}) == '1 partida'
	assert es.p('unit.games', 0, {}) == '0 partidas'
	assert en.p('unit.games', 12345, {}) == '12,345 games'
	assert es.p('unit.games', 12345, {}) == '12.345 partidas'
	assert en.t('no.such.key', {}) == 'no.such.key'
}

fn test_number_formatting() {
	en := new(english)
	es := new(spanish)
	mx := new(latam_spanish)
	assert en.int(1234) == '1,234'
	assert es.int(1234) == '1234'
	assert es.int(12345) == '12.345'
	assert mx.int(1234567) == '1,234,567'
	assert en.int(-1500) == '-1,500'
	assert en.decimal(3.14159, 2) == '3.14'
	assert es.decimal(1234.5, 1) == '1234,5'
	assert es.decimal(12345.5, 1) == '12.345,5'
	assert mx.decimal(0.05, 1) == '0.1'
	assert en.decimal(2.999, 2) == '3.00'
	assert en.decimal(-0.001, 1) == '0.0'
	assert en.percent(0.5234, 1) == '52.3%'
	assert es.percent(0.5, 0) == '50 %'
}

// Discord refuses the whole command list when one localized text breaks its limits: names of
// at most 32 lowercase characters without spaces, descriptions and choice names of 1 to 100.
fn test_command_texts_fit_discord_limits() {
	for lang in [Lang.en, .es] {
		for key in keys(lang) {
			if !key.starts_with('cmd.') {
				continue
			}
			text := (catalogs[lang].messages[key] or { panic(key) }).text
			n := text.runes().len
			if key.contains('.choice.') {
				assert n >= 1 && n <= 100, '${lang} ${key}: ${n} characters'
			} else if key.ends_with('.description') {
				assert n >= 1 && n <= 100, '${lang} ${key}: ${n} characters, at most 100'
			} else if key.ends_with('.name') {
				assert n >= 1 && n <= 32 && text == text.to_lower() && !text.contains(' '), '${lang} ${key}: `${text}`'
			}
		}
	}
}

// Commands have a name in each language, and a text must use its own: '/seguir', not '/track'.
fn test_texts_name_commands_in_their_language() {
	for lang in [Lang.en, .es] {
		mut names := []string{}
		for key in keys(lang) {
			if key.starts_with('cmd.') && key.ends_with('.name') && key.count('.') == 2 {
				names << (catalogs[lang].messages[key] or { panic(key) }).text
			}
		}
		for key in keys(lang) {
			m := catalogs[lang].messages[key] or { panic(key) }
			mut texts := m.plural.values()
			texts << m.text
			for text in texts {
				for used in commands_in(text) {
					assert used in names, '${lang} ${key}: there is no /${used}'
				}
			}
		}
	}
}

// commands_in finds the '/name' words of a text; 'Solo/Duo' and 'CS/min' are not commands.
fn commands_in(text string) []string {
	mut out := []string{}
	runes := text.runes()
	for i, r in runes {
		if r != `/` || (i > 0 && runes[i - 1] !in [` `, `\``, `(`, `\n`, `*`]) {
			continue
		}
		mut end := i + 1
		for end < runes.len && runes[end].str().to_upper() != runes[end].str() {
			end++
		}
		if end > i + 1 {
			out << runes[i + 1..end].string()
		}
	}
	return out
}
