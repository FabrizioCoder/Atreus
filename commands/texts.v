module commands

import i18n
import veyfert

// CommandTexts has one veyfert.CommandText per command with @[veyfert.Locale]. It is built from
// the i18n catalogs (keys `cmd.<command>.*`), so command names and descriptions live in the
// catalogs like every other user-facing string.
pub struct CommandTexts {
pub:
	about           veyfert.CommandText
	link            veyfert.CommandText
	accounts        veyfert.CommandText
	unlink          veyfert.CommandText
	language        veyfert.CommandText
	settings        veyfert.CommandText
	privacy         veyfert.CommandText
	profile         veyfert.CommandText
	rank            veyfert.CommandText
	history         veyfert.CommandText
	match_          veyfert.CommandText // `match` is a V keyword
	champion        veyfert.CommandText
	abilities       veyfert.CommandText
	item            veyfert.CommandText
	rune            veyfert.CommandText
	ultimatebravery veyfert.CommandText
	rotation        veyfert.CommandText
	status          veyfert.CommandText
	alerts          veyfert.CommandText
	patchnotes      veyfert.CommandText
	mastery         veyfert.CommandText
	lastplayed      veyfert.CommandText
	live            veyfert.CommandText
	compare         veyfert.CommandText
	track           veyfert.CommandText
	leaderboard     veyfert.CommandText
	duo             veyfert.CommandText
	rankroles       veyfert.CommandText
	graph           veyfert.CommandText
	scout           veyfert.CommandText
	teams           veyfert.CommandText
	tierlist        veyfert.CommandText
	best            veyfert.CommandText
	bans            veyfert.CommandText
	build           veyfert.CommandText
	counters        veyfert.CommandText
	synergies       veyfert.CommandText
	lanecheck       veyfert.CommandText
}

// Only `auto` is translated: region names (LAN, EUW…) and language names are the same in every
// language.
const language_names = ['auto']

const role_option = OptionSpec{
	name:    'role'
	choices: ['top', 'jungle', 'mid', 'adc', 'support']
}
const bracket_option = OptionSpec{
	name:    'bracket'
	choices: ['all', 'emerald', 'master']
}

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
		about:           command_text(tr, 'about', [])
		link:            command_text(tr, 'link', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}])
		accounts:        command_text(tr, 'accounts', [])
		unlink:          command_text(tr, 'unlink', [OptionSpec{
			name: 'riot_id'
		}])
		language:        command_text(tr, 'language', [
			OptionSpec{
				name:    'language'
				choices: language_names
			},
		])
		settings:        command_text(tr, 'settings', [OptionSpec{
			name:    'language'
			choices: language_names
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'feed_channel'
		}, OptionSpec{
			name: 'feed_off'
		}])
		privacy:         command_text(tr, 'privacy', [])
		profile:         command_text(tr, 'profile', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}])
		rank:            command_text(tr, 'rank', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}, OptionSpec{
			name:    'queue'
			choices: ['solo', 'flex', 'arena']
		}])
		history:         command_text(tr, 'history', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}, OptionSpec{
			name:    'queue'
			choices: ['solo', 'flex', 'normal', 'aram', 'arena']
		}])
		match_:          command_text(tr, 'match', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}, OptionSpec{
			name: 'number'
		}])
		champion:        command_text(tr, 'champion', [OptionSpec{
			name: 'champion'
		}])
		abilities:       command_text(tr, 'abilities', [OptionSpec{
			name: 'champion'
		}, OptionSpec{
			name: 'detail'
		}])
		item:            command_text(tr, 'item', [OptionSpec{
			name: 'item'
		}])
		rune:            command_text(tr, 'rune', [OptionSpec{
			name: 'rune'
		}])
		ultimatebravery: command_text(tr, 'ultimatebravery', [])
		rotation:        command_text(tr, 'rotation', [OptionSpec{
			name: 'region'
		}])
		status:          command_text(tr, 'status', [OptionSpec{
			name: 'region'
		}])
		alerts:          command_text(tr, 'alerts', [OptionSpec{
			name:    'feed'
			choices: ['status', 'patchnotes', 'rotation', 'leaderboard', 'live', 'recap']
		}, OptionSpec{
			name: 'channel'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'off'
		}])
		patchnotes:      command_text(tr, 'patchnotes', [OptionSpec{
			name: 'patch'
		}])
		mastery:         command_text(tr, 'mastery', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}])
		compare:         command_text(tr, 'compare', [OptionSpec{
			name: 'other'
		}, OptionSpec{
			name: 'other_user'
		}, OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'user'
		}, OptionSpec{
			name: 'region'
		}])
		rankroles:       command_text(tr, 'rankroles', [OptionSpec{
			name:    'queue'
			choices: ['solo', 'flex']
		}, OptionSpec{
			name:    'from'
			choices: ['iron', 'bronze', 'silver', 'gold', 'platinum', 'emerald', 'diamond', 'master',
				'grandmaster', 'challenger']
		}, OptionSpec{
			name: 'off'
		}])
		scout:           command_text(tr, 'scout', ['player_1', 'player_2', 'player_3', 'player_4',
			'player_5', 'team', 'region'].map(OptionSpec{
			name: it
		}))
		teams:           command_text(tr, 'teams', ['player_1', 'player_2', 'player_3', 'player_4',
			'player_5', 'player_6', 'player_7', 'player_8', 'player_9', 'player_10', 'region'].map(OptionSpec{
			name: it
		}))
		tierlist:        command_text(tr, 'tierlist', [role_option, bracket_option])
		best:            command_text(tr, 'best', [role_option, bracket_option])
		bans:            command_text(tr, 'bans', [bracket_option])
		build:           command_text(tr, 'build', [OptionSpec{
			name: 'champion'
		}, role_option, bracket_option])
		counters:        command_text(tr, 'counters', [OptionSpec{
			name: 'champion'
		}, role_option, bracket_option])
		synergies:       command_text(tr, 'synergies', [OptionSpec{
			name: 'champion'
		}, role_option, bracket_option])
		lanecheck:       command_text(tr, 'lanecheck', [OptionSpec{
			name: 'enabled'
		}])
		graph:           command_text(tr, 'graph', [
			OptionSpec{
				name:    'lp'
				options: [OptionSpec{
					name: 'riot_id'
				}, OptionSpec{
					name: 'region'
				}, OptionSpec{
					name: 'user'
				}, OptionSpec{
					name:    'queue'
					choices: ['solo', 'flex']
				}, OptionSpec{
					name:    'period'
					choices: ['d30', 'd90', 'season']
				}]
			},
		])
		leaderboard:     command_text(tr, 'leaderboard', [OptionSpec{
			name:    'queue'
			choices: ['solo', 'flex']
		}, OptionSpec{
			name:    'board'
			choices: ['rank', 'winrate', 'games']
		}])
		duo:             command_text(tr, 'duo', [OptionSpec{
			name:    'queue'
			choices: ['solo', 'flex']
		}])
		track:           command_text(tr, 'track', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}, OptionSpec{
			name: 'channel'
		}, OptionSpec{
			name: 'off'
		}])
		live:            command_text(tr, 'live', [OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}])
		lastplayed:      command_text(tr, 'lastplayed', [OptionSpec{
			name: 'champion'
		}, OptionSpec{
			name: 'riot_id'
		}, OptionSpec{
			name: 'region'
		}, OptionSpec{
			name: 'user'
		}])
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
