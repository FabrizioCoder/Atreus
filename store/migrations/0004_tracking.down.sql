DROP INDEX IF EXISTS tracked_accounts_due_idx;
ALTER TABLE tracked_accounts
	DROP COLUMN IF EXISTS game_name,
	DROP COLUMN IF EXISTS tag_line,
	DROP COLUMN IF EXISTS tier,
	DROP COLUMN IF EXISTS next_check_at,
	DROP COLUMN IF EXISTS active_at,
	DROP COLUMN IF EXISTS game_id;
