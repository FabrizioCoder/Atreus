module riot

fn test_every_platform_routes() {
	for p in platforms {
		assert p.host().ends_with('.api.riotgames.com')
		assert parse_platform(p.str())? == p
		assert parse_platform(p.short())? == p
		assert parse_platform(' ${p.short().to_lower()} ')? == p
		assert p.account_region() != .sea
	}
}

fn test_routing_table() {
	assert Platform.la1.region() == .americas
	assert Platform.euw1.region() == .europe
	assert Platform.me1.region() == .europe
	assert Platform.kr.region() == .asia
	assert Platform.vn2.region() == .sea
	assert Platform.vn2.account_region() == .asia
	assert Region.americas.host() == 'americas.api.riotgames.com'
	assert parse_platform('LAN')? == .la1
	assert parse_platform('las')? == .la2
	assert parse_platform('EUNE')? == .eun1
	assert parse_platform('ph2')? == .sg2
	assert parse_platform('xx') == none
	assert parse_platform('') == none
}
