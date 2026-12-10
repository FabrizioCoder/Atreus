module i18n

// Lang is a language with a message catalog.
pub enum Lang {
	en
	es
}

// Locale is a language plus the regional variant that decides number formatting.
pub struct Locale {
pub:
	lang Lang
	tag  string // a Discord locale: en-US, es-ES, es-419
}

pub const english = Locale{
	lang: .en
	tag:  'en-US'
}

pub const spanish = Locale{
	lang: .es
	tag:  'es-ES'
}

pub const latam_spanish = Locale{
	lang: .es
	tag:  'es-419'
}

// The Discord locales the catalogs cover, for command localizations.
pub const discord_locales = ['en-US', 'en-GB', 'es-ES', 'es-419']

// parse maps a Discord locale or a stored preference (`en`, `es`, `es-419`…) to a supported
// locale, or none when the language has no catalog.
pub fn parse(tag string) ?Locale {
	t := tag.trim_space()
	if t == '' {
		return none
	}
	lower := t.to_lower()
	lang := lower.all_before('-').all_before('_')
	return match lang {
		'en' {
			Locale{
				lang: .en
				tag:  if lower == 'en-gb' { 'en-GB' } else { 'en-US' }
			}
		}
		'es' {
			// Spain formats numbers as 1.234,5; Latin America (es-419, es-MX…) as 1,234.5.
			if lower == 'es' || lower == 'es-es' { spanish } else { latam_spanish }
		}
		else {
			none
		}
	}
}

// resolve picks the locale for a reply, in order: the user's own preference, the guild's
// setting, the locale Discord sent with the interaction, then English.
pub fn resolve(user ?string, guild ?string, interaction ?string) Locale {
	for candidate in [user or { '' }, guild or { '' }, interaction or { '' }] {
		if l := parse(candidate) {
			return l
		}
	}
	return english
}
