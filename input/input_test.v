module input

import rand
import strings

fn test_valid_riot_ids() {
	cases := {
		'Faker#KR1':         'Faker#KR1'
		'  Faker # KR1 ':    'Faker#KR1'
		'Hide on bush#KR1':  'Hide on bush#KR1'
		'Ñandú Feliz#LAN':   'Ñandú Feliz#LAN'
		'名前テスト#JP1':    '名前テスト#JP1'
		'abc#123':           'abc#123'
		'Faker＃KR1':        'Faker#KR1'
		'한국어이름#한국어': '한국어이름#한국어'
	}
	for raw, want in cases {
		id := parse_riot_id(raw) or { panic('${raw}: ${err}') }
		assert id.str() == want, raw
	}
	assert parse_riot_id('Faker#kr1')!.key() == parse_riot_id('FAKER#KR1')!.key()
}

fn refused(raw string) Problem {
	parse_riot_id(raw) or {
		if err is InputError {
			return err.problem
		}
		panic(err)
	}
	panic('${raw} was accepted')
}

fn test_invalid_riot_ids() {
	assert refused('') == .empty
	assert refused('   ') == .empty
	assert refused('Faker') == .missing_tag
	assert refused('Faker#') == .missing_tag
	assert refused('ab#KR1') == .name_length
	assert refused('abcdefghijklmnopq#KR1') == .name_length
	assert refused('Faker#K1') == .tag_length
	assert refused('Faker#KR1234') == .tag_length
	assert refused('Faker#K-1') == .tag_characters
	assert refused('Fa#ker#KR1') == .invalid_characters
	assert refused('Fa​ker#KR1') == .invalid_characters
	assert refused('Fa\nker#KR1') == .invalid_characters
	assert refused('a'.repeat(100) + '#KR1') == .too_long
	assert InputError{
		problem: .tag_length
	}.msg() == 'input.tag_length'
}

fn test_regions() {
	assert parse_region('LAN')! == .la1
	if _ := parse_region('narnia') {
		assert false
	}
}

const alphabet = ['a', 'Z', '0', '#', '＃', ' ', '\t', '\n', '​', 'ñ', '名', '한', '@', '*',
	'_', '`', '<', '>', '&', '%', '/', '?', '.', '\u0000', '‮', '😀', 'everyone', 'here']

fn random_text(max int) string {
	mut sb := strings.new_builder(64)
	n := rand.intn(max) or { 0 }
	for _ in 0 .. n {
		sb.write_string(alphabet[rand.intn(alphabet.len) or { 0 }])
	}
	return sb.str()
}

// Fuzz: random inputs never crash the parser, and everything accepted satisfies Riot's rules
// and survives a round trip.
fn test_fuzz_riot_id_parser() {
	rand.seed([u32(7), 11])
	mut accepted := 0
	for _ in 0 .. 50_000 {
		raw := random_text(30)
		id := parse_riot_id(raw) or { continue }
		accepted++
		nl := id.game_name.runes().len
		tl := id.tag_line.runes().len
		assert nl >= 3 && nl <= 16, raw
		assert tl >= 3 && tl <= 5, raw
		assert !id.game_name.contains('#') && !id.tag_line.contains('#'), raw
		assert id.game_name == id.game_name.trim_space(), raw
		for r in id.str().runes() {
			assert r >= 0x20 && !is_invisible(r), raw
		}
		again := parse_riot_id(id.str()) or { panic('round trip failed for ${raw}') }
		assert again == id
	}
	assert accepted > 0
}

// Fuzz: no escaped text can still produce a ping or an unescaped markdown character.
fn test_fuzz_mentions_and_markdown() {
	rand.seed([u32(3), 5])
	for _ in 0 .. 20_000 {
		raw := random_text(40)
		out := escape_markdown(raw)
		assert !out.contains('@everyone') && !out.contains('@here'), raw
		// Every @ is followed by a zero-width space, so `<@id>` and `<@&id>` cannot form.
		assert out.count('@') == out.count('@\u200b'), raw
		n := neutralize_mentions(raw)
		assert !n.contains('@everyone') && !n.contains('@here'), raw
		mut i := 0
		for i < out.len {
			if out[i] == `\\` {
				i += 2
				continue
			}
			assert out[i] !in [`*`, `_`, `~`, `\``, `|`], raw
			i++
		}
	}
}

fn test_truncate() {
	assert truncate('abcdef', 4) == 'abc…'
	assert truncate('ñññ', 3) == 'ñññ'
	assert truncate('名前テスト名前テスト', 5).runes().len == 5
}
