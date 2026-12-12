-- When the ladder last showed a crawler seed: the ones that left it weeks ago are deleted. The
-- seeds stored so far count from this migration.
ALTER TABLE stat_seeds ADD COLUMN seen_at timestamptz NOT NULL DEFAULT now();
