module render

import os
import time

const out_dir = os.getenv('ATREUS_RENDER_OUT') // set it to look at the cards

fn save(name string, img Image) {
	if out_dir != '' {
		os.mkdir_all(out_dir) or {}
		os.write_file(os.join_path(out_dir, name), img.png.bytestr()) or {}
	}
}

fn renderer() &Renderer {
	return new_renderer() or { panic(err) }
}

fn test_state_cards_render_in_both_languages() ! {
	r := renderer()
	cases := {
		'state-not-found-es.png': State{
			command: '/profile'
			kind:    .not_found
			label:   'Sin resultados'
			title:   'No encontramos ese Riot ID'
			body:    'Revisa el nombre y el #tag. ¿Quisiste decir Sombra Arcana#LAN o Sombra Arcana#LA1?'
			trace:   'Busca con /profile riot-id:nombre#tag'
		}
		'state-not-found-en.png': State{
			command: '/profile'
			kind:    .not_found
			label:   'No results'
			title:   "We couldn't find that Riot ID"
			body:    'Check the name and the #tag. Did you mean Sombra Arcana#LAN or Sombra Arcana#LA1?'
			trace:   'Search with /profile riot-id:name#tag'
		}
		'state-degraded-es.png':  State{
			command: '/profile'
			kind:    .degraded
			label:   'LAN · Servicio degradado'
			title:   'Riot no responde'
			body:    'Las APIs de Riot para LAN están fallando. Reintentamos en 30 s; mientras tanto te mostramos datos guardados de hace 12 min.'
			trace:   'Datos de caché · 21:30'
		}
		'state-no-data-en.png':   State{
			command: '/profile'
			kind:    .no_data
			label:   'Ranked · Season 2026'
			title:   'No ranked games yet'
			body:    'Sombra Arcana#LAN has not played ranked this season. Try /history for normal games.'
			trace:   'Sombra Arcana#LAN · Riot Games data · 21:31'
		}
	}
	for name, st in cases {
		svg := st.svg(r)
		assert svg.smallest_mono >= min_mono, '${name}: mono text under ${min_mono} px'
		assert svg.smallest_sans >= min_text, '${name}: text under ${min_text} px'
		img := st.render(r)!
		assert img.width == width && img.height == height_state
		save(name, img)
	}
}

// The longest Riot ID (16 + # + 5) and long translations are cut with an ellipsis, never drawn
// past their box.
fn test_long_text_is_cut_not_overlapping() ! {
	r := renderer()
	long_id := 'WWWWWWWWWWWWWWWW#WWWWW'
	title := TextStyle{
		size:   44
		weight: 700
	}
	cut := r.fonts.fit(long_id + ' ' + long_id, title, 600)
	assert cut.ends_with('…')
	assert r.fonts.width(cut, title) <= 600
	assert r.fonts.fit('Faker#KR1', title, 600) == 'Faker#KR1'
	st := State{
		command: '/profile'
		kind:    .not_found
		label:   'Sin resultados para ' + long_id + ' en ninguna de las regiones disponibles ahora mismo'
		title:   long_id + ' ' + long_id + ' ' + long_id
		body:    'palabra '.repeat(80)
		trace:   'Busca con /profile riot-id:nombre#tag '.repeat(5)
	}
	save('state-overflow.png', st.render(r)!)
	lines := r.fonts.face(TextStyle{ size: 22 }).wrap(st.body, 22, 1072, 2)
	assert lines.len == 2 && lines[1].ends_with('…')
	frame := Frame{
		command: '/profile'
		tabs:    ['Resumen muy largo de verdad', 'Clasificatorias', 'Campeones', 'Otra', 'Y otra más']
		meta:    'LAN · PARCHE 16.23'
		trace:   long_id
	}
	save('frame-tabs.png', r.png(frame.draw(r).str())!)
}

// Next to three tabs, a long queue name shrinks the metadata instead of losing the time.
fn test_long_metadata_is_not_cut() {
	r := renderer()
	tabs := ['Resumen', 'Marcador', 'Línea de tiempo']
	for queue in ['Solo/Dúo', 'Partida rápida', 'Uno para todos'] {
		meta := '${queue} · 31:24 · 59 min'
		out := Frame{
			command: '/partida'
			tabs:    tabs
			meta:    meta
		}.draw(r).str()
		for text in [...tabs, meta] {
			assert out.contains(text.to_upper()), text
		}
	}
}

fn test_widths_match_the_font() {
	r := renderer()
	// Mono: every character has the same advance.
	st := TextStyle{
		family: mono
		size:   20
	}
	assert r.fonts.width('iiii', st) == r.fonts.width('WWWW', st)
	// Sans: W is wider than i, and Spanish letters are measured, not guessed.
	sst := TextStyle{
		size: 20
	}
	assert r.fonts.width('W', sst) > r.fonts.width('i', sst)
	assert r.fonts.sans_regular.has(`ñ`) && r.fonts.sans_regular.has(`¿`)
}

fn test_svg_escapes_user_text() {
	mut s := new_svg(10, 10)
	s.text(0, 0, '</text><script>x</script>&\x01')
	out := s.str()
	assert !out.contains('<script>')
	assert out.contains('&lt;/text&gt;') && out.contains('&amp;')
}

fn test_cut_with_an_image() ! {
	r := renderer()
	// A drawing stands in for a splash in tests; real cards point at Data Dragon files (#20).
	splash := 'data:image/svg+xml;utf8,' + '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10" fill="#3355aa"/><circle cx="6" cy="4" r="3" fill="#aa3366"/></svg>'.replace('#',
		'%23').replace('"', "'")
	s := Frame{
		command: '/profile'
		tabs:    ['Resumen', 'Clasificatorias', 'Campeones']
		meta:    'LAN · Parche 16.23'
		trace:   'Sombra Arcana#LAN · Datos de Riot Games · 02 dic 21:31'
		splash:  splash
	}.draw(r)
	img := r.png(s.str())!
	assert img.height == height_default
	save('frame-cut.png', img)
}

fn test_emblems_are_cropped_to_a_square() ! {
	r := renderer()
	// A 1280 × 720 canvas with a 100 × 50 shape off-center, like CommunityDragon's emblems.
	src := r.png('<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="720"><rect x="700" y="300" width="100" height="50" fill="#33aa66"/></svg>')!
	out := r.crop_emblem(src.png)!
	w, h := png_size(out)
	assert w == emblem_size && h == emblem_size
	save('emblem-crop.png', Image{
		png:    out
		width:  w
		height: h
	})
	dst := os.join_path(os.temp_dir(), 'atreus-emblem-test.png')
	r.prepare_image('emblem', src.png, dst)!
	assert os.read_bytes(dst)! == out
	os.rm(dst)!
}

// The /link card (#25): the target icon with its ring, the icon number and the time left, and a
// blank tile when the current icon could not be fetched.
fn test_link_card() ! {
	r := new_renderer()!
	card := LinkCard{
		riot_id:      'Sombra <Arcana>#LAN'
		meta:         'Step 1 of 2 · Expires in 5 min'
		title:        'Verify your account'
		steps:        ['One', 'Two', 'Three']
		now_label:    'Your icon now'
		target_label: 'Equip this'
		icon_word:    'Icon'
		expires:      'Expires in'
		trace:        'We only check the icon'
		icon_id:      23
		left:         292 * time.second
	}
	svg := card.svg(r).str()
	assert svg.contains('#23') && svg.contains('4:52')
	assert svg.contains('stroke-width="6"'), 'the violet ring'
	assert svg.contains('Sombra &lt;Arcana&gt;#LAN'), 'escaped'
	assert !svg.contains('href=""'), 'no empty images: blank tiles instead'
	img := card.render(r)!
	assert img.width == 1200 && img.height == 675
	last := LinkCard{
		...card
		left: 9 * time.second
	}.svg(r).str()
	assert last.contains('0:09')
}

fn test_profile_cards() ! {
	r := new_renderer()!
	tabs := ProfileTabs{
		labels: ['Summary', 'Ranked', 'Champions']
		meta:   'KR · PATCH 16.24'
		trace:  'trace'
	}
	solo := RankView{
		queue:   'Solo/Duo'
		tier:    'Emerald II'
		lp:      '67'
		lp_unit: 'LP'
		record:  '142W · 118L'
		winrate: '54.6%'
		wins:    142
		losses:  118
	}
	champ := ChampionStat{
		name:     '<Ahri>'
		points:   '412k'
		games:    '9'
		winrate:  0.61
		wr_label: '61%'
		kda:      '3.8'
		cs_min:   '8.1'
		mastery:  'M10'
		main:     true
	}
	summary := ProfileSummary{
		tabs:        tabs
		level:       'Lv 412'
		name:        'Sombra'
		tag:         '#LAN'
		rank:        solo
		mastery:     [champ, champ, champ, champ]
		form:        []bool{len: 14, init: index % 3 != 0}
		form_record: '7W 3L'
	}
	svg := summary.svg(r)
	text := svg.str()
	assert text.count('height="46" rx="4"') == 10, 'ten pills at most'
	assert text.contains('&lt;Ahri&gt;') == false, 'page 1 shows squares, not names'
	assert !text.contains('href=""'), 'blank tiles, never empty images'
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	ranked := ProfileRanked{
		tabs:  tabs
		solo:  solo
		flex:  RankView{
			queue:    'Flex'
			tier:     'Unranked'
			unranked: true
		}
		graph: LpGraph{
			values: [2120.0, 2240, 2334, 2267]
			guides: [Guide{2100, 'E3'}, Guide{2200, 'E2'}, Guide{2300, 'E1'}]
			peak:   'Peak: Emerald I · 34 LP'
		}
	}
	rs := ranked.svg(r)
	assert rs.str().contains('Peak: Emerald I') && rs.str().contains('E3')
	assert rs.str().count('<circle') == 2 + 2, 'peak, today and a ring for each queue without an emblem'
	assert rs.smallest_mono >= min_mono && rs.smallest_sans >= min_text
	empty := ProfileRanked{
		...ranked
		graph: LpGraph{
			values: [2120.0]
			empty:  'History starts with /link'
		}
	}.svg(r).str()
	assert empty.contains('History starts with /link') && !empty.contains('Peak')
	champions := ProfileChampions{
		tabs:    tabs
		headers: ['Champion', 'Games', 'Win rate', 'KDA', 'CS/min', 'Mastery']
		main:    'Main'
		rows:    []ChampionStat{len: 9, init: champ}
	}
	cs := champions.svg(r)
	assert cs.str().count('&lt;Ahri&gt;') == 7, 'seven rows at most, names escaped'
	assert cs.smallest_mono >= min_mono && cs.smallest_sans >= min_text
	for img in [summary.render(r)!, ranked.render(r)!, champions.render(r)!] {
		assert img.width == 1200 && img.height == 675
	}
}

fn test_rank_card() ! {
	r := new_renderer()!
	card := RankCard{
		meta:   'All queues · KR'
		trace:  'trace'
		hero:   RankView{
			queue:   'Solo/Duo'
			tier:    'Master'
			lp:      '287'
			lp_unit: 'LP'
			record:  '61W · 44L'
			winrate: '58.1%'
			wins:    61
			losses:  44
		}
		others: [RankView{
			queue:    'Flex'
			tier:     'Unranked'
			unranked: true
		}, RankView{
			queue:    'Arena'
			tier:     'Unranked'
			unranked: true
		}]
		none:   '—'
	}
	svg := card.svg(r)
	assert svg.str().count('—') == 2
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := card.render(r)!
	assert img.width == 1200 && img.height == height_rank
	one := RankCard{
		...card
		others: []
	}.svg(r).str()
	assert !one.contains('Arena')
}

fn rank_up_card(kind RankUpKind) RankUpCard {
	emblem := os.getenv('ATREUS_EMBLEM') // a cropped emblem file, to look at the preview
	return RankUpCard{
		kind:    kind
		channel: '#ascensos'
		label:   if kind == .demotion { 'Descenso' } else { '¡Ascenso!' }
		player:  'Sombra Arcana'
		tier:    if kind == .demotion { 'Esmeralda I' } else { 'Diamante IV' }
		from:    if kind == .demotion {
			'desde Diamante IV · 0 LP'
		} else {
			'desde Esmeralda I · 100 LP'
		}
		emblem:  emblem
		glow:    tier_color('DIAMOND')
		ladder:  if kind == .demotion {
			[LadderStep{'Esmeralda I', 'hace 12 días'}, LadderStep{'Diamante IV', 'hace 3 días'},
				LadderStep{'Esmeralda I', 'hoy'}]
		} else {
			[LadderStep{'Esmeralda III', 'hace 15 días'}, LadderStep{'Esmeralda II', 'hace 9 días'},
				LadderStep{'Esmeralda I', 'hace 4 días'}, LadderStep{'Diamante IV', 'hoy'}]
		}
		week:    '23 partidas · 16V 7D · 69.6% esta semana'
		trace:   '@Sombra Arcana · Solo/Dúo · LAN'
	}
}

fn test_rank_up_card() ! {
	r := renderer()
	up := rank_up_card(.promotion)
	svg := up.svg(r)
	text := svg.str()
	// The last three steps of the climb; the oldest is dropped.
	assert text.contains('Esmeralda II') && !text.contains('Esmeralda III')
	assert text.contains(coral) && text.contains('radialGradient')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := up.render(r)!
	assert img.width == 1200 && img.height == height_default
	save('rank-up.png', img)
	// A demotion: no glow, no coral pill or step (the logo keeps its chevron), a red chevron.
	down := rank_up_card(.demotion)
	dtext := down.svg(r).str()
	assert !dtext.contains('radialGradient') && dtext.contains(loss)
	assert dtext.count(coral) == text.count(coral) - 2, 'the pill and the current step'
	save('rank-down.png', down.render(r)!)
	// A long apex tier shrinks instead of being cut.
	gm := RankUpCard{
		...up
		tier: 'Gran Maestro'
	}.svg(r).str()
	assert gm.contains('>Gran Maestro<')
	assert tier_color('grandmaster') != violet && tier_color('UNRANKED') == violet
}

// A leaderboard of the design's sample players. With ATREUS_STATIC set to a synced store, the
// preview gets the real emblems, splash art and squares.
fn board_card() LeaderboardCard {
	st := os.getenv('ATREUS_STATIC')
	img := fn [st] (path string) string {
		return if st == '' { '' } else { os.join_path(st, path) }
	}
	sq := fn [img] (c string) string {
		return img('16.24.1/img/champion/${c}.png')
	}
	return LeaderboardCard{
		command: '/leaderboard'
		meta:    'Solo/Dúo · semana 48'
		title:   'La Grieta de los Panas'
		sub:     '24 jugadores rastreados · cambio vs semana anterior'
		podium:  [
			BoardEntry{1, 'Cadenas Rotas', 'Maestro', '287 LP', '', '', .same, '= pos', img('emblems/master.png'), img('splash/Yasuo_0.jpg'), ''},
			BoardEntry{2, 'Puño Ciego', 'Maestro', '120 LP', '', '', .up, '+3', img('emblems/master.png'), img('splash/LeeSin_0.jpg'), ''},
			BoardEntry{3, 'Sombra Arcana', 'Diamante IV', '0 LP', '', '', .up, '+5', img('emblems/diamond.png'), img('splash/Ahri_0.jpg'), ''},
		]
		rows:    [
			BoardEntry{4, 'Pólvora', '', '', 'Diamante IV · 0 LP', 'WR 61%', .down, '-1', '', '', sq('Jinx')},
			BoardEntry{5, 'Farol Verde', '', '', 'Esmeralda I · 88 LP', 'WR 58%', .up, '+2', '', '', sq('Thresh')},
			BoardEntry{6, 'Raíz Torcida', '', '', 'Esmeralda II · 40 LP', 'WR 52%', .down, '-2', '', '', sq('Ivern')},
			BoardEntry{7, 'Muralla', '', '', 'Esmeralda III · 71 LP', 'WR 49%', .same, '=', '', '', sq('Braum')},
			BoardEntry{8, 'Hachazo', '', '', 'Platino I · 34 LP', 'WR 55%', .new, 'nuevo', '', '', sq('Darius')},
		]
		empty:   'Nadie de este servidor está clasificado todavía.'
		trace:   'Se publica cada lunes 09:00 UTC · /leaderboard para verlo cuando quieras'
	}
}

fn test_leaderboard_card() ! {
	r := renderer()
	c := board_card()
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Cadenas Rotas') && text.contains('Hachazo')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_leaderboard
	save('leaderboard.png', img)
	// A next page is rows only; an empty board says so.
	next := LeaderboardCard{
		...c
		podium: []
	}.svg(r).str()
	assert !next.contains('Cadenas Rotas') && next.contains('Pólvora')
	empty := LeaderboardCard{
		...c
		podium: []
		rows:   []
	}.svg(r).str()
	assert empty.contains('clasificado todavía')
}

fn panel_card() LivePanelCard {
	st := os.getenv('ATREUS_STATIC')
	sq := fn [st] (c string) string {
		return if st == '' { '' } else { os.join_path(st, '16.24.1/img/champion/${c}.png') }
	}
	return LivePanelCard{
		channel:      '#en-vivo'
		updated:      'Actualizado 21:42'
		title:        '3 jugando ahora'
		playing_now:  true
		playing:      [
			PanelGame{'Sombra Arcana', 'Solo/Dúo', '12:40', sq('Ahri'), true},
			PanelGame{'Puño Ciego', 'Solo/Dúo', '27:05', sq('LeeSin'), false},
			PanelGame{'Pólvora · Farol Verde', 'Flex · dúo', '03:18', sq('Jinx'), false},
		]
		recent_label: 'Hace poco'
		recent:       [
			PanelResult{'Sombra Arcana', 'Victoria · Esmeralda II 67 LP', '+20', true, sq('Thresh')},
			PanelResult{'Hachazo', 'Derrota · Platino II 12 LP', '-18', false, sq('Darius')},
			PanelResult{'Cadenas Rotas', 'Victoria · Maestro 287 LP', '+14', true, sq('Lux')},
		]
		empty:        'Nadie terminó una partida en las últimas 24 horas'
		trace:        'Se actualiza solo · 8 cuentas seguidas'
	}
}

fn test_live_panel_card() ! {
	r := renderer()
	c := panel_card()
	assert panel_results(3) == 3 && panel_results(1) == 5 && panel_results(0) == 7
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Pólvora · Farol Verde') && text.contains('27:05')
	assert text.contains('Derrota · Platino II 12 LP') && text.contains(coral)
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_default
	save('live-panel.png', img)
	// Nobody playing: a dim dot, and the results move up; no results says so.
	quiet := LivePanelCard{
		...c
		title:       'Nadie juega ahora'
		playing_now: false
		playing:     []
		recent:      []
	}
	q := quiet.svg(r).str()
	assert q.contains('últimas 24 horas') && !q.contains('27:05')
	assert q.count(coral) == 1, 'only the logo'
	save('live-panel-quiet.png', quiet.render(r)!)
}

fn recap_card() RecapCard {
	st := os.getenv('ATREUS_STATIC')
	sq := fn [st] (c string) string {
		return if st == '' { '' } else { os.join_path(st, '16.24.1/img/champion/${c}.png') }
	}
	return RecapCard{
		command:    'La Grieta de los Panas'
		meta:       'Semana 48 · 23 – 29 nov'
		title:      'La semana en la Grieta'
		tiles:      [
			RecapTile{'Más subió', '+142 LP', 'Sombra Arcana', sq('Ahri'), .climb},
			RecapTile{'Más partidas', '61', 'Pólvora', sq('Jinx'), .plain},
			RecapTile{'Mejor KDA', '5.8', 'Farol Verde', sq('Thresh'), .plain},
			RecapTile{'Racha trágica', '7 D seguidas', 'Hachazo', sq('Darius'), .tilt},
		]
		race_label: 'Carrera de LP · ganados esta semana'
		race:       [
			RaceBar{'Sombra Arcana', 142, sq('Ahri')},
			RaceBar{'Cadenas Rotas', 96, sq('Yasuo')},
			RaceBar{'Farol Verde', 71, sq('Thresh')},
			RaceBar{'Puño Ciego', 38, sq('LeeSin')},
			RaceBar{'Pólvora', -12, sq('Jinx')},
			RaceBar{'Hachazo', -64, sq('Darius')},
		]
		empty:      'Nadie jugó clasificatorias esta semana'
		trace:      'Cada lunes 09:00 UTC · resumen diario a las 23:00 UTC'
	}
}

fn test_recap_card() ! {
	r := renderer()
	c := recap_card()
	assert recap_height(recap_week_rows) == 800
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('+142') && text.contains('-64') && text.contains('7 D seguidas')
	assert text.contains('<rect x="${width - margin - recap_tile_w:.0f}" y="166"'), 'the last tile ends at the margin'
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == 800
	save('recap-week.png', img)
	// The daily recap: fewer rows, a shorter card.
	day := RecapCard{
		...c
		meta:       'Martes 9 dic'
		title:      'El día en la Grieta'
		race_label: 'Carrera de LP · ganados hoy'
		race:       c.race[..3]
	}
	dimg := day.render(r)!
	assert dimg.height == recap_height(3) && dimg.height < 800
	save('recap-day.png', dimg)
	empty := RecapCard{
		...c
		race: []
	}.svg(r).str()
	assert empty.contains('Nadie jugó')
	// The pair of the week adds a strip.
	sq := c.tiles.map(it.square)
	paired := RecapCard{
		...c
		pair: RecapPair{'Rivalidad de la semana', 'Sombra Arcana', 'WWWWWWWWWWWWWWWW', sq[0], sq[3], '4 – 3'}
	}
	ps := paired.svg(r)
	assert ps.str().contains('4 – 3') && ps.str().contains('Sombra Arcana</text>')
	assert !ps.str().contains('WWWWWWWWWWWWWWWW'), 'a long name is cut'
	assert ps.smallest_mono >= min_mono && ps.smallest_sans >= min_text
	pimg := paired.render(r)!
	assert pimg.height == 800 + recap_pair_room
	save('recap-week-pair.png', pimg)
}

fn moment_card() MomentCard {
	st := os.getenv('ATREUS_STATIC')
	sq := fn [st] (c string) string {
		return if st == '' { '' } else { os.join_path(st, '16.24.1/img/champion/${c}.png') }
	}
	return MomentCard{
		server: 'La Grieta de los Panas'
		meta:   'Solo/Dúo · 32:10'
		tone:   .versus
		label:  'Duelo en mid'
		left:   MomentSide{
			result: 'Victoria'
			won:    true
			rows:   [MomentRow{'Sombra Arcana', '9/2/7 · Ahri', sq('Ahri')}]
		}
		right:  MomentSide{
			result: 'Derrota'
			rows:   [MomentRow{'Cadenas Rotas', '3/8/4 · Yasuo', sq('Yasuo')}]
		}
		score:  '5 – 3'
		under:  'Cara a cara'
		note:   '3.ª victoria esta semana'
		trace:  'Partidas seguidas del último año · cara a cara en /privacidad'
	}
}

fn test_moment_card() ! {
	r := renderer()
	c := moment_card()
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('DUELO EN MID') && text.contains('5 – 3') && text.contains('9/2/7 · AHRI')
	assert text.contains('3.ª victoria') && text.contains('VICTORIA') && text.contains('DERROTA')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_moment
	save('moment-versus.png', img)
	// Five a side, long names and a long record still fit; a sixth row is not drawn.
	long := MomentRow{'WWWWWWWWWWWWWWWW', '99/99/99 · Aurelion Sol', ''}
	full := MomentCard{
		...c
		left:  MomentSide{
			...c.left
			rows: []MomentRow{len: 6, init: long}
		}
		right: MomentSide{
			...c.right
			rows: []MomentRow{len: 5, init: long}
		}
		score: '1,234V 1,234D'
		note:  ''
	}
	fs := full.svg(r).str()
	assert !fs.contains('WWWWWWWWWWWWWWWW') && fs.count('99/99/99') == 10
	save('moment-full.png', full.render(r)!)
}

fn test_duo_card() ! {
	r := renderer()
	row := DuoRow{
		name:     'Farol Verde'
		sub:      'Soporte · Esmeralda II'
		together: DuoReason{'8V · 4D', '67%', true}
		roles:    DuoReason{'ADC + Soporte', '', true}
		rank:     DuoReason{'2 divisiones', '', true}
		last:     '3 h'
	}
	c := DuoCard{
		command: '/dúo'
		meta:    'Solo/Dúo'
		title:   'Dúos para Pólvora'
		sub:     'Esmeralda IV · ADC'
		heads:   DuoHeads{'Juntos', 'Roles', 'Distancia', 'Jugó'}
		rows:    []DuoRow{len: 6, init: row}
		trace:   'Partidas y rangos que guardó el seguimiento'
	}
	svg := c.svg(r)
	text := svg.str()
	assert text.count('Farol Verde') == duo_rows, 'a sixth row is not drawn'
	assert text.contains('ADC + Soporte') && text.contains('8V · 4D')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	// The emblem stays between the name and the next column.
	crest := DuoCard{
		...c
		rows: [DuoRow{ ...row, emblem: 'crest.png' }]
	}.svg(r).str().all_before('href="crest.png"').all_after_last('<image ')
	left := crest.find_between('x="', '"').f64()
	assert left > 400 && left + crest.find_between('width="', '"').f64() < duo_together_x
	img := c.render(r)!
	assert img.width == 1200 && img.height == duo_height(duo_rows)
	save('duo.png', img)
	long := DuoCard{
		...c
		rows: [DuoRow{ ...row, name: 'WWWWWWWWWWWWWWWW', sub: 'Soporte · Gran Maestro con rango largo' }]
	}
	assert !long.svg(r).str().contains('WWWWWWWWWWWWWWWW')
	nobody := DuoCard{
		...c
		rows:  []
		empty: 'Nadie de este servidor aceptó todavía aparecer aquí.'
		hint:  'Se activa en /privacidad.'
	}
	empty := nobody.render(r)!
	assert empty.height == duo_height(0)
	save('duo-empty.png', empty)
}

fn graph_card() LpGraphCard {
	from := i64(1_756_684_800) // 1 Sep 2025
	day := i64(86400)
	// A climb from Platinum I to Diamond IV and back a little, one point every two days.
	mut points := []GraphPoint{}
	for i in 0 .. 45 {
		trend := 1580.0 + f64(i) * 21
		wiggle := if i % 3 == 1 { -35.0 } else { 0.0 }
		v := if i > 37 { 2420.0 - f64(i - 37) * 28 } else { trend + wiggle }
		points << GraphPoint{from + 4 * day + i64(i) * 2 * day, v}
	}
	return LpGraphCard{
		command: '/graph lp'
		meta:    'Solo/Dúo · 90 días'
		name:    'Sombra Arcana'
		pills:   ['+312 LP netos', 'Pico: Diamante IV', '214 partidas']
		points:  points
		from:    from
		to:      from + 98 * day
		bands:   [
			GraphBand{1200, 1600, 'PLATINUM', 'Platino'},
			GraphBand{1600, 2000, 'EMERALD', 'Esmeralda'},
			GraphBand{2000, 2400, 'DIAMOND', 'Diamante'},
			GraphBand{2800, 1e9, 'MASTER', 'Maestro'},
		]
		peak:    'Diamante IV'
		marks:   [GraphMark{1, 'Esmeralda IV'}]
		ticks:   [GraphTick{from, 'Sep'}, GraphTick{from + 30 * day, 'Oct'},
			GraphTick{from + 61 * day, 'Nov'}, GraphTick{from + 91 * day, 'Dic'}]
		empty:   'Atreus no tiene historial de LP de este jugador todavía'
		trace:   'Instantáneas de LP guardadas por Atreus en cada cambio'
	}
}

fn test_graph_card() ! {
	r := renderer()
	c := graph_card()
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('+312 LP NETOS') && text.contains('ESMERALDA') && text.contains('DIAMANTE IV')
	assert !text.contains('MAESTRO'), 'a band outside the range is not drawn'
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_default
	save('graph-lp.png', img)
	empty := LpGraphCard{
		...c
		points: c.points[..1]
	}.svg(r).str()
	assert empty.contains('todavía') && !empty.contains('<circle')
}

fn scout_card() ScoutCard {
	st := os.getenv('ATREUS_STATIC')
	img := fn [st] (path string) string {
		return if st == '' { '' } else { os.join_path(st, path) }
	}
	sq := fn [img] (c string) string {
		return img('16.24.1/img/champion/${c}.png')
	}
	return ScoutCard{
		command:   '/scout'
		meta:      '5 jugadores · LAN'
		title:     'Los Cinco Cuervos'
		sub:       'Promedio Diamante IV · 58% WR últimas 20'
		headers:   ['Rol · jugador', 'Rango', 'Más jugados', 'Etiqueta']
		rows:      [
			ScoutRow{'Top', 'Muralla', img('emblems/emerald.png'), 'E1 · 45 LP', [
				sq('KSante'),
				sq('Darius'),
				sq('Garen'),
			], '9 · 4 · 2', '', .coral, ''},
			ScoutRow{'Jungla', 'Puño Ciego', img('emblems/master.png'), 'M · 120 LP', [
				sq('LeeSin'),
				sq('Viego'),
				sq('Zed'),
			], '14 · 4 · 2', 'One-trick', .coral, ''},
			ScoutRow{'Mid', 'Vacío', img('emblems/diamond.png'), 'D3 · 22 LP', [
				sq('Syndra'),
				sq('Lux'),
				sq('Ahri'),
			], '8 · 6 · 3', 'En racha', .green, ''},
			ScoutRow{'ADC', 'Cuervo Azul', '', '', [], '', '', .coral, 'Sin datos'},
			ScoutRow{'Support', 'Ancla Pesada', img('emblems/platinum.png'), 'P1 · 90 LP', [
				sq('Blitzcrank'),
				sq('Leona'),
				sq('Rakan'),
			], '10 · 5 · 2', 'Agresivo', .violet, ''},
		]
		ban_label: 'Bans sugeridos'
		bans:      [ScoutBan{sq('LeeSin'), '14 partidas, 62%'},
			ScoutBan{sq('Syndra'), 'en racha de 6'}, ScoutBan{sq('Blitzcrank'), 'su principal'}]
		trace:     '5 Riot IDs · últimas 20 partidas por jugador · 1 incompleto'
	}
}

fn test_scout_card() ! {
	r := renderer()
	c := scout_card()
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Puño Ciego') && text.contains('Sin datos') && text.contains('ONE-TRICK')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_scout
	save('scout.png', img)
}

fn teams_card() TeamsCard {
	st := os.getenv('ATREUS_STATIC')
	em := fn [st] (tier string) string {
		return if st == '' { '' } else { os.join_path(st, 'emblems/${tier}.png') }
	}
	return TeamsCard{
		command: '/teams'
		meta:    'Personalizada · 10 jugadores'
		title:   'Equipos equilibrados'
		pill:    'Diferencia 1.4%'
		close:   true
		columns: [
			TeamColumn{'Equipo 1', '9,214', [
				TeamRow{'Top', 'Muralla', em('emerald'), '1,842', false},
				TeamRow{'Jungla', 'Puño Ciego', em('master'), '2,310', false},
				TeamRow{'Mid', 'Sombra Arcana', em('emerald'), '1,905', true},
				TeamRow{'ADC', 'Pólvora', em('diamond'), '2,020', false},
				TeamRow{'Soporte', 'Ancla Pesada', em('gold'), '1,137', false},
			]},
			TeamColumn{'Equipo 2', '9,086', [
				TeamRow{'Top', 'Hachazo', em('platinum'), '1,650', false},
				TeamRow{'Jungla', 'Raíz Torcida', em('emerald'), '1,880', false},
				TeamRow{'Mid', 'Cadenas Rotas', em('master'), '2,350', false},
				TeamRow{'ADC', 'Niebla', em('emerald'), '1,796', false},
				TeamRow{'Soporte', 'Farol Verde', em('emerald'), '1,410', false},
			]},
		]
		why:     '9 de 10 en su rol preferido · Ancla Pesada pidió ADC'
		trace:   'Puntuación: rango y últimas 10 partidas · el menú muestra otros repartos'
	}
}

fn test_teams_card() ! {
	r := renderer()
	c := teams_card()
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Sombra Arcana') && text.contains('9,214') && text.contains('DIFERENCIA 1.4%')
	assert text.contains(blue_team) && text.contains(red_team)
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_default
	save('teams.png', img)
}

// The statistics cards (#56, #57, #58), with the designs' sample data.
fn stat_img(path string) string {
	st := os.getenv('ATREUS_STATIC')
	return if st == '' { '' } else { os.join_path(st, path) }
}

fn stat_sq(c string) string {
	return stat_img('16.24.1/img/champion/${c}.png')
}

fn stat_item(id int) string {
	return stat_img('16.24.1/img/item/${id}.png')
}

fn stat_rune(path string) string {
	return stat_img('16.24.1/img/perk-images/Styles/${path}.png')
}

fn tier_list_card() TierListCard {
	return TierListCard{
		tabs:   ['Top', 'Jungla', 'Mid', 'ADC', 'Support']
		active: 2
		meta:   'Esmeralda+ · 16.23'
		rows:   [
			TierRow{0, 'S+', [TierChamp{stat_sq('Ahri'), '53.4%', 53.4},
				TierChamp{stat_sq('Syndra'), '52.9%', 52.9}]},
			TierRow{1, 'S', [TierChamp{stat_sq('Lux'), '52.1%', 52.1},
				TierChamp{stat_sq('Viktor'), '51.8%', 51.8},
				TierChamp{stat_sq('Sylas'), '51.5%', 51.5}]},
			TierRow{2, 'A', [TierChamp{stat_sq('Akali'), '50.9%', 50.9},
				TierChamp{stat_sq('Zed'), '50.6%', 50.6}, TierChamp{stat_sq('Ambessa'), '50.4%', 50.4},
				TierChamp{stat_sq('Yone'), '50.1%', 50.1}]},
			TierRow{3, 'B', [TierChamp{stat_sq('Lucian'), '49.2%', 49.2},
				TierChamp{stat_sq('Garen'), '48.8%', 48.8}, TierChamp{stat_sq('Annie'), '48.7%', 48.7},
				TierChamp{stat_sq('Azir'), '48.5%', 48.5}, TierChamp{stat_sq('Anivia'), '48.1%', 48.1},
				TierChamp{stat_sq('Akshan'), '47.9%', 47.9},
				TierChamp{stat_sq('Aurora'), '47.2%', 47.2}]},
		]
		more:   '+{n}'
		empty:  'Todavía no hay partidas suficientes'
		trace:  'Muestra: 412,380 partidas mid Esmeralda+ · mínimo 1,000 por campeón'
	}
}

fn test_tier_list_card() ! {
	r := renderer()
	c := tier_list_card()
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('S+') && text.contains('53.4%') && text.contains('+2')
	assert text.contains('MÍNIMO 1,000 POR CAMPEÓN') && text.contains('16.23')
	assert !text.contains('47.9%') && !text.contains('47.2%') // in the +2
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_tierlist
	save('tierlist.png', img)
	empty := TierListCard{
		...c
		rows: []
	}.svg(r).str()
	assert empty.contains('Todavía no hay partidas suficientes')
}

fn test_bans_card() ! {
	r := renderer()
	names := ['Zed', 'Yone', 'Darius', 'Samira', 'LeeSin', 'Akshan', 'Vayne', 'Akali', 'Ambessa',
		'Aurora']
	rates := ['38%', '31%', '24%', '22%', '19%', '17%', '15%', '14%', '9%', '8%']
	c := BansCard{
		meta:  'Esmeralda+ · 16.23'
		title: 'Los más baneados'
		tiles: []BanTile{len: 10, init: BanTile{stat_sq(names[index]), rates[index]}}
		empty: 'Todavía no hay partidas suficientes'
		trace: 'Muestra: 2.06 M partidas Esmeralda+ · /best para los más fuertes'
	}
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('#1') && text.contains('#10') && text.contains('38%')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_bans
	save('bans.png', img)
}

fn test_best_card() ! {
	r := renderer()
	c := BestCard{
		meta:  'Esmeralda+ · 16.23'
		title: 'Los más fuertes en mid'
		tiles: [
			BestTile{stat_sq('Ahri'), 'Ahri', 0, 'S+', '53.4%', 53.4, 'Pick 12.1%', '49.8K partidas'},
			BestTile{stat_sq('Syndra'), 'Syndra', 0, 'S+', '52.9%', 52.9, 'Pick 8.4%', '34.6K partidas'},
			BestTile{stat_sq('Lux'), 'Lux', 1, 'S', '52.1%', 52.1, 'Pick 6.0%', '24.7K partidas'},
			BestTile{stat_sq('Viktor'), 'Viktor', 1, 'S', '51.8%', 51.8, 'Pick 7.2%', '29.7K partidas'},
			BestTile{stat_sq('Sylas'), 'Sylas', 1, 'S', '51.5%', 51.5, 'Pick 9.9%', '40.8K partidas'},
		]
		trace: 'Muestra: 412,380 partidas mid Esmeralda+ · mínimo 1,000 por campeón'
	}
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Syndra') && text.contains('PICK 12.1%') && text.contains('49.8K PARTIDAS')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.height == height_bans
	save('best.png', img)
}

fn build_tabs() BuildTabs {
	return BuildTabs{
		labels: ['Resumen', 'Runas', 'Matchups']
		meta:   'Parche 16.23 · Esmeralda+'
		splash: stat_img('splash/Jinx_0.jpg')
		trace:  'Estadísticas propias de Atreus · Esmeralda+ · LAN'
	}
}

fn test_build_summary_card() ! {
	r := renderer()
	c := BuildSummary{
		tabs:        build_tabs()
		name:        'Jinx'
		sub:         'ADC · 41.2K partidas analizadas'
		tier:        1
		tier_label:  'S'
		stats:       [BuildStat{'Victoria', '52.4%', win}, BuildStat{'Selección', '18.1%', ''},
			BuildStat{'Baneo', '9.3%', coral}]
		path_label:  'Ruta principal'
		path:        [BuildItem{stat_item(3085), '1.º', 'Huracán de Runaan'},
			BuildItem{stat_item(3031), '2.º', 'Filo Infinito'},
			BuildItem{stat_item(3046), '3.º', 'Bailarín Espectral'}]
		path_note:   'Victoria con esta ruta · 56.8%'
		skill_label: 'Orden de habilidades'
		skills:      'QWEQQRQWQWRWWEE'
		priority:    'Q > W > E'
		prio_label:  'Prioridad'
		hard_label:  'Difícil contra'
		hard:        [stat_sq('Draven'), stat_sq('Samira'), stat_sq('Caitlyn')]
		missing:     'Todavía no hay partidas suficientes'
	}
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Jinx') && text.contains('52.4%') && text.contains('Q &gt; W &gt; E')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.width == 1200 && img.height == height_build
	save('build-1-summary.png', img)
	thin := BuildSummary{
		...c
		path:   []
		skills: ''
	}.svg(r).str()
	assert thin.contains('Todavía no hay partidas suficientes')
}

fn test_build_runes_card() ! {
	r := renderer()
	row := fn (names []string, chosen int, label string) RuneRow {
		return RuneRow{
			runes: []RuneChoice{len: names.len, init: RuneChoice{stat_rune(names[index]), index == chosen}}
			name:  label
		}
	}
	c := BuildRunes{
		tabs:         build_tabs()
		name:         'Jinx'
		headline:     'Página más ganadora · 53.1% · usada en 41%'
		primary:      RuneTreeView{stat_rune('7201_Precision'), 'Precisión', [
			row(['Precision/PressTheAttack/PressTheAttack', 'Precision/LethalTempo/LethalTempoTemp',
				'Precision/FleetFootwork/FleetFootwork', 'Precision/Conqueror/Conqueror'], 1, 'Cadencia Letal'),
			row(['Precision/AbsorbLife/AbsorbLife', 'Precision/Triumph',
				'Precision/PresenceOfMind/PresenceOfMind'],
				1, 'Triunfo'),
			row(['Precision/LegendAlacrity/LegendAlacrity', 'Precision/LegendHaste/LegendHaste',
				'Precision/LegendBloodline/LegendBloodline'], 0, 'Leyenda: Presteza'),
			row(['Precision/CoupDeGrace/CoupDeGrace', 'Precision/CutDown/CutDown'], 1, 'Golpe de Gracia'),
		]}
		secondary:    RuneTreeView{stat_rune('7203_Whimsy'), 'Inspiración', [
			row(['Inspiration/MagicalFootwear/MagicalFootwear'], 0, 'Calzado Mágico'),
			row(['Inspiration/CosmicInsight/CosmicInsight'], 0, 'Perspicacia Cósmica'),
		]}
		shards_label: 'Fragmentos'
		shards:       ['VA', 'ADP', 'VIDA']
		spells_label: 'Hechizos · 92%'
		spells:       [stat_img('16.24.1/img/spell/SummonerFlash.png'),
			stat_img('16.24.1/img/spell/SummonerHeal.png')]
		start_label:  'Inicio'
		start:        [stat_item(1055), stat_item(2003)]
		boots_label:  'Botas'
		boots:        stat_item(3006)
		alt_label:    'Alternativa'
		alt:          'Ataque Intensificado + Brujería · 51.9% · usada en 12%'
		missing:      'Todavía no hay partidas suficientes'
	}
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Cadencia') && text.contains('Calzado Mágico') && text.contains('ALTERNATIVA')
	assert svg.smallest_mono >= 11 && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.height == height_build
	save('build-2-runes.png', img)
}

fn matchups_card() MatchupsCard {
	mrow := fn (c string, rate string, games string, role string) MatchRow {
		return MatchRow{stat_sq(c), c, role, rate, games}
	}
	return MatchupsCard{
		tabs:       build_tabs()
		active:     2
		square:     stat_sq('Jinx')
		name:       'Jinx'
		sub:        'ADC · winrate según el rival de línea'
		head:       'WR · partidas'
		columns:    [
			MatchColumn{'Difícil contra', loss, [
				mrow('Draven', '46.1%', '1.9K partidas', 'ADC'),
				mrow('Samira', '47.0%', '2.4K partidas', 'ADC'),
				mrow('Caitlyn', '47.8%', '5.1K partidas', 'ADC'),
				mrow('Lucian', '48.3%', '3.3K partidas', 'ADC'),
				mrow('Vayne', '48.9%', '2.0K partidas', 'ADC'),
			]},
			MatchColumn{'Fácil contra', win, [
				mrow('Ashe', '55.2%', '2.8K partidas', 'ADC'),
				mrow('Varus', '54.6%', '2.2K partidas', 'ADC'),
				mrow('Ezreal', '54.1%', '6.0K partidas', 'ADC'),
			]},
			MatchColumn{'Mejor con', violet, [
				mrow('Lulu', '56.0%', '3.1K partidas', 'Support'),
				mrow('Milio', '55.4%', '2.6K partidas', 'Support'),
				mrow('Nami', '54.2%', '3.9K partidas', 'Support'),
				mrow('Thresh', '52.1%', '6.8K partidas', 'Support'),
				mrow('Leona', '51.7%', '4.4K partidas', 'Support'),
			]},
		]
		empty:      'Todavía no hay partidas suficientes'
		note_label: 'Muestra'
		note:       '14 matchups con menos de 400 partidas no se muestran'
	}
}

fn test_matchups_card() ! {
	r := renderer()
	c := matchups_card()
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Draven') && text.contains('56.0%') && text.contains('MEJOR CON')
	assert svg.smallest_mono >= 13 && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.height == height_build
	save('build-3-matchups.png', img)
	counters := MatchupsCard{
		...c
		tabs:    BuildTabs{
			...c.tabs
			command: '/counters'
			labels:  []
		}
		columns: c.columns[..2]
	}
	save('counters.png', counters.render(r)!)
	assert counters.svg(r).str().contains('/COUNTERS')
}

fn test_lane_check_card() ! {
	r := renderer()
	c := LaneCheckCard{
		title:       'Tu partida empezó'
		sub:         'Solo/Dúo · Mid'
		mine:        stat_sq('Ahri')
		theirs:      stat_sq('Sylas')
		vs:          'VS'
		opponent:    'Vacío'
		line:        'D3 · Sylas: 48 partidas, 57%'
		rate_label:  'Ahri contra Sylas'
		rate:        '53.2%'
		value:       53.2
		runes_label: 'Runas y hechizos'
		runes:       [stat_rune('Domination/Electrocute/Electrocute'),
			stat_img('16.24.1/img/spell/SummonerFlash.png'),
			stat_img('16.24.1/img/spell/SummonerDot.png')]
		items_label: 'Primeros objetos'
		items:       [stat_item(6655), stat_item(3020)]
		tip:         'Matchup favorable: Ahri gana el 53.2% de 2,140 partidas'
		splash:      stat_img('splash/Sylas_0.jpg')
		trace:       'Solo si activaste Lane Check · datos previos a la partida'
	}
	svg := c.svg(r)
	text := svg.str()
	assert text.contains('Tu partida empezó') && text.contains('53.2%') && text.contains('LANE CHECK')
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	img := c.render(r)!
	assert img.height == height_default
	save('lane-check.png', img)
}

// The Arena scoreboard: six teams of three and eight duos both fit, with readable text.
fn test_arena_scoreboard() ! {
	r := renderer()
	for shape in [[6, 3], [8, 2]] {
		mut teams := []TeamBlock{}
		for t in 0 .. shape[0] {
			teams << TeamBlock{
				title:  '${t + 1}.º lugar'
				win:    t < shape[0] / 2
				color:  if t < shape[0] / 2 { win } else { loss }
				totals: '63,9K oro'
				rows:   []ScoreRow{len: shape[1], init: ScoreRow{
					name:   'Un nombre muy largo ${index}'
					kda:    '15 / 10 / 24'
					damage: 0.5
					dmg:    '65k'
					me:     t == 3 && index == 0
					note:   if t == 3 && index == 0 { 'Tú · MVP 83' } else { '' }
				}}
			}
		}
		board := MatchScoreboard{
			tabs:         MatchTabs{
				labels: ['Resumen', 'Marcador']
				short:  'Arena · 25:41'
				trace:  'Sombra Arcana#LAS'
			}
			damage_label: 'Daño'
			grid:         true
			teams:        teams
		}
		svg := board.svg(r)
		text := svg.str()
		assert text.contains('${shape[0]}.º lugar'.to_upper()) && text.contains('15 / 10 / 24')
		assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
		img := board.render(r)!
		assert img.height == height_default
		save('match-arena-${shape[0]}.png', img)
	}
}

// Arena's augments: named on the summary, from one to six of them, and as tiles for everyone.
fn test_arena_augments() ! {
	r := renderer()
	grades := [AugmentGrade.silver, .gold, .prismatic, .other]
	all := []AugmentTile{len: 6, init: AugmentTile{
		name:  'Revolución del Invocador número ${index}'
		grade: grades[index % 4]
	}}
	tabs := MatchTabs{
		labels: ['Resumen', 'Marcador', 'Aumentos']
		meta:   'Arena · 25:41'
		short:  'Arena · 25:41'
	}
	for n in [0, 1, 4, 6] {
		sum := MatchSummary{
			tabs:           tabs
			result:         '4.º lugar'
			outcome:        .arena
			champion:       'Lee Sin'
			kda_label:      'K / D / A'
			kda:            '18 / 16 / 25'
			ratio:          '2,17 KDA'
			stats:          []MatchStat{len: 4, init: MatchStat{'Daño', '20k', '34 % equipo'}}
			items_label:    'Objetos'
			items:          []string{len: 6}
			spells:         ['', '']
			score:          'Puntuación · 67/100'
			highlight:      'En 13 de 14 kills'
			augments_label: 'Aumentos'
			augments:       all[..n]
		}
		svg := sum.svg(r)
		assert svg.str().count('Revolución') == n
		assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
		at := sum.layout()
		// The last row ends above the score panel, at 535.
		assert n == 0 || at.augments + f64((n + 1) / 2) * 35 <= 535, '${n}'
		save('match-arena-summary-${n}.png', sum.render(r)!)
	}
	board := MatchScoreboard{
		tabs:     tabs
		grid:     true
		augments: true
		teams:    []TeamBlock{len: 6, init: TeamBlock{
			title: '${index + 1}.º lugar'
			color: win
			rows:  []ScoreRow{len: 3, init: ScoreRow{
				name:     'Un nombre muy largo'
				kda:      '15 / 10 / 24'
				augments: all
			}}
		}}
	}
	svg := board.svg(r)
	assert !svg.str().contains('15 / 10 / 24'), 'augments in place of the numbers'
	assert svg.smallest_mono >= min_mono && svg.smallest_sans >= min_text
	save('match-arena-augments.png', board.render(r)!)
}
