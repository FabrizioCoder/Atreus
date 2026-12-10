-- Lane Check (#58): users who asked for a DM when their game starts, and the last game sent.
ALTER TABLE users ADD COLUMN lane_check boolean NOT NULL DEFAULT false;
ALTER TABLE users ADD COLUMN lane_check_game bigint NOT NULL DEFAULT 0;
CREATE INDEX users_lane_check ON users (discord_id) WHERE lane_check;
