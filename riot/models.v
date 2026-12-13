module riot

// Models of the Riot responses Atreus uses (#16). Riot leaves out fields whose value is zero, and
// missing fields decode as zero values here. Only the fields features read are declared; the
// rest of each response is ignored.

// Account is account-v1: who a Riot ID belongs to.
pub struct Account {
pub:
	puuid     string
	game_name string @[json: 'gameName']
	tag_line  string @[json: 'tagLine']
}

pub fn (a Account) riot_id() string {
	return '${a.game_name}#${a.tag_line}'
}

// Summoner is summoner-v4: level and icon.
pub struct Summoner {
pub:
	puuid           string
	profile_icon_id int @[json: 'profileIconId']
	summoner_level  i64 @[json: 'summonerLevel']
	revision_date   i64 @[json: 'revisionDate'] // unix ms of the last change
}

// LeagueEntry is one ranked queue of a player, from league-v4.
pub struct LeagueEntry {
pub:
	puuid         string
	queue_type    string @[json: 'queueType'] // RANKED_SOLO_5x5, RANKED_FLEX_SR
	tier          string // IRON … CHALLENGER
	rank          string // I … IV; meaningless for MASTER and above
	league_points int @[json: 'leaguePoints']
	wins          int
	losses        int
	hot_streak    bool @[json: 'hotStreak']
	veteran       bool
	fresh_blood   bool @[json: 'freshBlood']
	inactive      bool
	mini_series   ?MiniSeries @[json: 'miniSeries']
}

// LeagueList is an apex league (Master, Grandmaster, Challenger): one list for the platform.
pub struct LeagueList {
pub:
	tier    string
	entries []LeagueEntry
}

pub struct MiniSeries {
pub:
	losses   int
	progress string
	target   int
	wins     int
}

pub const queue_solo = 'RANKED_SOLO_5x5'
pub const queue_flex = 'RANKED_FLEX_SR'

// Mastery is champion-mastery-v4 for one champion.
pub struct Mastery {
pub:
	champion_id     int @[json: 'championId']
	champion_level  int @[json: 'championLevel']
	champion_points i64 @[json: 'championPoints']
	last_play_time  i64 @[json: 'lastPlayTime'] // unix ms
	tokens_earned   int @[json: 'tokensEarned']
	// Progress toward the next level: points since the current one and still to go.
	points_since_last_level i64 @[json: 'championPointsSinceLastLevel']
	points_until_next_level i64 @[json: 'championPointsUntilNextLevel']
}

// MatchIdsQuery filters match-v5's list of match IDs.
@[params]
pub struct MatchIdsQuery {
pub:
	start      int
	count      int = 20 // 0 to 100
	queue      ?int
	kind       ?string // ranked, normal, tourney, tutorial
	start_time ?i64    // unix seconds
	end_time   ?i64
}

// Match is match-v5's match.
pub struct Match {
pub:
	metadata MatchMetadata
	info     MatchInfo
}

pub struct MatchMetadata {
pub:
	data_version string @[json: 'dataVersion']
	match_id     string @[json: 'matchId']
	participants []string // PUUIDs
}

pub struct MatchInfo {
pub:
	game_id              i64    @[json: 'gameId']
	game_creation        i64    @[json: 'gameCreation'] // unix ms
	game_start_timestamp i64    @[json: 'gameStartTimestamp']
	game_end_timestamp   i64    @[json: 'gameEndTimestamp']
	game_duration        i64    @[json: 'gameDuration'] // seconds since patch 11.20
	game_mode            string @[json: 'gameMode']
	game_type            string @[json: 'gameType']
	game_version         string @[json: 'gameVersion'] // 16.23.123.4567
	map_id               int    @[json: 'mapId']
	platform_id          string @[json: 'platformId']
	queue_id             int    @[json: 'queueId']
	end_of_game_result   string @[json: 'endOfGameResult']
	participants         []Participant
	teams                []Team
}

// patch is the game version as players say it: 16.23.
pub fn (i MatchInfo) patch() string {
	parts := i.game_version.split('.')
	return if parts.len >= 2 { '${parts[0]}.${parts[1]}' } else { i.game_version }
}

// remake reports a game that ended early and does not count.
pub fn (i MatchInfo) remake() bool {
	return i.end_of_game_result == 'Abort_Unexpected' || i.participants.any(it.game_ended_in_early_surrender)
}

pub struct Participant {
pub:
	participant_id                  int @[json: 'participantId']
	puuid                           string
	riot_id_game_name               string @[json: 'riotIdGameName']
	riot_id_tagline                 string @[json: 'riotIdTagline']
	summoner_level                  int    @[json: 'summonerLevel']
	profile_icon                    int    @[json: 'profileIcon']
	team_id                         int    @[json: 'teamId']       // 100 blue, 200 red
	team_position                   string @[json: 'teamPosition'] // TOP JUNGLE MIDDLE BOTTOM UTILITY
	individual_position             string @[json: 'individualPosition']
	champion_id                     int    @[json: 'championId']
	champion_name                   string @[json: 'championName']
	champ_level                     int    @[json: 'champLevel']
	win                             bool
	kills                           int
	deaths                          int
	assists                         int
	total_minions_killed            int  @[json: 'totalMinionsKilled']
	neutral_minions_killed          int  @[json: 'neutralMinionsKilled']
	gold_earned                     int  @[json: 'goldEarned']
	total_damage_dealt_to_champions int  @[json: 'totalDamageDealtToChampions']
	total_damage_taken              int  @[json: 'totalDamageTaken']
	damage_dealt_to_objectives      int  @[json: 'damageDealtToObjectives']
	vision_score                    int  @[json: 'visionScore']
	wards_placed                    int  @[json: 'wardsPlaced']
	wards_killed                    int  @[json: 'wardsKilled']
	detector_wards_placed           int  @[json: 'detectorWardsPlaced']
	time_played                     int  @[json: 'timePlayed']
	total_time_spent_dead           int  @[json: 'totalTimeSpentDead']
	largest_multi_kill              int  @[json: 'largestMultiKill']
	double_kills                    int  @[json: 'doubleKills']
	triple_kills                    int  @[json: 'tripleKills']
	quadra_kills                    int  @[json: 'quadraKills']
	penta_kills                     int  @[json: 'pentaKills']
	first_blood_kill                bool @[json: 'firstBloodKill']
	turret_kills                    int  @[json: 'turretKills']
	dragon_kills                    int  @[json: 'dragonKills']
	baron_kills                     int  @[json: 'baronKills']
	item0                           int
	item1                           int
	item2                           int
	item3                           int
	item4                           int
	item5                           int
	item6                           int
	summoner1_id                    int @[json: 'summoner1Id']
	summoner2_id                    int @[json: 'summoner2Id']
	perks                           Perks
	placement                       int // Arena
	player_subteam_id               int  @[json: 'playerSubteamId'] // Arena team
	player_augment1                 int  @[json: 'playerAugment1']  // Arena, in the order they were picked
	player_augment2                 int  @[json: 'playerAugment2']
	player_augment3                 int  @[json: 'playerAugment3']
	player_augment4                 int  @[json: 'playerAugment4']
	player_augment5                 int  @[json: 'playerAugment5']
	player_augment6                 int  @[json: 'playerAugment6']
	game_ended_in_early_surrender   bool @[json: 'gameEndedInEarlySurrender']
	game_ended_in_surrender         bool @[json: 'gameEndedInSurrender']
	team_early_surrendered          bool @[json: 'teamEarlySurrendered']
}

pub fn (p Participant) riot_id() string {
	return '${p.riot_id_game_name}#${p.riot_id_tagline}'
}

pub fn (p Participant) items() []int {
	return [p.item0, p.item1, p.item2, p.item3, p.item4, p.item5, p.item6]
}

// augments are the augment IDs picked in Arena, without the empty slots.
pub fn (p Participant) augments() []int {
	return [p.player_augment1, p.player_augment2, p.player_augment3, p.player_augment4,
		p.player_augment5, p.player_augment6].filter(it != 0)
}

// cs is minions and monsters killed.
pub fn (p Participant) cs() int {
	return p.total_minions_killed + p.neutral_minions_killed
}

pub struct Perks {
pub:
	stat_perks StatPerks @[json: 'statPerks']
	styles     []PerkStyle
}

pub struct StatPerks {
pub:
	defense int
	flex    int
	offense int
}

pub struct PerkStyle {
pub:
	description string // primaryStyle, subStyle
	style       int
	selections  []PerkSelection
}

pub struct PerkSelection {
pub:
	perk int
}

pub struct Team {
pub:
	team_id    int @[json: 'teamId']
	win        bool
	bans       []Ban
	objectives Objectives
}

pub struct Ban {
pub:
	champion_id int @[json: 'championId'] // -1: no ban
	pick_turn   int @[json: 'pickTurn']
}

pub struct Objectives {
pub:
	baron       Objective
	champion    Objective
	dragon      Objective
	horde       Objective // void grubs
	inhibitor   Objective
	rift_herald Objective @[json: 'riftHerald']
	tower       Objective
	atakhan     Objective
}

pub struct Objective {
pub:
	first bool
	kills int
}

// Timeline is match-v5's timeline: a frame per minute with what happened in it.
pub struct Timeline {
pub:
	metadata MatchMetadata
	info     TimelineInfo
}

pub struct TimelineInfo {
pub:
	frame_interval int @[json: 'frameInterval']
	frames         []Frame
	participants   []TimelineParticipant
}

pub struct TimelineParticipant {
pub:
	participant_id int @[json: 'participantId']
	puuid          string
}

pub struct Frame {
pub:
	timestamp          int // ms since the start
	events             []Event
	participant_frames map[string]ParticipantFrame @[json: 'participantFrames'] // by participant ID
}

pub struct ParticipantFrame {
pub:
	participant_id        int @[json: 'participantId']
	level                 int
	xp                    int
	current_gold          int @[json: 'currentGold']
	total_gold            int @[json: 'totalGold']
	minions_killed        int @[json: 'minionsKilled']
	jungle_minions_killed int @[json: 'jungleMinionsKilled']
	position              Position
}

pub struct Position {
pub:
	x int
	y int
}

// Event is any timeline event; `kind` says which fields apply.
pub struct Event {
pub:
	kind                      string @[json: 'type'] // CHAMPION_KILL, ELITE_MONSTER_KILL, BUILDING_KILL…
	timestamp                 int
	participant_id            int    @[json: 'participantId']
	killer_id                 int    @[json: 'killerId']
	victim_id                 int    @[json: 'victimId']
	assisting_participant_ids []int  @[json: 'assistingParticipantIds']
	killer_team_id            int    @[json: 'killerTeamId']
	team_id                   int    @[json: 'teamId']
	monster_type              string @[json: 'monsterType'] // DRAGON, BARON_NASHOR, RIFTHERALD, HORDE, ATAKHAN
	monster_sub_type          string @[json: 'monsterSubType']
	building_type             string @[json: 'buildingType']
	tower_type                string @[json: 'towerType']
	lane_type                 string @[json: 'laneType']
	item_id                   int    @[json: 'itemId']
	skill_slot                int    @[json: 'skillSlot']   // SKILL_LEVEL_UP: 1 Q, 2 W, 3 E, 4 R
	level_up_type             string @[json: 'levelUpType'] // NORMAL; EVOLVE for Kai'Sa's and Viktor's upgrades
	level                     int
	bounty                    int
	shutdown_bounty           int @[json: 'shutdownBounty']
	kill_streak_length        int @[json: 'killStreakLength']
	winning_team              int @[json: 'winningTeam']
	name                      string // DRAGON_SOUL_GIVEN
	position                  Position
}

// CurrentGame is spectator-v5: a game being played now.
pub struct CurrentGame {
pub:
	game_id              i64    @[json: 'gameId']
	game_mode            string @[json: 'gameMode']
	game_type            string @[json: 'gameType']
	game_queue_config_id int    @[json: 'gameQueueConfigId']
	game_start_time      i64    @[json: 'gameStartTime'] // unix ms; 0 while loading
	game_length          int    @[json: 'gameLength']    // seconds
	map_id               int    @[json: 'mapId']
	platform_id          string @[json: 'platformId']
	participants         []CurrentParticipant
	banned_champions     []BannedChampion @[json: 'bannedChampions']
}

pub struct CurrentParticipant {
pub:
	puuid           string
	riot_id         string @[json: 'riotId']
	champion_id     int    @[json: 'championId']
	team_id         int    @[json: 'teamId']
	spell1_id       int    @[json: 'spell1Id']
	spell2_id       int    @[json: 'spell2Id']
	profile_icon_id int    @[json: 'profileIconId']
	bot             bool
	perks           CurrentPerks
}

pub struct CurrentPerks {
pub:
	perk_ids       []int @[json: 'perkIds']
	perk_style     int   @[json: 'perkStyle']
	perk_sub_style int   @[json: 'perkSubStyle']
}

pub struct BannedChampion {
pub:
	champion_id int @[json: 'championId']
	team_id     int @[json: 'teamId']
	pick_turn   int @[json: 'pickTurn']
}

// Rotation is the free champion rotation. Riot answers `{"sr": […], "newplayer": […]}` today
// and documents `freeChampionIds`; both are read.
pub struct Rotation {
pub:
	sr                                []int
	newplayer                         []int
	free_champion_ids                 []int @[json: 'freeChampionIds']
	free_champion_ids_for_new_players []int @[json: 'freeChampionIdsForNewPlayers']
	max_new_player_level              int   @[json: 'maxNewPlayerLevel']
}

pub fn (r Rotation) free_ids() []int {
	return if r.sr.len > 0 { r.sr } else { r.free_champion_ids }
}

pub fn (r Rotation) new_players() []int {
	return if r.newplayer.len > 0 { r.newplayer } else { r.free_champion_ids_for_new_players }
}

// PlatformStatus is lol-status-v4.
pub struct PlatformStatus {
pub:
	id           string
	name         string
	locales      []string
	maintenances []StatusEntry
	incidents    []StatusEntry
}

pub struct StatusEntry {
pub:
	id                 i64
	maintenance_status string @[json: 'maintenance_status'] // scheduled, in_progress, complete
	incident_severity  string @[json: 'incident_severity']  // info, warning, critical
	titles             []Translation
	updates            []StatusUpdate
	created_at         string
	archive_at         string
	updated_at         string
	platforms          []string
}

pub struct StatusUpdate {
pub:
	id                i64
	author            string
	publish           bool
	publish_locations []string
	translations      []Translation
	created_at        string
	updated_at        string
}

pub struct Translation {
pub:
	locale  string // en_US, es_MX…
	content string
}

// text picks the translation for `locale`, then English, then the first one.
pub fn text_for(t []Translation, locale string) string {
	for want in [locale, 'en_US'] {
		for x in t {
			if x.locale == want {
				return x.content
			}
		}
	}
	return if t.len > 0 { t[0].content } else { '' }
}
