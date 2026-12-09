module commands

import riot

// Region is a server, as a command option: the names players know, the same in every language.
pub enum Region {
	br    @[veyfert.Label: 'BR']
	eune  @[veyfert.Label: 'EUNE']
	euw   @[veyfert.Label: 'EUW']
	jp    @[veyfert.Label: 'JP']
	kr    @[veyfert.Label: 'KR']
	lan   @[veyfert.Label: 'LAN']
	las   @[veyfert.Label: 'LAS']
	me    @[veyfert.Label: 'ME']
	na    @[veyfert.Label: 'NA']
	oce   @[veyfert.Label: 'OCE']
	ru    @[veyfert.Label: 'RU']
	sg    @[veyfert.Label: 'SG']
	tr    @[veyfert.Label: 'TR']
	tw    @[veyfert.Label: 'TW']
	vn    @[veyfert.Label: 'VN']
}

pub fn (r Region) platform() riot.Platform {
	return riot.parse_platform(r.str()) or { riot.Platform.na1 }
}

// region_of reads a platform saved as text ('la1'); none when unset or unknown.
fn region_of(saved string) ?riot.Platform {
	if saved == '' {
		return none
	}
	return riot.parse_platform(saved)
}
