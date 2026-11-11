--!strict
-- Daily quest pool and weekly challenges (GDD 6.1, 6.2). Pure data.
-- Text is a format string; "%d" is replaced with Target. Event is the Bus event name (GDD 12.8).

export type Reward = { Kind: string, Amount: number?, Id: string? }

export type Daily = {
	Id: string,
	Text: string,
	Event: string,
	Target: number,
	MinLevel: number,
	MaxLevel: number?,
}

export type Weekly = {
	Id: string,
	Text: string,
	Event: string,
	Target: number,
}

export type Quests = {
	Daily: { Daily },
	Weekly: { Weekly },
	DailyCount: number,
	DailyRewards: { Reward },
	TrioRewards: { Reward },
	WeeklyRewards: { Reward },
}

local Quests: Quests = {
	Daily = {
		{ Id = "d_catch", Text = "Catch %d Glims", Event = "Catch", Target = 20, MinLevel = 1 },
		{ Id = "d_deliver", Text = "Bring home %d Glims", Event = "Deliver", Target = 15, MinLevel = 1 },
		{ Id = "d_full", Text = "Deliver %d full buckets", Event = "FullBucket", Target = 2, MinLevel = 1 },
		{ Id = "d_clam", Text = "Collect from your clam %d times", Event = "CollectPearls", Target = 3, MinLevel = 1 },
		{ Id = "d_discover", Text = "Discover %d new Glim", Event = "Discover", Target = 1, MinLevel = 1, MaxLevel = 8 },
		{ Id = "d_rare", Text = "Catch %d Rare or better Glims", Event = "CatchRare", Target = 2, MinLevel = 2 },
		{ Id = "d_night", Text = "Catch %d Glims at night", Event = "CatchNight", Target = 5, MinLevel = 2 },
		{ Id = "d_high", Text = "Catch %d Glims at high tide", Event = "CatchHigh", Target = 8, MinLevel = 2 },
		{ Id = "d_ability", Text = "Use your ability %d times", Event = "Ability", Target = 5, MinLevel = 2 },
		{ Id = "d_splash", Text = "Splash %d pools", Event = "Splash", Target = 2, MinLevel = 3 },
		{ Id = "d_kelp", Text = "Catch %d Glims in Kelp Shallows", Event = "CatchZone:kelp_shallows", Target = 10, MinLevel = 4 },
		{ Id = "d_coral", Text = "Catch %d Glims in Coral Terraces", Event = "CatchZone:coral_terraces", Target = 10, MinLevel = 7 },
		{ Id = "d_deliver_big", Text = "Bring home %d Glims", Event = "Deliver", Target = 30, MinLevel = 5 },
		{ Id = "d_lit", Text = "Help light the lighthouse %d time", Event = "LighthouseLit", Target = 1, MinLevel = 2 },
		{ Id = "d_gift", Text = "Send %d Friendship Shell", Event = "Gift", Target = 1, MinLevel = 3 },
		{ Id = "d_rare_big", Text = "Catch %d Rare or better Glims", Event = "CatchRare", Target = 5, MinLevel = 6 },
		{ Id = "d_mangrove", Text = "Catch %d Glims in Mangrove Maze", Event = "CatchZone:mangrove_maze", Target = 12, MinLevel = 12 },
		{ Id = "d_ability_big", Text = "Use your ability %d times", Event = "Ability", Target = 12, MinLevel = 12 },
	},
	Weekly = {
		{ Id = "w_deliver", Text = "Bring home %d Glims", Event = "Deliver", Target = 150 },
		{ Id = "w_lighthouse", Text = "Help light the lighthouse %d times", Event = "LighthouseLit", Target = 5 },
		{ Id = "w_rare", Text = "Catch %d Rare or better Glims", Event = "CatchRare", Target = 25 },
		{ Id = "w_catch", Text = "Catch %d Glims", Event = "Catch", Target = 300 },
		{ Id = "w_night", Text = "Catch %d Glims at night", Event = "CatchNight", Target = 60 },
		{ Id = "w_full", Text = "Deliver %d full buckets", Event = "FullBucket", Target = 30 },
	},
	DailyCount = 3,
	DailyRewards = { { Kind = "PearlsPerLevel", Amount = 30 }, { Kind = "Stars", Amount = 5 } },
	TrioRewards = { { Kind = "Stars", Amount = 5 }, { Kind = "StarShells", Amount = 5 } },
	WeeklyRewards = { { Kind = "PearlsPerLevel", Amount = 200 }, { Kind = "Stars", Amount = 30 }, { Kind = "StarShells", Amount = 15 } },
}

return Quests
