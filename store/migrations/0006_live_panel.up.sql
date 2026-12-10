-- The live panel (#47): what the spectator API said about a tracked account's game, so the panel
-- shows the champion, queue and game time without asking Riot again.
ALTER TABLE tracked_accounts
	ADD COLUMN game_queue int NOT NULL DEFAULT 0,
	ADD COLUMN game_champion int NOT NULL DEFAULT 0,
	ADD COLUMN game_start timestamptz;               -- NULL while the game loads
