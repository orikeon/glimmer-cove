--!strict
-- XP, levels, level-up rewards and leaderstats (GDD 4.4, 12.3).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Bus = require(script.Parent.Parent:WaitForChild("Bus"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local UpgradeService = require(script.Parent:WaitForChild("UpgradeService"))

type Profile = { [string]: any }
type Stats = { Level: IntValue, Glims: IntValue, Rank: IntValue }

local ProgressService = {}

local leaderstats: { [Player]: Stats } = {}

local function levelOf(profile: Profile): number
	local level = profile.level
	return if type(level) == "number" then level else 1
end

local function glimCount(profile: Profile): number
	local count = 0
	if type(profile.glims) == "table" then
		for _ in profile.glims do
			count += 1
		end
	end
	return count
end

local function unlocksFor(level: number): { string }
	local lines: { string } = {}
	local rows = Config.LevelUnlocks[level]
	if rows then
		for _, line in rows do
			table.insert(lines, line)
		end
	end
	for _, zone in Config.Zones do
		if zone.UnlockLevel == level then
			table.insert(lines, `New zone: {zone.Name}`)
		end
	end
	return lines
end

local function fireLevelUp(player: Player, level: number)
	local ok, err = pcall(function()
		Remotes.event("LevelUp"):FireClient(player, { Level = level, Unlocks = unlocksFor(level) })
	end)
	if not ok then
		warn(`[ProgressService] LevelUp remote failed: {tostring(err)}`)
	end
end

function ProgressService.xpToNext(level: number): number
	return math.floor(Config.Levels.XpBase * level ^ Config.Levels.XpPower)
end

function ProgressService.addXp(player: Player, amount: number, _source: string?)
	local profile = DataService.get(player)
	if not profile or type(amount) ~= "number" or amount ~= amount or amount == math.huge then
		return
	end
	local n = math.floor(amount)
	if n <= 0 then
		return
	end

	local xp = (if type(profile.xp) == "number" then profile.xp else 0) + n
	local startLevel = levelOf(profile)
	local level = startLevel
	-- Pure arithmetic first: nothing in this loop can call back into addXp,
	-- so the local `level` never goes stale.
	-- Bounded: a huge amount levels up at most MaxLevelUpsPerCall times here; the
	-- remainder stays in profile.xp and is processed by the next addXp call.
	local reached: { number } = {}
	local maxSteps = Config.Levels.MaxLevelUpsPerCall
	while #reached < maxSteps do
		local need = ProgressService.xpToNext(level)
		if need <= 0 or xp < need then
			break
		end
		xp -= need
		level += 1
		table.insert(reached, level)
	end
	profile.xp = xp
	profile.level = level

	if level ~= startLevel then
		StatService.recompute(player)
	end
	StateService.sync(player, "xp", "level", "xpNext")

	-- Side effects after the profile is final. A reward of kind "Xp" (or a Bus
	-- listener) may re-enter addXp; it starts from the already-updated
	-- profile.level, so no level is fired or rewarded twice.
	for _, reachedLevel in reached do
		fireLevelUp(player, reachedLevel)
		EconomyService.grantAll(player, (Config.LevelRewards[reachedLevel] or {}) :: any, "level")
		Bus.fire(player, "LevelUp", 1, { Level = reachedLevel })
	end
end

function ProgressService.unlocked(profile: Profile, feature: string): boolean
	local need = (Config.Unlocks :: any)[feature]
	if type(need) ~= "number" then
		return false
	end
	return levelOf(profile) >= need
end

local function createLeaderstats(player: Player, profile: Profile)
	if player.Parent ~= Players then
		return
	end
	local existing = leaderstats[player]
	if existing then
		existing.Level.Value = levelOf(profile)
		existing.Glims.Value = glimCount(profile)
		existing.Rank.Value = UpgradeService.tideRankOf(profile)
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local levelValue = Instance.new("IntValue")
	levelValue.Name = "Level"
	levelValue.Value = levelOf(profile)
	levelValue.Parent = folder
	local glimsValue = Instance.new("IntValue")
	glimsValue.Name = "Glims"
	glimsValue.Value = glimCount(profile)
	glimsValue.Parent = folder
	-- Tide Rank (T115): shown only, no global leaderboard (GDD 16).
	local rankValue = Instance.new("IntValue")
	rankValue.Name = Config.TideRank.LeaderstatName
	rankValue.Value = UpgradeService.tideRankOf(profile)
	rankValue.Parent = folder
	folder.Parent = player
	leaderstats[player] = { Level = levelValue, Glims = glimsValue, Rank = rankValue }
end

local function onBus(player: Player, event: string, _amount: number, _ctx: { [string]: any }?)
	if event ~= "LevelUp" and event ~= "Discover" and event ~= "TideRank" then
		return
	end
	local stats = leaderstats[player]
	local profile = DataService.get(player)
	if not stats or not profile then
		return
	end
	if event == "LevelUp" then
		stats.Level.Value = levelOf(profile)
	elseif event == "TideRank" then
		stats.Rank.Value = UpgradeService.tideRankOf(profile)
	else
		stats.Glims.Value = glimCount(profile)
	end
end

-- TutorialDone takes no arguments; extra arguments are rejected.
local function onTutorialDone(player: Player, ...: any)
	if select("#", ...) > 0 then
		return
	end
	if not RateLimit.check(player, "TutorialDone", Config.Tutorial.DoneInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile or profile.tutorial == true then
		return
	end
	profile.tutorial = true
	StateService.sync(player, "tutorial")
end

function ProgressService.init()
	StateService.provide("xpNext", function(_player: Player, profile: Profile): any
		return ProgressService.xpToNext(levelOf(profile))
	end)
	EconomyService.registerKind("Xp", function(player: Player, reward, source: string)
		local amount = reward.Amount
		if type(amount) == "number" then
			ProgressService.addXp(player, amount, source)
		end
	end)
end

function ProgressService.start()
	DataService.onLoaded(createLeaderstats)
	Bus.on(onBus)
	Remotes.event("TutorialDone").OnServerEvent:Connect(onTutorialDone)
	Players.PlayerRemoving:Connect(function(player: Player)
		leaderstats[player] = nil
	end)
end

return ProgressService
