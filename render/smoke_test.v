module render

fn test_renders_text_with_embedded_fonts() ! {
	r := new_renderer()!
	mut s := new_svg(400, 100)
	s.rect(0, 0, 400, 100, fill: ink)
	s.text(20, 60, 'Atreus <&> ñ', size: 32, weight: 700)
	img := r.png(s.str())!
	assert img.width == 400 && img.height == 100
	assert img.png[1..4].bytestr() == 'PNG'
}
