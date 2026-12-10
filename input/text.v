module input

// escape_markdown makes user-controlled text (a Riot ID, a champion search) display literally
// in a Discord message: markdown characters are escaped and mentions are neutralized.
pub fn escape_markdown(text string) string {
	mut out := []u8{cap: text.len + 8}
	for c in text {
		if c in [`\\`, `*`, `_`, `~`, `\``, `|`, `>`, `#`, `-`, `[`, `]`, `(`, `)`, `:`, `<`] {
			out << `\\`
		}
		out << c
	}
	return neutralize_mentions(out.bytestr())
}

// neutralize_mentions puts a zero-width space after every `@`, so `@everyone`, `@here`,
// `<@id>` and `<@&role>` show as text. Messages also send allowed_mentions with nothing to
// parse; this is the second layer, for text that ends up anywhere else (an image's alt text,
// a channel name).
pub fn neutralize_mentions(text string) string {
	return text.replace('@', '@​')
}

// truncate cuts `text` to at most `max` characters (not bytes), ending with … when cut.
pub fn truncate(text string, max int) string {
	r := text.runes()
	if r.len <= max {
		return text
	}
	if max <= 1 {
		return '…'
	}
	return r[..max - 1].string() + '…'
}
