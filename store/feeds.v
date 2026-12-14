module store

import db.pg
import sync

// Channel feeds (#37, #38, #41): a guild picks a channel for each kind of automatic post, and
// every post is recorded so an item (an incident, a patch, a rotation) goes out once.

pub const feed_status = 'status'
pub const feed_patch = 'patch'
pub const feed_rotation = 'rotation'
pub const feed_leaderboard = 'leaderboard'
pub const feed_live = 'live'
pub const feed_recap = 'recap'
pub const feed_moment = 'moment'
pub const feed_kinds = [feed_status, feed_patch, feed_rotation, feed_leaderboard, feed_live,
	feed_recap, feed_moment]

pub struct ChannelFeed {
pub:
	guild_id   u64
	kind       string
	channel_id u64
	platform   string // the region a status or rotation feed follows
	locale     string // 'es' or 'en'
	created_by u64
}

pub struct FeedPost {
pub:
	guild_id   u64
	kind       string
	item       string
	channel_id u64
	message_id u64    // 0 until the post went out
	version    string // what was posted
}

pub interface Feeds {
	// set_feed sets the guild's channel for a kind, replacing the one before.
mut:
	set_feed(f ChannelFeed) !
	remove_feed(guild_id u64, kind string) !
	feeds(guild_id u64) ![]ChannelFeed
	feeds_of(kind string) ![]ChannelFeed
	// claim reserves an item for a guild's feed before posting it: false when it was claimed
	// before, so concurrent workers and restarts post it once.
	claim(p FeedPost) !bool
	// unclaim gives an item back after a failed post, so the next round tries again.
	unclaim(guild_id u64, kind string, item string) !
	// post_of is what was posted for an item; message_id 0 when nothing was.
	post_of(guild_id u64, kind string, item string) !FeedPost
	// mark records the message and version of a post, after sending or editing it.
	mark(p FeedPost) !
	// open_posts are a guild's posts of a kind that went out and are not closed: the incidents
	// whose message is edited when Riot resolves them.
	open_posts(guild_id u64, kind string) ![]FeedPost
}

// feed_closed is the version of a post that is final: nothing edits it again.
pub const feed_closed = 'closed'

fn post_key(guild_id u64, kind string, item string) string {
	return '${guild_id}/${kind}/${item}'
}

// MemoryFeeds is the in-memory Feeds for tests.
@[heap]
pub struct MemoryFeeds {
mut:
	mu    &sync.Mutex = sync.new_mutex()
	feeds map[string]ChannelFeed // guild/kind
	posts map[string]FeedPost
}

pub fn new_memory_feeds() &MemoryFeeds {
	return &MemoryFeeds{}
}

pub fn (mut m MemoryFeeds) set_feed(f ChannelFeed) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.feeds['${f.guild_id}/${f.kind}'] = f
}

pub fn (mut m MemoryFeeds) remove_feed(guild_id u64, kind string) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.feeds.delete('${guild_id}/${kind}')
}

pub fn (mut m MemoryFeeds) feeds(guild_id u64) ![]ChannelFeed {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.feeds.values().filter(it.guild_id == guild_id)
	out.sort(a.kind < b.kind)
	return out
}

pub fn (mut m MemoryFeeds) feeds_of(kind string) ![]ChannelFeed {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.feeds.values().filter(it.kind == kind)
	out.sort(a.guild_id < b.guild_id)
	return out
}

pub fn (mut m MemoryFeeds) claim(p FeedPost) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	k := post_key(p.guild_id, p.kind, p.item)
	if k in m.posts {
		return false
	}
	m.posts[k] = p
	return true
}

pub fn (mut m MemoryFeeds) unclaim(guild_id u64, kind string, item string) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.posts.delete(post_key(guild_id, kind, item))
}

pub fn (mut m MemoryFeeds) post_of(guild_id u64, kind string, item string) !FeedPost {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.posts[post_key(guild_id, kind, item)] or {
		FeedPost{
			guild_id: guild_id
			kind:     kind
			item:     item
		}
	}
}

pub fn (mut m MemoryFeeds) mark(p FeedPost) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.posts[post_key(p.guild_id, p.kind, p.item)] = p
}

pub fn (mut m MemoryFeeds) open_posts(guild_id u64, kind string) ![]FeedPost {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.posts.values().filter(it.guild_id == guild_id && it.kind == kind
		&& it.message_id != 0 && it.version != feed_closed)
	out.sort(a.item < b.item)
	return out
}

// PgFeeds is Feeds on PostgreSQL.
pub struct PgFeeds {
mut:
	db &Pg
}

pub fn new_pg_feeds(db &Pg) &PgFeeds {
	return &PgFeeds{
		db: db
	}
}

fn feed_of(row pg.Row) ChannelFeed {
	return ChannelFeed{
		guild_id:   col(row, 0).u64()
		kind:       col(row, 1)
		channel_id: col(row, 2).u64()
		platform:   col(row, 3)
		locale:     col(row, 4)
		created_by: col(row, 5).u64()
	}
}

pub fn (mut p PgFeeds) set_feed(f ChannelFeed) ! {
	p.db.exec('INSERT INTO channel_feeds (guild_id, kind, channel_id, platform, locale, created_by) VALUES ($1, $2, $3, $4, $5, $6) ON CONFLICT (guild_id, kind) DO UPDATE SET channel_id = EXCLUDED.channel_id, platform = EXCLUDED.platform, locale = EXCLUDED.locale, created_by = EXCLUDED.created_by, created_at = now()',
		f.guild_id.str(), f.kind, f.channel_id.str(), f.platform, f.locale, f.created_by.str())!
}

pub fn (mut p PgFeeds) remove_feed(guild_id u64, kind string) ! {
	p.db.exec('DELETE FROM channel_feeds WHERE guild_id = $1 AND kind = $2', guild_id.str(),
		kind)!
}

pub fn (mut p PgFeeds) feeds(guild_id u64) ![]ChannelFeed {
	return p.db.query('SELECT guild_id, kind, channel_id, platform, locale, created_by FROM channel_feeds WHERE guild_id = $1 ORDER BY kind',
		guild_id.str())!.map(feed_of(it))
}

pub fn (mut p PgFeeds) feeds_of(kind string) ![]ChannelFeed {
	return p.db.query('SELECT guild_id, kind, channel_id, platform, locale, created_by FROM channel_feeds WHERE kind = $1 ORDER BY guild_id',
		kind)!.map(feed_of(it))
}

pub fn (mut p PgFeeds) claim(f FeedPost) !bool {
	return p.db.query('INSERT INTO feed_posts (guild_id, kind, item, channel_id, version) VALUES ($1, $2, $3, $4, $5) ON CONFLICT DO NOTHING RETURNING 1',
		f.guild_id.str(), f.kind, f.item, f.channel_id.str(), f.version)!.len == 1
}

pub fn (mut p PgFeeds) unclaim(guild_id u64, kind string, item string) ! {
	p.db.exec('DELETE FROM feed_posts WHERE guild_id = $1 AND kind = $2 AND item = $3',
		guild_id.str(), kind, item)!
}

pub fn (mut p PgFeeds) post_of(guild_id u64, kind string, item string) !FeedPost {
	rows := p.db.query('SELECT channel_id, message_id, version FROM feed_posts WHERE guild_id = $1 AND kind = $2 AND item = $3',
		guild_id.str(), kind, item)!
	if rows.len == 0 {
		return FeedPost{
			guild_id: guild_id
			kind:     kind
			item:     item
		}
	}
	return FeedPost{
		guild_id:   guild_id
		kind:       kind
		item:       item
		channel_id: col(rows[0], 0).u64()
		message_id: col(rows[0], 1).u64()
		version:    col(rows[0], 2)
	}
}

pub fn (mut p PgFeeds) mark(f FeedPost) ! {
	p.db.exec('UPDATE feed_posts SET channel_id = $4, message_id = $5, version = $6 WHERE guild_id = $1 AND kind = $2 AND item = $3',
		f.guild_id.str(), f.kind, f.item, f.channel_id.str(), f.message_id.str(), f.version)!
}

pub fn (mut p PgFeeds) open_posts(guild_id u64, kind string) ![]FeedPost {
	return p.db.query('SELECT item, channel_id, message_id, version FROM feed_posts WHERE guild_id = $1 AND kind = $2 AND message_id <> 0 AND version <> $3 ORDER BY item',
		guild_id.str(), kind, feed_closed)!.map(FeedPost{
		guild_id:   guild_id
		kind:       kind
		item:       col(it, 0)
		channel_id: col(it, 1).u64()
		message_id: col(it, 2).u64()
		version:    col(it, 3)
	})
}
