-- Atreus' own statistics (#53, #54, #55). The crawler keeps ranked Solo/Duo matches of a few
-- patches here (raw), and a scheduled job reduces each patch to the aggregate tables the
-- commands read (/tierlist, /bans, /build…). Tiers are numbers: 0 Iron … 9 Challenger. A
-- bracket is a minimum tier: 0 all, 5 Emerald and above, 7 Master and above.

-- Players whose match history the crawler reads: the ladder and tracked accounts.
CREATE TABLE stat_seeds (
	puuid         text PRIMARY KEY,
	platform      text NOT NULL,
	tier          smallint NOT NULL,
	next_crawl_at timestamptz NOT NULL,
	last_match_at timestamptz                      -- the newest game crawled for this player
);
CREATE INDEX stat_seeds_due ON stat_seeds (platform, next_crawl_at);

-- One row per match: the primary key is what keeps a match from being stored twice.
CREATE TABLE stat_matches (
	match_id    text PRIMARY KEY,
	platform    text NOT NULL,
	patch       text NOT NULL,                       -- 16.23
	tier        smallint NOT NULL,                   -- the tier of the player it was found through
	game_end    timestamptz NOT NULL,
	bans        int[] NOT NULL,                      -- every champion banned, both teams
	timeline    boolean NOT NULL,                    -- items order, start and skills were read
	ingested_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX stat_matches_patch ON stat_matches (patch, tier);

-- The ten players of a match. Choices are kept as text so they group as they are.
CREATE TABLE stat_players (
	match_id  text NOT NULL REFERENCES stat_matches ON DELETE CASCADE,
	team      smallint NOT NULL,                     -- 100 blue, 200 red
	role      text NOT NULL,                         -- TOP JUNGLE MIDDLE BOTTOM UTILITY
	champion  int NOT NULL,
	win       boolean NOT NULL,
	opponent  int NOT NULL,                          -- the lane opponent's champion
	runes     text NOT NULL,                         -- '8000:8010,9111,9104,8299|8100:8139,8135'
	shards    text NOT NULL,                         -- '5005,5008,5001'
	spells    text NOT NULL,                         -- '4,7', sorted
	core      text NOT NULL,                         -- first three completed items, in order; '' without
	boots     text NOT NULL,
	start     text NOT NULL,                         -- bought in the first minute, sorted
	skills    text NOT NULL,                         -- 'QWEQQRQEQEREEWW', the first 15 levels
	priority  text NOT NULL,                         -- 'QEW', the order the basic skills were maxed
	PRIMARY KEY (match_id, team, role)
);

-- The aggregates of a patch, rebuilt from the tables above.
CREATE TABLE stat_totals (
	patch    text NOT NULL,
	bracket  smallint NOT NULL,
	matches  int NOT NULL,
	built_at timestamptz NOT NULL,
	PRIMARY KEY (patch, bracket)
);
CREATE TABLE stat_champions (
	patch    text NOT NULL,
	bracket  smallint NOT NULL,
	role     text NOT NULL,
	champion int NOT NULL,
	games    int NOT NULL,
	wins     int NOT NULL,
	PRIMARY KEY (patch, bracket, role, champion)
);
CREATE TABLE stat_bans (
	patch    text NOT NULL,
	bracket  smallint NOT NULL,
	champion int NOT NULL,
	bans     int NOT NULL,                           -- matches it was banned in
	PRIMARY KEY (patch, bracket, champion)
);
-- kind 0: against the lane opponent; kind 1: with a teammate of a duo role.
CREATE TABLE stat_pairs (
	patch      text NOT NULL,
	bracket    smallint NOT NULL,
	kind       smallint NOT NULL,
	role       text NOT NULL,
	champion   int NOT NULL,
	other_role text NOT NULL,
	other      int NOT NULL,
	games      int NOT NULL,
	wins       int NOT NULL,
	PRIMARY KEY (patch, bracket, kind, role, champion, other_role, other)
);
CREATE TABLE stat_choices (
	patch    text NOT NULL,
	bracket  smallint NOT NULL,
	role     text NOT NULL,
	champion int NOT NULL,
	kind     text NOT NULL,                          -- runes shards spells core boots start skills priority
	choice   text NOT NULL,
	games    int NOT NULL,
	wins     int NOT NULL,
	PRIMARY KEY (patch, bracket, role, champion, kind, choice)
);
