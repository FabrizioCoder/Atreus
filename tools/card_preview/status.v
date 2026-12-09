module main

import render

// status_cards draws /status (#38): the design's sample (an incident, an operational row and
// maintenance), a calm region, and the longest texts Riot sends.
fn status_cards(r &render.Renderer, out string, locale string) {
	es := locale == 'es'
	chips := [
		render.StatusChip{'NA', .operational},
		render.StatusChip{'EUW', .operational},
		render.StatusChip{'LAS', .incident},
		render.StatusChip{'BR', .operational},
		render.StatusChip{'KR', .operational},
		render.StatusChip{'OCE', .maintenance},
	]
	base := render.StatusCard{
		meta:         if es { 'Actualizado 21:12 UTC' } else { 'Updated 21:12 UTC' }
		trace:        if es {
			'Fuente: Riot lol-status-v4 · /alertas lo publica en un canal'
		} else {
			'Source: Riot lol-status-v4 · /alerts posts it to a channel'
		}
		title:        if es { 'LAN · estado de servicios' } else { 'LAN · service status' }
		others_label: if es { 'Otras regiones' } else { 'Other regions' }
		others:       chips
	}
	sample := render.StatusCard{
		...base
		rows: [
			render.StatusRow{
				name:    if es { 'Clasificatorias' } else { 'Ranked' }
				state:   .incident
				label:   if es { 'Incidente' } else { 'Incident' }
				since:   '12 min'
				message: if es {
					'Colas clasificatorias deshabilitadas mientras investigamos un problema.'
				} else {
					'Ranked queues are disabled while we investigate an issue.'
				}
			},
			render.StatusRow{
				name:    if es { 'Juego y cliente' } else { 'Game and client' }
				state:   .operational
				label:   if es { 'Operativo' } else { 'Operational' }
				message: if es { 'Sin problemas reportados.' } else { 'No problems reported.' }
			},
			render.StatusRow{
				name:    if es { 'Tienda' } else { 'Store' }
				state:   .maintenance
				label:   if es { 'Programado' } else { 'Scheduled' }
				message: if es {
					'La tienda estará en mantenimiento el 3 dic de 04:00 a 06:00 UTC.'
				} else {
					'The store will be under maintenance on 3 Dec, 04:00–06:00 UTC.'
				}
			},
		]
	}
	write(out, 'status-${locale}.png', sample.render(r) or { panic(err) })
	calm := render.StatusCard{
		...base
		others: chips.map(render.StatusChip{it.name, .operational})
		rows:   [
			render.StatusRow{
				name:    if es { 'Todos los servicios' } else { 'All services' }
				state:   .operational
				label:   if es { 'Operativo' } else { 'Operational' }
				message: if es { 'Sin problemas reportados.' } else { 'No problems reported.' }
			},
		]
	}
	write(out, 'status-calm-${locale}.png', calm.render(r) or { panic(err) })
	long := render.StatusCard{
		...base
		others: chips.map(render.StatusChip{it.name, .unknown})
		rows:   [
			render.StatusRow{
				name:    'Problemas de jugabilidad y conexión con el servidor'
				state:   .incident
				label:   'Incidente'
				since:   '2 h'
				message: 'Estamos al tanto de un problema que afecta la jugabilidad de algunos jugadores y estamos trabajando en una solución. Te mantendremos informado con cada novedad desde el cliente.'
			},
		]
	}
	if es {
		write(out, 'status-long.png', long.render(r) or { panic(err) })
	}
}
