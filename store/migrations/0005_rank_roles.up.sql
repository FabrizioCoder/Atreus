-- Rank roles (#46): a server's choice of queue and lowest tier, and the role Atreus created for
-- each tier, so members' roles follow their rank.
CREATE TABLE rank_roles (
	guild_id    bigint PRIMARY KEY,
	queue       text NOT NULL,                 -- RANKED_SOLO_5x5, RANKED_FLEX_SR
	min_tier    text NOT NULL DEFAULT 'IRON',  -- tiers below it get no role
	roles       jsonb NOT NULL DEFAULT '{}',   -- tier → role ID, as text
	created_by  bigint NOT NULL,
	updated_at  timestamptz NOT NULL DEFAULT now()
);
