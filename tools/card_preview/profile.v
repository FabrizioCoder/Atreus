module main

import os
import render
import staticdata

// Sample /profile pages (#29). Images come from STATIC_DIR when it is set; without it the cards
// draw blank tiles, which is also what a missing image looks like in production.

struct ProfileWords {
	queue_solo string
	queue_flex string
	tier       string
	tier_flex  string
	record     string
	record_fx  string
	unit       string
	level      string
	sub        string
	mastery    string
	form       string
	form_rec   string
	streak     string
	graph      string
	lp_trace   string
	ch_trace   string
	peak       string
	seasons    string
	season_lbl []string
	season_tr  []string
	headers    []string
	unranked   string
	no_games   string
	empty      string
	all_queues string
	arena      string
	rank_trace string
	rank_one   string
}

const profile_words = {
	'es': ProfileWords{
		queue_solo: 'Solo/Dúo'
		queue_flex: 'Flexible'
		tier:       'Esmeralda II'
		tier_flex:  'Platino I'
		record:     '142V · 118D'
		record_fx:  '31V · 27D'
		unit:       'LP'
		level:      'Nv 412'
		sub:        'Mid · última partida hace 2 h'
		mastery:    'Maestría'
		form:       'Forma · últimas 10'
		form_rec:   '7V 3D'
		streak:     '· racha de 2 victorias'
		graph:      'LP · Solo/Dúo · últimos 30 días'
		lp_trace:   'Sombra Arcana#LAN · Historial de LP guardado por Atreus desde el /link'
		ch_trace:   'Sombra Arcana#LAN · Últimas 100 partidas · Clasificatorias Solo/Dúo + Flex'
		peak:       'Pico: Esmeralda I · 34 LP'
		seasons:    'Temporadas anteriores'
		season_lbl: ['2025', '2024 S3', '2024 S2', '2024 S1']
		season_tr:  ['Esmeralda IV', 'Platino II', 'Oro I', 'Oro III']
		headers:    ['Campeón', 'Partidas', 'Victorias', 'KDA', 'CS/min', 'Maestría']
		unranked:   'Sin clasificar'
		no_games:   'Sin partidas recientes'
		empty:      'Sin partidas recientes con campeones'
		all_queues: 'Todas las colas · LAN'
		arena:      'Arena'
		rank_trace: 'Sombra Arcana#LAN · /rank cola:solo para ver solo una'
		rank_one:   'Sombra Arcana#LAN · Solo/Dúo · /rank sin cola para verlas todas'
	}
	'en': ProfileWords{
		queue_solo: 'Solo/Duo'
		queue_flex: 'Flex'
		tier:       'Emerald II'
		tier_flex:  'Platinum I'
		record:     '142W · 118L'
		record_fx:  '31W · 27L'
		unit:       'LP'
		level:      'Lv 412'
		sub:        'Mid · last game 2 h ago'
		mastery:    'Mastery'
		form:       'Form · last 10'
		form_rec:   '7W 3L'
		streak:     '· 2 win streak'
		graph:      'LP · Solo/Duo · last 30 days'
		lp_trace:   'Sombra Arcana#LAN · LP history kept by Atreus since /link'
		ch_trace:   'Sombra Arcana#LAN · Last 100 games · Ranked Solo/Duo + Flex'
		peak:       'Peak: Emerald I · 34 LP'
		seasons:    'Past seasons'
		season_lbl: ['2025', '2024 S3', '2024 S2', '2024 S1']
		season_tr:  ['Emerald IV', 'Platinum II', 'Gold I', 'Gold III']
		headers:    ['Champion', 'Games', 'Win rate', 'KDA', 'CS/min', 'Mastery']
		unranked:   'Unranked'
		no_games:   'No recent games'
		empty:      'No recent games with champions'
		all_queues: 'All queues · LAN'
		arena:      'Arena'
		rank_trace: 'Sombra Arcana#LAN · /rank queue:solo to see just one'
		rank_one:   'Sombra Arcana#LAN · Solo/Duo · /rank without a queue to see them all'
	}
}

struct SampleChampion {
	id      string
	games   string
	rate    f64
	kda     string
	cs      string
	mastery string
	points  string
}

const sample_champions = [
	SampleChampion{'Ahri', '64', 0.61, '3.8', '8.1', 'M10', '412k'},
	SampleChampion{'Syndra', '41', 0.54, '3.1', '8.4', 'M7', '188k'},
	SampleChampion{'Orianna', '33', 0.48, '2.9', '7.9', 'M7', '164k'},
	SampleChampion{'Viktor', '22', 0.55, '2.6', '8.0', 'M5', '71k'},
	SampleChampion{'Akali', '18', 0.44, '2.2', '7.2', 'M5', '58k'},
	SampleChampion{'Annie', '12', 0.58, '3.4', '7.0', 'M4', '33k'},
	SampleChampion{'Lux', '9', 0.33, '2.0', '6.6', 'M3', '21k'},
]

// Images is where the sample cards take their pictures from; every path is '' without a store.
struct Images {
	dir   string
	patch string
}

fn images_from_env() Images {
	dir := os.getenv('STATIC_DIR')
	if dir == '' {
		return Images{}
	}
	return Images{
		dir:   dir
		patch: staticdata.new_store(dir).current() or { '' }
	}
}

fn (im Images) square(champion string) string {
	if im.patch == '' {
		return ''
	}
	return existing(os.join_path(im.dir, im.patch, 'img', 'champion', '${champion}.png'))
}

fn (im Images) emblem(tier string) string {
	if im.dir == '' {
		return ''
	}
	return existing(os.join_path(im.dir, 'emblems', '${tier}.png'))
}

fn (im Images) item(id int) string {
	if im.patch == '' || id == 0 {
		return ''
	}
	return existing(os.join_path(im.dir, im.patch, 'img', 'item', '${id}.png'))
}

fn (im Images) spell(name string) string {
	if im.patch == '' {
		return ''
	}
	return existing(os.join_path(im.dir, im.patch, 'img', 'spell', '${name}.png'))
}

fn (im Images) splash(champion string) string {
	if im.dir == '' {
		return ''
	}
	return existing(os.join_path(im.dir, 'splash', '${champion}_0.jpg'))
}

fn existing(path string) string {
	return if os.exists(path) { os.real_path(path) } else { '' }
}

fn profiles(r &render.Renderer, out string, t Texts, icon string, splash string) {
	w := profile_words[t.locale] or { panic('no profile words for ${t.locale}') }
	im := images_from_env()
	tabs := render.ProfileTabs{
		labels: t.tabs
		meta:   t.meta
		trace:  t.trace
		splash: splash
	}
	solo := render.RankView{
		queue:   w.queue_solo
		tier:    w.tier
		lp:      '67'
		lp_unit: w.unit
		record:  w.record
		winrate: '54.6%'
		wins:    142
		losses:  118
		emblem:  im.emblem('emerald')
	}
	champs := sample_champions.map(render.ChampionStat{
		name:     it.id
		square:   im.square(it.id)
		points:   it.points
		games:    it.games
		winrate:  it.rate
		wr_label: '${int(it.rate * 100)}%'
		kda:      it.kda
		cs_min:   it.cs
		mastery:  it.mastery
		main:     it.id == 'Ahri'
	})
	summary := render.ProfileSummary{
		tabs:          tabs
		icon:          icon
		level:         w.level
		name:          'Sombra Arcana'
		tag:           '#LAN'
		sub:           w.sub
		rank:          solo
		mastery_label: w.mastery
		mastery:       champs
		form_label:    w.form
		form:          [true, true, false, true, true, false, true, true, false, true]
		form_record:   w.form_rec
		form_streak:   w.streak
		no_games:      w.no_games
	}
	write(out, 'profile-1-${t.locale}.png', summary.render(r) or { panic(err) })
	mut seasons := []render.Season{}
	for i, label in w.season_lbl {
		seasons << render.Season{label, w.season_tr[i]}
	}
	ranked := render.ProfileRanked{
		tabs:          render.ProfileTabs{
			...tabs
			trace: w.lp_trace
		}
		solo:          solo
		flex:          render.RankView{
			queue:   w.queue_flex
			tier:    w.tier_flex
			lp:      '12'
			lp_unit: w.unit
			record:  w.record_fx
			winrate: '53.4%'
			wins:    31
			losses:  27
			emblem:  im.emblem('platinum')
		}
		graph_label:   w.graph
		graph:         render.LpGraph{
			// Emerald III 0 = 0: a climb to Emerald I 34, then back to Emerald II 67.
			values: [20.0, 38, 31, 55, 72, 64, 90, 118, 104, 131, 150, 176, 160, 189, 214, 234,
				219, 205, 188, 196, 172, 181, 167]
			guides: [render.Guide{0, 'E3'}, render.Guide{100, 'E2'}, render.Guide{200, 'E1'}]
			peak:   w.peak
		}
		seasons_label: w.seasons
		seasons:       seasons
	}
	write(out, 'profile-2-${t.locale}.png', ranked.render(r) or { panic(err) })
	champions := render.ProfileChampions{
		tabs:    render.ProfileTabs{
			...tabs
			trace: w.ch_trace
		}
		headers: w.headers
		main:    'Main'
		rows:    champs
		empty:   w.empty
	}
	write(out, 'profile-3-${t.locale}.png', champions.render(r) or { panic(err) })
	rank := render.RankCard{
		meta:   w.all_queues
		trace:  w.rank_trace
		splash: splash
		hero:   solo
		others: [ranked.flex, render.RankView{
			queue:    w.arena
			tier:     w.unranked
			unranked: true
		}]
		none:   '—'
	}
	write(out, 'rank-${t.locale}.png', rank.render(r) or { panic(err) })
	history(r, out, t, splash, im)
	match_pages(r, out, t, im)
	if t.locale != 'es' {
		return
	}
	// A new account: unranked, no games, no mastery, the longest Riot ID.
	fresh := render.ProfileSummary{
		...summary
		name:        'WWWWWWWWWWWWWWWW'
		tag:         '#WWWWW'
		sub:         'Sin rol principal todavía · sin partidas recientes'
		rank:        render.RankView{
			queue:    w.queue_solo
			tier:     w.unranked
			unranked: true
		}
		mastery:     []
		form:        []
		form_record: ''
	}
	write(out, 'profile-1-empty.png', fresh.render(r) or { panic(err) })
	write(out, 'profile-2-empty.png', render.ProfileRanked{
		...ranked
		solo:    fresh.rank
		flex:    render.RankView{
			queue:    w.queue_flex
			tier:     w.unranked
			unranked: true
		}
		graph:   render.LpGraph{
			empty: 'Juega clasificatorias para ver tu progreso'
		}
		seasons: []
	}.render(r) or { panic(err) })
	write(out, 'rank-solo.png', render.RankCard{
		...rank
		meta:   '${w.queue_solo} · LAN'
		trace:  w.rank_one
		others: []
	}.render(r) or { panic(err) })
	write(out, 'rank-unranked.png', render.RankCard{
		...rank
		hero:   fresh.rank
		others: [render.RankView{
			queue:   w.queue_flex
			tier:    'Maestro'
			lp:      '287'
			lp_unit: w.unit
			winrate: '58.1%'
			wins:    61
			losses:  44
			emblem:  im.emblem('master')
		}, render.RankView{
			queue:    w.arena
			tier:     w.unranked
			unranked: true
		}]
	}.render(r) or { panic(err) })
	write(out, 'profile-3-empty.png', render.ProfileChampions{
		...champions
		rows: []
	}.render(r) or { panic(err) })
}

struct SampleGame {
	champion string
	result   render.RowResult
	kda      string
	ratio    string
	cs       string
	length   string
	items    []int
	lp       int
	ago      string
}

fn history(r &render.Renderer, out string, t Texts, splash string, im Images) {
	es := t.locale == 'es'
	full := [3089, 3020, 3157, 6655, 4645, 3135]
	games := [
		SampleGame{'Ahri', .win, '8 / 2 / 11', '9.5', '212 CS · 7.5', '28:10', full, 21, '2 h'},
		SampleGame{'Orianna', .win, '5 / 3 / 14', '6.3', '245 CS · 7.7', '31:44', [
			3089,
			3020,
			6655,
			3157,
			4645,
			3135,
		], 19, '3 h'},
		SampleGame{'Sylas', .loss, '3 / 7 / 4', '1.0', '168 CS · 7.0', '24:02', [
			3020,
			3135,
			3157,
			3089,
			0,
			0,
		], -17, '4 h'},
		SampleGame{'Ahri', .win, '11 / 1 / 6', '17.0', '190 CS · 8.3', '22:51', [
			3089,
			3020,
			3135,
			6655,
			0,
			0,
		], 22, '5 h'},
		SampleGame{'Ahri', .loss, '6 / 6 / 9', '2.5', '281 CS · 8.0', '35:20', full, -18, if es {
			'ayer'
		} else {
			'yesterday'
		}},
		SampleGame{'Morgana', .arena, '', '', '', '', [
			3165,
			3116,
			1056,
			0,
			0,
			0,
		], 0, if es {
			'ayer'
		} else {
			'yesterday'
		}},
		SampleGame{'Ahri', .win, '9 / 4 / 8', '4.3', '230 CS · 7.9', '29:05', [
			3089,
			3020,
			3135,
			6655,
			3157,
			0,
		], 20, if es { 'ayer' } else { 'yesterday' }},
	]
	queue := if es { 'Solo/Dúo' } else { 'Solo/Duo' }
	rows := games.map(render.HistoryRow{
		result:   it.result
		square:   im.square(it.champion)
		title:    match it.result {
			.win {
				if es { 'Victoria' } else { 'Victory' }
			}
			.loss {
				if es { 'Derrota' } else { 'Defeat' }
			}
			.arena { 'Arena' }
		}
		sub:      if it.result == .arena { 'Arena' } else { '${queue} · ${it.length}' }
		main:     if it.result == .arena {
			if es { '3.º lugar' } else { '3rd place' }
		} else {
			it.kda
		}
		main_sub: if it.result == .arena { '' } else { '${it.ratio} KDA' }
		detail:   if it.result == .arena {
			if es { 'Dúo con Lulu' } else { 'Duo with Lulu' }
		} else {
			it.cs
		}
		items:    it.items.map(im.item(it))
		lp:       if it.result == .arena {
			''
		} else if it.lp > 0 {
			'+${it.lp}'
		} else {
			it.lp.str()
		}
		lp_up:    it.lp > 0
		ago:      it.ago
	})
	card := render.HistoryCard{
		meta:    if es { 'Solo/Dúo · últimas 7' } else { 'Solo/Duo · last 7' }
		trace:   if es {
			'Sombra Arcana#LAN · Página 1 de 3 · usa los botones para ver más'
		} else {
			'Sombra Arcana#LAN · Page 1 of 3 · use the buttons to see more'
		}
		splash:  splash
		name:    'Sombra Arcana'
		tag:     '#LAN'
		pills:   [
			render.Pill{if es { '5V · 2D' } else { '5W · 2L' }, .win},
			render.Pill{'KDA 4.1', .neutral},
			render.Pill{if es { '+58 LP esta sesión' } else { '+58 LP this session' }, .accent},
		]
		rows:    rows
		show_lp: true
	}
	write(out, 'history-${t.locale}.png', card.render(r) or { panic(err) })
	if es {
		write(out, 'history-no-lp.png', render.HistoryCard{
			...card
			name:    'WWWWWWWWWWWWWWWW'
			tag:     '#WWWWW'
			pills:   card.pills[..2]
			rows:    rows[..3]
			show_lp: false
		}.render(r) or { panic(err) })
	}
}

struct SamplePlayer {
	champion string
	name     string
	kda      string
	cs       int
	damage   f64
	items    []int
}

fn match_pages(r &render.Renderer, out string, t Texts, im Images) {
	es := t.locale == 'es'
	tabs := render.MatchTabs{
		labels: if es {
			['Resumen', 'Marcador', 'Línea de tiempo']
		} else {
			['Summary', 'Scoreboard', 'Timeline']
		}
		meta:   if es { 'Flex · 31:24 · hace 4 min' } else { 'Flex · 31:24 · 4 min ago' }
		short:  'Flex · 31:24'
		trace:  if es {
			'Sombra Arcana#LAN · Esmeralda IV 12 LP → 32 LP'
		} else {
			'Sombra Arcana#LAN · Emerald IV 12 LP → 32 LP'
		}
	}
	items := [3190, 3109, 3050, 3105, 3117, 4005].map(im.item(it))
	summary := render.MatchSummary{
		tabs:        tabs
		splash:      im.splash('Thresh')
		result:      if es { 'Victoria' } else { 'Victory' }
		outcome:     .win
		champion:    'Thresh'
		role:        if es { 'Support · vs Nautilus' } else { 'Support · vs Nautilus' }
		lp:          '+20 LP'
		lp_up:       true
		kda_label:   'K / D / A'
		kda:         '2 / 3 / 24'
		ratio:       '8.67 KDA'
		stats:       [
			render.MatchStat{'CS', '39', '1.2/min'},
			render.MatchStat{if es { 'Daño' } else { 'Damage' }, '9.6k', if es {
				'14% eq.'
			} else {
				'14% team'
			}},
			render.MatchStat{'KP', '70%', '26 / 37'},
			render.MatchStat{if es { 'Visión' } else { 'Vision' }, '62', '2.0/min'},
		]
		items_label: if es { 'Objetos' } else { 'Items' }
		items:       items
		spells:      [im.spell('SummonerFlash'), im.spell('SummonerDot')]
		score:       'MVP · 83/100'
		mvp:         true
		highlight:   if es { 'Participó en 26 de 37 kills' } else { 'In 26 of 37 kills' }
	}
	write(out, 'match-1-${t.locale}.png', summary.render(r) or { panic(err) })
	blue := [
		SamplePlayer{'Alistar', 'Muralla', '4 / 4 / 9', 198, 0.59, [3047, 3190, 3109, 3068, 0,
			0]},
		SamplePlayer{'LeeSin', 'Puño Ciego', '9 / 5 / 13', 166, 0.70, [3111, 3071, 3053, 3153,
			0, 0]},
		SamplePlayer{'Orianna', 'Cadenas Rotas', '12 / 3 / 10', 251, 1.0, [3020, 3089, 3157, 4645,
			3135, 0]},
		SamplePlayer{'Jinx', 'Pólvora', '10 / 6 / 5', 262, 0.89, [3006, 3031, 3094, 3036, 3046,
			0]},
		SamplePlayer{'Thresh', 'Sombra Arcana', '2 / 3 / 24', 39, 0.31, [3190, 3109, 3050, 3105,
			3117, 4005]},
	]
	red := [
		SamplePlayer{'Darius', 'Hachazo', '6 / 7 / 3', 201, 0.72, [3047, 3071, 3053, 6631, 0, 0]},
		SamplePlayer{'Ivern', 'Raíz Torcida', '5 / 8 / 6', 148, 0.52, [3111, 3190, 3050, 0, 0,
			0]},
		SamplePlayer{'Kassadin', 'Vacío', '7 / 9 / 5', 213, 0.79, [3020, 3157, 3089, 0, 0, 0]},
		SamplePlayer{'Senna', 'Farol Verde', '3 / 7 / 6', 231, 0.62, [3006, 3031, 3094, 0, 0, 0]},
		SamplePlayer{'Nautilus', 'Ancla Pesada', '0 / 6 / 10', 31, 0.23, [3190, 3109, 3050, 0,
			0, 0]},
	]
	row := fn [im] (p SamplePlayer) render.ScoreRow {
		return render.ScoreRow{
			square: im.square(p.champion)
			name:   p.name
			kda:    p.kda
			cs:     '${p.cs} CS'
			damage: p.damage
			dmg:    '${p.damage * 31.2:.1f}k'
			items:  p.items.map(im.item(it))
			me:     p.name == 'Sombra Arcana'
			note:   if p.name == 'Sombra Arcana' { 'Tú · MVP 83' } else { '' }
		}
	}
	board := render.MatchScoreboard{
		tabs:         tabs
		damage_label: if es { 'Daño a campeones' } else { 'Damage to champions' }
		items_label:  if es { 'Objetos' } else { 'Items' }
		teams:        [
			render.TeamBlock{
				title:  if es { 'Victoria · equipo azul' } else { 'Victory · blue team' }
				win:    true
				color:  render.blue_team
				totals: if es { '37 / 21 / 61 · 58.2K oro' } else { '37 / 21 / 61 · 58.2K gold' }
				rows:   blue.map(row(it))
			},
			render.TeamBlock{
				title:  if es { 'Derrota · equipo rojo' } else { 'Defeat · red team' }
				color:  render.red_team
				totals: if es { '21 / 37 / 30 · 51.4K oro' } else { '21 / 37 / 30 · 51.4K gold' }
				rows:   red.map(row(it))
			},
		]
	}
	write(out, 'match-2-${t.locale}.png', board.render(r) or { panic(err) })
	lead := [0, 0, -100, -300, -600, -800, -400, -200, 100, 500, 200, -500, -1100, -1500, -1000,
		-300, 600, 1500, 2300, 2100, 2800, 3200, 2900, 3700, 4500, 5300, 5800, 6800, 5900, 6400,
		6600, 6200]
	mark := fn (minute f64, blue bool, letter string) render.LaneMark {
		return render.LaneMark{minute, if blue { render.blue_team } else { render.red_team }, letter}
	}
	timeline := render.MatchTimeline{
		tabs:        render.MatchTabs{
			...tabs
			trace: if es {
				'Datos de la línea de tiempo de Riot · minuto a minuto'
			} else {
				'Riot timeline data · minute by minute'
			}
		}
		lead_label:  if es { 'Ventaja de oro · equipo azul' } else { 'Gold lead · blue team' }
		max_label:   if es { 'Máx. +6.8k (min 27)' } else { 'Max +6.8k (min 27)' }
		lead:        lead
		minute_mark: '{n}′'
		marks_label: if es { 'Objetivos' } else { 'Objectives' }
		marks:       [mark(4.2, false, '1ª'), mark(7.2, false, 'D'), mark(9.2, true, 'H'),
			mark(13.2, false, 'D'), mark(16.2, true, 'T'), mark(19.2, true, 'D'),
			mark(21.2, true, 'A'), mark(24.5, true, 'B'), mark(26.2, true, 'D'), mark(28.2, true, 'T'),
			mark(31.2, true, 'N')]
		legend:      if es {
			'1ª primera sangre · D dragón · H heraldo · A Atakhan · B barón · T torre · N nexo'
		} else {
			'1st first blood · D dragon · H herald · A Atakhan · B baron · T tower · N nexus'
		}
		tiles:       [
			render.FactTile{if es { 'Primera sangre' } else { 'First blood' }, '4:12', if es {
				'Rojo · Hachazo'
			} else {
				'Red · Hachazo'
			}, false},
			render.FactTile{if es { 'Dragones' } else { 'Dragons' }, '3 – 2', if es {
				'Alma de océano'
			} else {
				'Ocean soul'
			}, false},
			render.FactTile{if es { 'Barón' } else { 'Baron' }, '24:30', if es {
				'+2.4K tras él'
			} else {
				'+2.4K after it'
			}, false},
			render.FactTile{if es { 'Tu impacto' } else { 'Your impact' }, '70% KP', if es {
				'26 de 37 kills'
			} else {
				'26 of 37 kills'
			}, true},
		]
	}
	write(out, 'match-3-${t.locale}.png', timeline.render(r) or { panic(err) })
}
