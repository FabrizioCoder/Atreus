module edge

import config
import veyfert

// Topology is the shard range one bot process runs. The zero value (total 0) means the process
// runs every shard, with Discord's recommended count and automatic resharding.
pub struct Topology {
pub:
	start int
	end   int // exclusive
	total int
}

pub fn (t Topology) is_all() bool {
	return t.total == 0
}

// range is the veyfert option for this topology; none lets veyfert run every shard.
pub fn (t Topology) range() ?veyfert.ShardRange {
	if t.is_all() {
		return none
	}
	return veyfert.ShardRange{
		start: t.start
		end:   t.end
		total: t.total
	}
}

pub fn (t Topology) ids() []int {
	return []int{len: t.end - t.start, init: t.start + index}
}

pub fn (t Topology) str() string {
	if t.is_all() {
		return 'every shard (Discord recommends the count)'
	}
	return 'shards ${t.start}..${t.end - 1} of ${t.total}'
}

// validate checks a range: 0 <= start < end <= total.
pub fn (t Topology) validate() ! {
	if t.total < 1 {
		return error('SHARD_TOTAL must be at least 1, got ${t.total}')
	}
	if t.start < 0 || t.start >= t.total {
		return error('SHARD_START must be in [0, ${t.total}), got ${t.start}')
	}
	if t.end <= t.start || t.end > t.total {
		return error('SHARD_END must be in (${t.start}, ${t.total}], got ${t.end}')
	}
}

// topology_from_env reads SHARD_TOTAL, SHARD_START and SHARD_END (exclusive). Without
// SHARD_TOTAL the process runs every shard. SHARD_END defaults to SHARD_TOTAL.
pub fn topology_from_env() !Topology {
	total := config.int_or('SHARD_TOTAL', 0)!
	if total == 0 {
		if config.get('SHARD_START') != none || config.get('SHARD_END') != none {
			return error('SHARD_START and SHARD_END need SHARD_TOTAL')
		}
		return Topology{}
	}
	start := config.int_or('SHARD_START', 0)!
	t := Topology{
		start: start
		end:   config.int_or('SHARD_END', total)!
		total: total
	}
	t.validate()!
	return t
}

// split divides `total` shards into `processes` contiguous ranges, as even as possible. The
// deployment uses it to give every bot process its SHARD_START and SHARD_END.
pub fn split(total int, processes int) ![]Topology {
	if processes < 1 || processes > total {
		return error('cannot split ${total} shards among ${processes} processes')
	}
	mut out := []Topology{}
	base := total / processes
	extra := total % processes
	mut start := 0
	for p in 0 .. processes {
		size := base + if p < extra { 1 } else { 0 }
		out << Topology{
			start: start
			end:   start + size
			total: total
		}
		start += size
	}
	return out
}
