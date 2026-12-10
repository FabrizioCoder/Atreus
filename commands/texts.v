module commands

import i18n
import veyfert

// CommandTexts has one veyfert.CommandText per command with @[veyfert.Locale]. It is built from
// the i18n catalogs (keys `cmd.<command>.*`), so command names and descriptions live in the
// catalogs like every other user-facing string.
pub struct CommandTexts {
pub:
	about    veyfert.CommandText
	link     veyfert.CommandText
	accounts veyfert.CommandText
	unlink   veyfert.CommandText
	language veyfert.CommandText
	settings veyfert.CommandText
	privacy  veyfert.CommandText
}

// Only `auto` is translated: region names (LAN, EUW…) and language names are the same in every
// language.
const language_names = ['auto']

// OptionSpec names a command's options and the values of its choices, for catalog lookup.
struct OptionSpec {
	name    string
	choices []string
	options []OptionSpec // subcommand options
}

fn command_text(tr i18n.Translator, command string, options []OptionSpec) veyfert.CommandText {
	return veyfert.CommandText{
		name:        tr.t('cmd.${command}.name', {})
		description: tr.t('cmd.${command}.description', {})
		options:     option_texts(tr, 'cmd.${command}', options)
	}
}

fn option_texts(tr i18n.Translator, prefix string, options []OptionSpec) map[string]veyfert.CommandText {
	mut out := map[string]veyfert.CommandText{}
	for o in options {
		p := '${prefix}.opt.${o.name}'
		mut choices := map[string]string{}
		for c in o.choices {
			choices[c] = tr.t('${p}.choice.${c}', {})
		}
		out[o.name] = veyfert.CommandText{
			name:        tr.t('${p}.name', {})
			description: tr.t('${p}.description', {})
			choices:     choices
			options:     option_texts(tr, p, o.options)
		}
	}
	return out
}

fn texts_for(tr i18n.Translator) CommandTexts {
	return CommandTexts{
		about:    command_text(tr, 'about', [])
		link:     command_text(tr, 'link', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}])
		accounts: command_text(tr, 'accounts', [])
		unlink:   command_text(tr, 'unlink', [OptionSpec{
			name: 'riot_id'
		}])
		language: command_text(tr, 'language', [
			OptionSpec{
				name:    'language'
				choices: language_names
			},
		])
		settings: command_text(tr, 'settings', [OptionSpec{
			name:    'language'
			choices: language_names
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'feed_channel'
		}, OptionSpec{
			name: 'feed_off'
		}])
		privacy:  command_text(tr, 'privacy', [])
	}
}

// langs returns the command translations for every Discord locale the catalogs cover.
pub fn langs() &veyfert.Langs[CommandTexts] {
	mut l := &veyfert.Langs[CommandTexts]{}
	for tag in i18n.discord_locales {
		loc := i18n.parse(tag) or { continue }
		l.add(tag, texts_for(i18n.new(loc)))
	}
	return l
}
