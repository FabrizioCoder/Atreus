-- Users, linked Riot accounts and link challenges (#24, #25, #26).
CREATE TABLE users (
	discord_id  bigint PRIMARY KEY,
	locale      text,                        -- preferred reply language; NULL follows the guild
	created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE riot_accounts (
	id          bigserial PRIMARY KEY,
	discord_id  bigint NOT NULL REFERENCES users (discord_id) ON DELETE CASCADE,
	puuid       text NOT NULL,
	platform    text NOT NULL,               -- la1, euw1, kr…
	game_name   text NOT NULL,
	tag_line    text NOT NULL,
	is_primary  boolean NOT NULL DEFAULT false,
	linked_at   timestamptz NOT NULL DEFAULT now(),
	-- A Riot account belongs to one Discord user (ADR-002).
	CONSTRAINT riot_accounts_puuid_key UNIQUE (puuid)
);
CREATE INDEX riot_accounts_discord_id_idx ON riot_accounts (discord_id);
-- At most one primary account per user.
CREATE UNIQUE INDEX riot_accounts_one_primary_idx ON riot_accounts (discord_id) WHERE is_primary;

CREATE TABLE link_challenges (
	discord_id   bigint PRIMARY KEY,         -- one open challenge per user
	puuid        text NOT NULL,
	platform     text NOT NULL,
	game_name    text NOT NULL,
	tag_line     text NOT NULL,
	icon_id      int NOT NULL,               -- the icon the user must equip
	expires_at   timestamptz NOT NULL,
	created_at   timestamptz NOT NULL DEFAULT now()
);

-- Guild settings (#27).
CREATE TABLE guild_settings (
	guild_id          bigint PRIMARY KEY,
	locale            text,
	default_platform  text,
	feed_channel_id   bigint,
	updated_at        timestamptz NOT NULL DEFAULT now()
);

-- Tracking (#42 and later): accounts the worker follows, who wants to hear about them, and LP
-- snapshots.
CREATE TABLE tracked_accounts (
	puuid            text PRIMARY KEY,
	platform         text NOT NULL,
	last_match_id    text,
	last_checked_at  timestamptz,
	created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE subscriptions (
	id          bigserial PRIMARY KEY,
	guild_id    bigint NOT NULL,
	channel_id  bigint NOT NULL,
	puuid       text NOT NULL REFERENCES tracked_accounts (puuid) ON DELETE CASCADE,
	created_by  bigint NOT NULL,
	created_at  timestamptz NOT NULL DEFAULT now(),
	CONSTRAINT subscriptions_unique UNIQUE (guild_id, channel_id, puuid)
);
CREATE INDEX subscriptions_puuid_idx ON subscriptions (puuid);

CREATE TABLE lp_snapshots (
	puuid     text NOT NULL,
	queue     text NOT NULL,                 -- RANKED_SOLO_5x5, RANKED_FLEX_SR
	taken_at  timestamptz NOT NULL,
	tier      text NOT NULL,
	division  text NOT NULL,
	lp        int NOT NULL,
	wins      int NOT NULL,
	losses    int NOT NULL,
	PRIMARY KEY (puuid, queue, taken_at)     -- idempotent by (account, queue, time)
);

-- Matches for statistics: append-only, idempotent by match id.
CREATE TABLE matches (
	match_id     text PRIMARY KEY,
	platform     text NOT NULL,
	queue_id     int NOT NULL,
	game_start   timestamptz NOT NULL,
	duration_s   int NOT NULL,
	patch        text NOT NULL,
	stored_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX matches_game_start_idx ON matches (game_start);

CREATE TABLE match_participants (
	match_id     text NOT NULL REFERENCES matches (match_id) ON DELETE CASCADE,
	puuid        text NOT NULL,
	team_id      int NOT NULL,
	champion_id  int NOT NULL,
	position     text NOT NULL,
	win          boolean NOT NULL,
	kills        int NOT NULL,
	deaths       int NOT NULL,
	assists      int NOT NULL,
	cs           int NOT NULL,
	gold         int NOT NULL,
	damage       int NOT NULL,
	vision       int NOT NULL,
	PRIMARY KEY (match_id, puuid)
);
CREATE INDEX match_participants_puuid_idx ON match_participants (puuid);
CREATE INDEX match_participants_champion_idx ON match_participants (champion_id);

-- The job queue (ADR-002): at-least-once, claimed with SKIP LOCKED.
CREATE TABLE jobs (
	id               bigserial PRIMARY KEY,
	kind             text NOT NULL,
	payload          jsonb NOT NULL DEFAULT '{}',
	idempotency_key  text,
	run_at           timestamptz NOT NULL DEFAULT now(),
	attempts         int NOT NULL DEFAULT 0,
	max_attempts     int NOT NULL DEFAULT 5,
	locked_until     timestamptz,
	locked_by        text,
	last_error       text,
	done_at          timestamptz,
	created_at       timestamptz NOT NULL DEFAULT now(),
	CONSTRAINT jobs_idempotency_key UNIQUE (idempotency_key)
);
CREATE INDEX jobs_ready_idx ON jobs (run_at) WHERE done_at IS NULL;
