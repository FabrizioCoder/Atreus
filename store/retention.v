module store

// Retention periods (#28, docs/privacy.md). The worker applies them every hour.
pub const retention_snapshots_days = 400 // LP history: a season and a bit
pub const retention_matches_days = 365 // match statistics
pub const retention_jobs_days = 7 // finished background jobs
pub const retention_feed_posts_days = 90 // what a channel feed posted: enough to never repeat it

pub struct RetentionReport {
pub:
	challenges int
	snapshots  int
	matches    int
	jobs       int
	feed_posts int
}

pub fn (r RetentionReport) total() int {
	return r.challenges + r.snapshots + r.matches + r.jobs + r.feed_posts
}

// apply_retention deletes what is past its retention period: expired link challenges, old LP
// snapshots, old matches (their participants with them), finished jobs and old feed posts.
pub fn apply_retention(mut p Pg) !RetentionReport {
	challenges := p.query('DELETE FROM link_challenges WHERE expires_at <= now() RETURNING 1')!.len
	snapshots := p.query('DELETE FROM lp_snapshots WHERE taken_at < now() - make_interval(days => $1::int) RETURNING 1',
		retention_snapshots_days.str())!.len
	matches := p.query('DELETE FROM matches WHERE game_start < now() - make_interval(days => $1::int) RETURNING 1',
		retention_matches_days.str())!.len
	jobs := p.query('DELETE FROM jobs WHERE done_at < now() - make_interval(days => $1::int) RETURNING 1',
		retention_jobs_days.str())!.len
	feed_posts := p.query('DELETE FROM feed_posts WHERE posted_at < now() - make_interval(days => $1::int) RETURNING 1',
		retention_feed_posts_days.str())!.len
	return RetentionReport{
		challenges: challenges
		snapshots:  snapshots
		matches:    matches
		jobs:       jobs
		feed_posts: feed_posts
	}
}
