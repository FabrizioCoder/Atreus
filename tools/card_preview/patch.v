module main

import commands
import i18n
import obs
import render
import staticdata

// patch_cards draws /patchnotes (#41) the way the command does, from the notes the sync
// computed in STATIC_DIR: real Data Dragon changes, both languages.
fn patch_cards(r &render.Renderer, out string, locale string) {
	im := images_from_env()
	if im.patch == '' {
		return
	}
	mut st := staticdata.new_store(im.dir)
	patches := st.notes_patches()
	if patches.len == 0 {
		return
	}
	syncer := staticdata.new_syncer(mut st, staticdata.http_fetch, staticdata.SyncOptions{})
	app := &commands.App{
		version:  'preview'
		log:      obs.memory_logger()
		metrics:  obs.new_metrics()
		renderer: r
		icons:    syncer
	}
	commands.register_pagers(app)
	f := app.pagers['patchnotes'] or { return }
	tr := i18n.new(if locale == 'es' { i18n.latam_spanish } else { i18n.english })
	for i, patch in patches#[..2] {
		p := f('{"patch":"${patch}"}', 0, false, tr) or { panic(err) }
		write(out, 'patchnotes${if i == 0 { '' } else { '-' + patch }}-${locale}.png', p.image)
		println('  ${p.summary}')
	}
}
