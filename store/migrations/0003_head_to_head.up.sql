-- Head-to-head in /compare (#39) is opt-in: both players must turn it on in /privacy.
ALTER TABLE users ADD COLUMN head_to_head boolean NOT NULL DEFAULT false;
