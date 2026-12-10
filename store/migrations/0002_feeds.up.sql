-- Channel posts (#37, #38, #41): which channel of a guild gets which kind of automatic post,
-- and what was posted there, so each item is posted once.
CREATE TABLE channel_feeds (
	guild_id    bigint NOT NULL,
	kind        text NOT NULL,              -- status, patch, rotation
	channel_id  bigint NOT NULL,
	platform    text NOT NULL DEFAULT '',   -- status and rotation: the region they follow
	locale      text NOT NULL DEFAULT '',   -- the language of the posts: es or en
	created_by  bigint NOT NULL,
	created_at  timestamptz NOT NULL DEFAULT now(),
	PRIMARY KEY (guild_id, kind)
);
CREATE INDEX channel_feeds_kind_idx ON channel_feeds (kind);

CREATE TABLE feed_posts (
	guild_id    bigint NOT NULL,
	kind        text NOT NULL,
	item        text NOT NULL,               -- an incident id, a patch, a rotation
	channel_id  bigint NOT NULL,
	message_id  bigint NOT NULL DEFAULT 0,   -- 0 until the post went out
	version     text NOT NULL DEFAULT '',    -- what was posted: an update to the item changes it
	posted_at   timestamptz NOT NULL DEFAULT now(),
	PRIMARY KEY (guild_id, kind, item)
);
