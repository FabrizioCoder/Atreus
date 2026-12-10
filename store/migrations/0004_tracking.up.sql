-- The tracking engine (#42): each account's polling tier and when it is next due. Workers claim
-- due accounts by moving next_check_at ahead (a lease), so two workers never poll the same one.
-- The Riot ID is what /track lists (#43); alerts read the current one from the match.
ALTER TABLE tracked_accounts
	ADD COLUMN game_name text NOT NULL DEFAULT '',
	ADD COLUMN tag_line text NOT NULL DEFAULT '',
	ADD COLUMN tier text NOT NULL DEFAULT 'active',          -- in_game, ended, active, dormant
	ADD COLUMN next_check_at timestamptz NOT NULL DEFAULT now(),
	ADD COLUMN active_at timestamptz,                       -- the last time a game was seen
	ADD COLUMN game_id bigint NOT NULL DEFAULT 0;           -- the live game while in_game
CREATE INDEX tracked_accounts_due_idx ON tracked_accounts (next_check_at);
