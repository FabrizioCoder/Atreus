// Package riot: the Riot API client: routing, models, errors, rate limiter, cache, coalescing,
// retries and the per-region circuit breaker. Every call to Riot goes through it.
module riot

// Platform is a League of Legends server: the host of summoner, league, mastery, spectator and
// status endpoints (`la1.api.riotgames.com`).
pub enum Platform {
	br1
	eun1
	euw1
	jp1
	kr
	la1
	la2
	me1
	na1
	oc1
	ru
	sg2
	tr1
	tw2
	vn2
}

// Region is a regional routing value: the host of account and match endpoints
// (`americas.api.riotgames.com`).
pub enum Region {
	americas
	europe
	asia
	sea
}

pub const platforms = [Platform.br1, .eun1, .euw1, .jp1, .kr, .la1, .la2, .me1, .na1, .oc1, .ru,
	.sg2, .tr1, .tw2, .vn2]

// The name players use for each server, as the client shows it.
pub fn (p Platform) short() string {
	return match p {
		.br1 { 'BR' }
		.eun1 { 'EUNE' }
		.euw1 { 'EUW' }
		.jp1 { 'JP' }
		.kr { 'KR' }
		.la1 { 'LAN' }
		.la2 { 'LAS' }
		.me1 { 'ME' }
		.na1 { 'NA' }
		.oc1 { 'OCE' }
		.ru { 'RU' }
		.sg2 { 'SG' }
		.tr1 { 'TR' }
		.tw2 { 'TW' }
		.vn2 { 'VN' }
	}
}

// host is the platform's API host.
pub fn (p Platform) host() string {
	return '${p}.api.riotgames.com'
}

// region is where this platform's matches live (match-v5).
pub fn (p Platform) region() Region {
	return match p {
		.na1, .br1, .la1, .la2 { .americas }
		.euw1, .eun1, .tr1, .ru, .me1 { .europe }
		.kr, .jp1 { .asia }
		.oc1, .sg2, .tw2, .vn2 { .sea }
	}
}

// account_region is the cluster for account-v1, which has no SEA cluster: SEA accounts are
// served by asia.
pub fn (p Platform) account_region() Region {
	r := p.region()
	return if r == .sea { .asia } else { r }
}

pub fn (r Region) host() string {
	return '${r}.api.riotgames.com'
}

// parse_platform accepts a platform id (`la1`), the name players use (`LAN`, `EUW`) or a few
// common spellings (`euw`, `eune`, `oce`, `lan`), in any case.
pub fn parse_platform(s string) ?Platform {
	t := s.trim_space().to_lower()
	for p in platforms {
		if t == p.str() || t == p.short().to_lower() {
			return p
		}
	}
	return match t {
		'br' { .br1 }
		'eun', 'eune1' { .eun1 }
		'euw' { .euw1 }
		'jp' { .jp1 }
		'kr1' { .kr }
		'lan1' { .la1 }
		'las1' { .la2 }
		'me' { .me1 }
		'na' { .na1 }
		'oc', 'oce1' { .oc1 }
		'ru1' { .ru }
		'sg', 'ph', 'ph2', 'th', 'th2' { .sg2 }
		'tr' { .tr1 }
		'tw' { .tw2 }
		'vn' { .vn2 }
		else { none }
	}
}
