--!strict
-- Login streak with grace days, rested XP and welcome-back toasts (GDD 3.6, 6.3).
-- profile.streak = { count, lastDay, weeks } (GDD 12.9). Day index is the UTC day from WorldClock.
-- profile.rested is only ever raised here; CatchService consumes it.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local RewardText = require(Shared:WaitForChild("RewardText"))
local Format = require(Shared:WaitForChild("Format"))
local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local CoveService = require(script.Parent:WaitForChild("CoveService"))

local STATE_KEY = "streak"
local SOURCE = "streak"
local DAYS_PER_WEEK = 7 -- calendar constant: streak rewards cycle over a 7-day week
local PERCENT = 100 -- unit conversion for the rested bonus text

type Streak = { count: number, lastDay: number, weeks: number }

local S = Config.Streak

local LoginService = {}

-- Day index the "streak" state was last synced for, per player.
local syncedDay: { [Player]: number } = {}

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
		warn(`[LoginService] toast failed: {tostring(err)}`)
	end
end

-- Returns profile.streak with every field in a valid shape (repairs it in place).
local function streakOf(profile: { [string]: any }): Streak
	local s = profile.streak
	if type(s) ~= "table" then
		s = {}
		profile.streak = s
	end
	s.count = if finite(s.count) then math.max(0, math.floor(s.count)) else 0
	s.lastDay = if finite(s.lastDay) then math.floor(s.lastDay) else 0
	s.weeks = if finite(s.weeks) then math.max(0, math.floor(s.weeks)) else 0
	return s :: Streak
end

-- Streak count after a claim on `today`, or nil when today's claim is already done.
local function nextCount(streak: Streak, today: number): number?
	if streak.lastDay == today then
		return nil
	end
	if streak.count == 0 then
		return 1
	end
	if today - streak.lastDay <= 1 + S.GraceDays then
		return streak.count + 1
	end
	-- Longer gap: restart the current week only; completed weeks are kept.
	return math.floor((streak.count - 1) / DAYS_PER_WEEK) * DAYS_PER_WEEK + 1
end

local function dayOf(n: number): number
	return ((n - 1) % DAYS_PER_WEEK) + 1
end

local function unlocked(profile: { [string]: any }): boolean
	return levelOf(profile) >= Config.Unlocks.Goals
end

local function onClaim(player: Player)
	if not RateLimit.check(player, "ClaimStreak") then
		return
	end
	local profile = DataService.get(player)
	if not profile or not unlocked(profile) then
		return
	end
	local streak = streakOf(profile)
	local today = WorldClock.dayIndex()
	local n = nextCount(streak, today)
	if n == nil then
		return
	end
	streak.count = n
	streak.lastDay = today

	local day = dayOf(n)
	local dayRewards = S.Days[day]
	if dayRewards then
		EconomyService.grantAll(player, dayRewards, SOURCE)
	end
	if day == DAYS_PER_WEEK then
		streak.weeks += 1
		local weekRewards = S.Weeks[streak.weeks]
		if weekRewards then
			EconomyService.grantAll(player, weekRewards, SOURCE)
		end
	end

	syncedDay[player] = today
	StateService.sync(player, STATE_KEY)
	toast(player, `Day {day} claimed!`, "good")
end

local function provide(_player: Player, profile: { [string]: any }): any
	local level = levelOf(profile)
	local streak = streakOf(profile)
	local today = WorldClock.dayIndex()
	local n = nextCount(streak, today)
	local canClaim = n ~= nil and unlocked(profile)
	local upcoming = n or nextCount(streak, today + 1) or 1

	local days: { string } = {}
	for i = 1, DAYS_PER_WEEK do
		local rewards = S.Days[i]
		table.insert(days, if rewards then RewardText.list(rewards, level) else "")
	end

	return {
		Count = streak.count,
		Weeks = streak.weeks,
		CanClaim = canClaim,
		NextDay = dayOf(upcoming),
		Days = days,
	}
end

local function welcome(player: Player, profile: { [string]: any })
	if player.Parent ~= Players or DataService.get(player) ~= profile then
		return
	end
	local gain = CoveService.offlineGain(player)
	if gain >= 1 then
		toast(player, `Welcome back! Your Glims made {Format.number(gain)} pearls while you were away.`, "good")
	end
	local rested = if finite(profile.rested) then profile.rested else 0
	if rested > 0 then
		local bonus = math.round((Config.Catch.RestedMult - 1) * PERCENT)
		toast(player, `Well rested: +{bonus}% XP for your next {Format.number(rested)} catches.`, "good")
	end
end

local function onLoaded(player: Player, profile: { [string]: any })
	local lastSeen = if finite(profile.lastSeen) then profile.lastSeen else 0
	if lastSeen > 0 and os.time() - lastSeen >= Config.Rested.MinAwaySeconds then
		local current = if finite(profile.rested) then profile.rested else 0
		-- Never reduce rested catches the player still has.
		profile.rested = math.max(current, Config.Rested.Catches)
	end
	streakOf(profile)
	syncedDay[player] = WorldClock.dayIndex()
	StateService.sync(player, STATE_KEY)
	task.delay(Config.Welcome.Delay, welcome, player, profile)
end

local function dayLoop()
	while true do
		task.wait(S.SyncInterval)
		local today = WorldClock.dayIndex()
		for _, player in Players:GetPlayers() do
			if DataService.get(player) and syncedDay[player] ~= today then
				syncedDay[player] = today
				StateService.sync(player, STATE_KEY)
			end
		end
	end
end

function LoginService.init()
	StateService.provide(STATE_KEY, provide)
end

function LoginService.start()
	DataService.onLoaded(onLoaded)
	Remotes.event("ClaimStreak").OnServerEvent:Connect(onClaim)
	Players.PlayerRemoving:Connect(function(player: Player)
		syncedDay[player] = nil
	end)
	task.spawn(dayLoop)
end

return LoginService
