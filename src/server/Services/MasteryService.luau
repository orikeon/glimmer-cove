--!strict
-- Mastery (GDD 5.4): points come only from server Bus events (Catch -> ctx.Family, Deliver and CollectPearls -> Care).
-- Each rank reached grants exactly one reward; several ranks can chain in one call. Care ranks raise PoolMult.
-- The per-family XP bonus of Net/Bell/Wand ranks is applied by CatchService (Config.Catch.MasteryXpPerRank).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local RewardText = require(Shared:WaitForChild("RewardText"))
local Bus = require(script.Parent.Parent:WaitForChild("Bus"))
local Util = require(script.Parent.Parent:WaitForChild("Util"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
-- CoveService never requires MasteryService, so this one-way require has no cycle.
local CoveService = require(script.Parent:WaitForChild("CoveService"))

type Profile = { [string]: any }

local MASTERY = Config.Mastery
local THRESHOLDS = MASTERY.Thresholds
local TRACKS = MASTERY.Tracks
local CARE = "Care"
local SOURCE = "mastery"
local STATE_KEY = "mastery"

local MasteryService = {}

local dirty: { [Player]: boolean } = {}

-- Not Util.finite: +-inf passes here (only NaN and non-numbers become 0).
local function num(value: any): number
	return if type(value) == "number" and value == value then value else 0
end

local levelOf = Util.levelOf

-- Repairs profile.mastery / profile.masteryRank (GDD 12.9) and returns them.
local function tablesOf(profile: Profile): ({ [string]: any }, { [string]: any })
	if type(profile.mastery) ~= "table" then
		profile.mastery = {}
	end
	if type(profile.masteryRank) ~= "table" then
		profile.masteryRank = {}
	end
	return profile.mastery, profile.masteryRank
end

local function banner(player: Player, title: string, text: string)
	local ok, err = pcall(function()
		Remotes.event("Banner"):FireClient(player, { Title = title, Text = text })
	end)
	if not ok then
		warn(`[MasteryService] banner failed: {tostring(err)}`)
	end
end

local function addPoint(player: Player, track: string)
	local def = TRACKS[track]
	local profile = DataService.get(player)
	if not def or not profile then
		return
	end
	local points, ranks = tablesOf(profile)
	local total = num(points[track]) + Config.MasteryRules.PointsPerEvent
	points[track] = total

	local rank = math.max(0, math.floor(num(ranks[track])))
	local changed = false
	while rank < #THRESHOLDS and total >= THRESHOLDS[rank + 1] do
		rank += 1
		ranks[track] = rank
		changed = true
		local reward = def.Rewards[rank]
		if reward then
			EconomyService.grant(player, reward, SOURCE)
			banner(player, `{def.Name} rank {rank}`, RewardText.describe(reward, levelOf(profile)))
		end
	end

	if changed then
		StatService.recompute(player)
		if track == CARE then
			-- Care ranks raise PoolMult; recompute only syncs "stats", so push the new pool rate/cap too.
			CoveService.refresh(player)
		end
		dirty[player] = nil
		StateService.sync(player, STATE_KEY)
	else
		dirty[player] = true
	end
end

local function onBus(player: Player, event: string, _amount: number, ctx: { [string]: any }?)
	if event == "Catch" then
		local family = if ctx then ctx.Family else nil
		if type(family) == "string" and family ~= CARE then
			addPoint(player, family)
		end
	elseif event == "Deliver" or event == "CollectPearls" then
		addPoint(player, CARE)
	end
end

-- StatService source: +CarePerRank pool production per Care rank.
local function statSource(_player: Player, profile: Profile, d: StatService.Derived)
	local _, ranks = tablesOf(profile)
	d.PoolMult *= 1 + MASTERY.CarePerRank * num(ranks[CARE])
end

local function provide(_player: Player, profile: Profile): any
	local points, ranks = tablesOf(profile)
	local level = levelOf(profile)
	local view: { [string]: any } = {}
	for _, track in MASTERY.Order do
		local def = TRACKS[track]
		local rank = math.max(0, math.floor(num(ranks[track])))
		local nextReward = def.Rewards[rank + 1]
		view[track] = {
			Name = def.Name,
			Points = num(points[track]),
			Rank = rank,
			Next = THRESHOLDS[rank + 1],
			NextReward = if nextReward then RewardText.describe(nextReward, level) else nil,
		}
	end
	return view
end

local function flush()
	for player in dirty do
		dirty[player] = nil
		if player.Parent == Players then
			StateService.sync(player, STATE_KEY)
		end
	end
end

function MasteryService.init()
	StatService.addSource("mastery", statSource)
	StateService.provide(STATE_KEY, provide)
end

function MasteryService.start()
	Bus.on(onBus)
	Players.PlayerRemoving:Connect(function(player: Player)
		dirty[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(Config.MasteryRules.SyncInterval)
			flush()
		end
	end)
end

return MasteryService
