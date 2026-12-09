// Package input: validation and normalization of user input at the command boundary: Riot IDs,
// regions, numbers, and text that ends up in messages (#12).
module input

import encoding.utf8
import riot

// RiotId is a validated Riot ID: game name (3 to 16 characters) and tag line (3 to 5).
pub struct RiotId {
pub:
	game_name string
	tag_line  string
}

pub fn (id RiotId) str() string {
	return '${id.game_name}#${id.tag_line}'
}

// key is the case-insensitive identity of a Riot ID, for caches and comparisons.
pub fn (id RiotId) key() string {
	return '${id.game_name.to_lower()}#${id.tag_line.to_lower()}'
}

// Problem says why an input was refused; `key` is its i18n catalog key (`input.<code>`).
pub enum Problem {
	empty
	too_long
	missing_tag
	name_length
	tag_length
	tag_characters
	invalid_characters
	unknown_region
	out_of_range
}

pub fn (p Problem) key() string {
	return 'input.${p}'
}

// InputError is a refused input. Its message is the catalog key, so it can be shown localized.
pub struct InputError {
	Error
pub:
	problem Problem
}

pub fn (e InputError) msg() string {
	return e.problem.key()
}

fn refuse(p Problem) IError {
	return InputError{
		problem: p
	}
}

const max_input = 64 // a Riot ID is at most 16 + 1 + 5 characters; more is not one

// Characters that render as nothing or reorder text: refused rather than silently kept, so
// that two IDs that look the same cannot differ.
fn is_invisible(r rune) bool {
	return (r >= 0x200B && r <= 0x200F) || (r >= 0x202A && r <= 0x202E)
		|| (r >= 0x2060 && r <= 0x2064) || r == 0xFEFF || r == 0x00AD
}

// parse_riot_id reads `name#tag`, as players type it: spaces around `#` are ignored, a
// full-width `＃` counts as `#`, and the last `#` separates the tag.
pub fn parse_riot_id(raw string) !RiotId {
	if raw.len > max_input * 4 || raw.runes().len > max_input {
		return refuse(.too_long)
	}
	mut text := raw.replace('＃', '#').trim_space()
	if text == '' {
		return refuse(.empty)
	}
	for r in text.runes() {
		if utf8.is_control(r) || is_invisible(r) {
			return refuse(.invalid_characters)
		}
	}
	hash := text.last_index('#') or { return refuse(.missing_tag) }
	name := text[..hash].trim_space()
	tag := text[hash + 1..].trim_space()
	if name.contains('#') {
		return refuse(.invalid_characters)
	}
	if tag == '' {
		return refuse(.missing_tag)
	}
	name_len := name.runes().len
	if name_len < 3 || name_len > 16 {
		return refuse(.name_length)
	}
	tag_runes := tag.runes()
	if tag_runes.len < 3 || tag_runes.len > 5 {
		return refuse(.tag_length)
	}
	for r in tag_runes {
		ok := if r < 0x80 { u8(r).is_alnum() } else { utf8.is_letter(r) || utf8.is_number(r) }
		if !ok {
			return refuse(.tag_characters)
		}
	}
	return RiotId{
		game_name: name
		tag_line:  tag
	}
}

// parse_region reads a server name (LAN, EUW, la1…) into a platform.
pub fn parse_region(raw string) !riot.Platform {
	return riot.parse_platform(raw) or { return refuse(.unknown_region) }
}

// int_in_range checks a number from free text or an untrusted source.
pub fn int_in_range(v i64, min i64, max i64) !i64 {
	if v < min || v > max {
		return refuse(.out_of_range)
	}
	return v
}
