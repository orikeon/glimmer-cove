--!strict
-- Season track (GDD 6.4): Tide Stars fill tiers on a free and a premium track; rollover delivers
-- reached but unclaimed rewards. The current season is always WorldClock.season(); only
-- profile.season = { number, stars, free, premium, hasPremium } is saved (GDD 12.9).
-- Claim maps use string keys ("1".."Tiers") so they survive DataStore JSON.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local RewardText = require(Shared:WaitForChild("RewardText"))
local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))

local STATE_KEY = "season"
local SOURCE_CLAIM = "season"
local SOURCE_ROLLOVER = "season_rollover"
local TRACK_FREE = "free"
local TRACK_PREMIUM = "premium"

type Reward = { Kind: string, Amount: number?, Id: string? }
type SeasonData = {
	number: number,
	stars: number,
	free: { [string]: boolean },
	premium: { [string]: boolean },
	hasPremium: boolean,
}

local S = Config.Season

local SeasonService = {}

-- Per-player rollover guard: non-nil while rollover is granting old rewards; holds Stars banked
-- for the new season during that window.
local rolling: { [Player]: number } = {}

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function levelOf(profile: { [string]: any }): number
	return if finite(profile.level) then profile.level else 1
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[SeasonService] toast failed: {tostring(err)}`)
	end
end

local function claimMap(value: any): { [string]: boolean }
	local map: { [string]: boolean } = {}
	if type(value) == "table" then
		for k, v in value do
			if v == true then
				map[tostring(k)] = true
			end
		end
	end
	return map
end

-- Returns profile.season with every field in a valid shape (repairs it in place).
local function seasonOf(profile: { [string]: any }): SeasonData
	local s = profile.season
	if type(s) ~= "table" then
		s = {}
		profile.season = s
	end
	s.number = if finite(s.number) then math.floor(s.number) else -1
	s.stars = if finite(s.stars) then math.max(0, math.floor(s.stars)) else 0
	s.free = claimMap(s.free)
	s.premium = claimMap(s.premium)
	s.hasPremium = s.hasPremium == true
	return s :: SeasonData
end

local function rowFor(number: number)
	local seasons = Config.Seasons
	return seasons[(number % #seasons) + 1]
end

local function reached(season: SeasonData, tier: number): boolean
	return season.stars >= tier * S.StarsPerTier
end

function SeasonService.rollover(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	if rolling[player] ~= nil then
		return
	end
	local season = seasonOf(profile)
	local cur = WorldClock.season()
	if season.number == cur.Number then
		return
	end

	-- Collect the old season's reached but unclaimed rewards from its state before the reset.
	local pending: { Reward } = {}
	local old = season.number
	if old >= 0 then
		local oldRow = rowFor(old)
		if oldRow then
			for t = 1, S.Tiers do
				if reached(season, t) then
					local key = tostring(t)
					local free = oldRow.Free[t]
					if free and not season.free[key] then
						season.free[key] = true
						table.insert(pending, free)
					end
					local premium = oldRow.Premium[t]
					if premium and season.hasPremium and not season.premium[key] then
						season.premium[key] = true
						table.insert(pending, premium)
					end
				end
			end
		end
	end

	-- Grant first, then reset. While granting, `rolling[player]` is set: rollover re-entry is a no-op
	-- and Stars routed to addStars are banked here and credited to the new season after the reset.
	rolling[player] = 0
	for _, reward in pending do
		local ok, err = pcall(EconomyService.grant, player, reward, SOURCE_ROLLOVER)
		if not ok then
			warn(`[SeasonService] rollover grant failed: {tostring(err)}`)
		end
	end
	local carried = rolling[player] or 0
	rolling[player] = nil

	season.number = cur.Number
	season.stars = math.max(0, carried)
	season.free = {}
	season.premium = {}
	season.hasPremium = false

	if #pending > 0 then
		toast(player, "Season over: your unclaimed rewards were delivered.", "good")
	end
	StateService.sync(player, STATE_KEY)
end

function SeasonService.addStars(player: Player, n: number, _source: string?)
	if not finite(n) then
		return
	end
	local banked = rolling[player]
	if banked ~= nil then
		-- Stars granted during a rollover belong to the new season; credited after the reset.
		rolling[player] = banked + math.floor(n)
		return
	end
	SeasonService.rollover(player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local season = seasonOf(profile)
	season.stars = math.max(0, season.stars + math.floor(n))
	StateService.sync(player, STATE_KEY)
end

function SeasonService.setPremium(player: Player)
	SeasonService.rollover(player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local season = seasonOf(profile)
	season.hasPremium = true
	StateService.sync(player, STATE_KEY)
	toast(player, "Premium track unlocked!", "good")
end

local function onClaim(player: Player, track: any, tier: any)
	if typeof(track) ~= "string" or #track == 0 or #track > Config.Remote.MaxStringLen then
		return
	end
	if track ~= TRACK_FREE and track ~= TRACK_PREMIUM then
		return
	end
	if typeof(tier) ~= "number" or not finite(tier) or tier % 1 ~= 0 or tier < 1 or tier > S.Tiers then
		return
	end
	if not RateLimit.check(player, "ClaimSeasonTier") then
		return
	end
	local profile = DataService.get(player)
	if not profile or levelOf(profile) < Config.Unlocks.Goals then
		return
	end
	SeasonService.rollover(player)
	local season = seasonOf(profile)
	local t = tier :: number
	if not reached(season, t) then
		return
	end
	local row = WorldClock.season().Row
	if not row then
		return
	end
	local key = tostring(t)
	local reward: Reward?
	if track == TRACK_FREE then
		if season.free[key] then
			return
		end
		reward = row.Free[t]
		if not reward then
			return
		end
		season.free[key] = true
	else
		if not season.hasPremium or season.premium[key] then
			return
		end
		reward = row.Premium[t]
		if not reward then
			return
		end
		season.premium[key] = true
	end
	EconomyService.grant(player, reward :: Reward, SOURCE_CLAIM)
	StateService.sync(player, STATE_KEY)
end

local function trackView(rewards: { Reward }, claims: { [string]: boolean }, level: number): { any }
	local list = {}
	for t = 1, S.Tiers do
		local reward = rewards[t]
		table.insert(list, {
			Text = if reward then RewardText.describe(reward, level) else "",
			Claimed = claims[tostring(t)] == true,
		})
	end
	return list
end

local function provide(_player: Player, profile: { [string]: any }): any
	local cur = WorldClock.season()
	local row = cur.Row
	local season = seasonOf(profile)
	local level = levelOf(profile)
	-- Until the rollover check runs, a stale profile shows as a fresh season.
	local current = season.number == cur.Number
	local free = if current then season.free else {}
	local premium = if current then season.premium else {}
	return {
		Number = cur.Number,
		Id = row.Id,
		Name = row.Name,
		Color = row.Color,
		Color2 = row.Color2,
		EndsAt = cur.EndsAt,
		Stars = if current then season.stars else 0,
		StarsPerTier = S.StarsPerTier,
		Tiers = S.Tiers,
		HasPremium = current and season.hasPremium,
		VariantName = row.Variant.Name,
		Free = trackView(row.Free, free, level),
		Premium = trackView(row.Premium, premium, level),
	}
end

local function rolloverLoop()
	while true do
		task.wait(S.RolloverInterval)
		for _, player in Players:GetPlayers() do
			if DataService.get(player) then
				local ok, err = pcall(SeasonService.rollover, player)
				if not ok then
					warn(`[SeasonService] rollover failed: {tostring(err)}`)
				end
			end
		end
	end
end

function SeasonService.init()
	StateService.provide(STATE_KEY, provide)
	EconomyService.registerKind("Stars", function(player: Player, reward: Reward, source: string)
		SeasonService.addStars(player, reward.Amount or 0, source)
	end)
end

function SeasonService.start()
	DataService.onLoaded(function(player: Player, _profile: { [string]: any })
		SeasonService.rollover(player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		rolling[player] = nil
	end)
	Remotes.event("ClaimSeasonTier").OnServerEvent:Connect(onClaim)
	task.spawn(rolloverLoop)
end

return SeasonService
