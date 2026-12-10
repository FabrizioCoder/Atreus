DROP INDEX tracked_accounts_due_idx;
ALTER TABLE tracked_accounts
	DROP COLUMN tier,
	DROP COLUMN next_check_at,
	DROP COLUMN active_at,
	DROP COLUMN game_id;
