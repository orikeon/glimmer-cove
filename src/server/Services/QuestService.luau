--!strict
-- Daily quests, Daily Trio bonus and the weekly challenge (GDD 6.1, 6.2).
-- profile.quests = { day, daily = { { id, p, c } }, trio, week, weekly = { id, p, c } } (GDD 12.9).
-- Progress comes only from server Bus events; rewards are paid through EconomyService.grantAll.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local RewardText = require(Shared:WaitForChild("RewardText"))
local QuestData = require(Shared:WaitForChild("Data"):WaitForChild("Quests"))
local ServerRoot = script.Parent.Parent
local Bus = require(ServerRoot:WaitForChild("Bus"))
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))

-- Calendar constants (not tuning), same convention as WorldClock: seconds per UTC day, days per week,
-- and the weekday offset of the Unix epoch (weeks start on Monday).
local SECONDS_PER_DAY = 86400
local DAYS_PER_WEEK = 7
local EPOCH_WEEKDAY_OFFSET = 3

local STATE_KEY = "quests"
local SOURCE = "quest"
local KIND_DAILY = "daily"
local KIND_WEEKLY = "weekly"
local KIND_TRIO = "trio"

type Entry = { id: string, p: number, c: boolean }
type QuestState = {
	day: number,
	daily: { Entry },
	trio: boolean,
	week: number,
	weekly: Entry,
}
type DailyPair = { entry: Entry, row: QuestData.Daily }

local Q = Config.Quests

local QuestService = {}

local dailyById: { [string]: QuestData.Daily } = {}
local weeklyById: { [string]: QuestData.Weekly } = {}

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function levelOf(profile: { [string]: any }): number
	return if finite(profile.level) then profile.level else 1
end

local function sanitizeEntry(raw: any): Entry
	if type(raw) ~= "table" then
		return { id = "", p = 0, c = false }
	end
	raw.id = if type(raw.id) == "string" then raw.id else ""
	raw.p = if finite(raw.p) then math.max(0, raw.p) else 0
	raw.c = raw.c == true
	return raw :: Entry
end

-- Returns profile.quests with every field in a valid shape (repairs it in place).
local function questsOf(profile: { [string]: any }): QuestState
	local q = profile.quests
	if type(q) ~= "table" then
		q = {}
		profile.quests = q
	end
	q.day = if finite(q.day) then q.day else 0
	q.week = if finite(q.week) then q.week else 0
	q.trio = q.trio == true
	if type(q.daily) ~= "table" then
		q.daily = {}
	end
	local daily: { Entry } = {}
	for _, raw in ipairs(q.daily) do
		if type(raw) == "table" then
			table.insert(daily, sanitizeEntry(raw))
		end
	end
	q.daily = daily
	q.weekly = sanitizeEntry(q.weekly)
	return q :: QuestState
end

-- Daily entries whose row still exists, in order. Claim indices refer to this list.
local function validDaily(q: QuestState): { DailyPair }
	local list: { DailyPair } = {}
	for _, entry in q.daily do
		local row = dailyById[entry.id]
		if row then
			table.insert(list, { entry = entry, row = row })
		end
	end
	return list
end

local function trioReady(q: QuestState): boolean
	local list = validDaily(q)
	if #list < Q.DailyCount or q.trio then
		return false
	end
	for _, pair in list do
		if not pair.entry.c then
			return false
		end
	end
	return true
end

local function weekEndsAt(weekIndex: number): number
	return ((weekIndex + 1) * DAYS_PER_WEEK - EPOCH_WEEKDAY_OFFSET) * SECONDS_PER_DAY
end

local function pickDaily(player: Player, level: number, dayIndex: number): { Entry }
	local pool: { QuestData.Daily } = {}
	for _, row in Q.Daily do
		if row.MinLevel <= level and level <= (row.MaxLevel or math.huge) then
			table.insert(pool, row)
		end
	end
	local rng = Random.new(dayIndex * Config.QuestRules.SeedMult + player.UserId)
	for i = #pool, 2, -1 do
		local j = rng:NextInteger(1, i)
		pool[i], pool[j] = pool[j], pool[i]
	end
	local picked: { Entry } = {}
	for i = 1, math.min(Q.DailyCount, #pool) do
		table.insert(picked, { id = pool[i].Id, p = 0, c = false })
	end
	return picked
end

function QuestService.ensure(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local level = levelOf(profile)
	if level < Config.Unlocks.Goals then
		return
	end
	local q = questsOf(profile)
	local changed = false

	local dayIndex = WorldClock.dayIndex()
	if q.day ~= dayIndex then
		q.daily = pickDaily(player, level, dayIndex)
		q.trio = false
		q.day = dayIndex
		changed = true
	end

	local weekIndex = WorldClock.weekIndex()
	if q.week ~= weekIndex and #Q.Weekly > 0 then
		q.weekly = { id = Q.Weekly[(weekIndex % #Q.Weekly) + 1].Id, p = 0, c = false }
		q.week = weekIndex
		changed = true
	end

	if changed then
		StateService.sync(player, STATE_KEY)
	end
end

local function onBusEvent(player: Player, event: string, amount: number, _ctx: { [string]: any }?)
	if event == "LevelUp" then
		QuestService.ensure(player)
		return
	end
	if not finite(amount) or amount <= 0 then
		return
	end
	-- Roll the day/week first so progress after UTC midnight never lands on yesterday's quests.
	QuestService.ensure(player)
	local profile = DataService.get(player)
	if not profile or type(profile.quests) ~= "table" then
		return
	end
	local q = questsOf(profile)
	local changed = false

	if q.day == WorldClock.dayIndex() then
		for _, pair in validDaily(q) do
			local entry, row = pair.entry, pair.row
			if not entry.c and row.Event == event then
				local nextP = math.min(row.Target, entry.p + amount)
				if nextP ~= entry.p then
					entry.p = nextP
					changed = true
				end
			end
		end
	end

	local weekly = q.weekly
	local weeklyRow = weeklyById[weekly.id]
	if q.week == WorldClock.weekIndex() and weeklyRow and not weekly.c and weeklyRow.Event == event then
		local nextP = math.min(weeklyRow.Target, weekly.p + amount)
		if nextP ~= weekly.p then
			weekly.p = nextP
			changed = true
		end
	end

	if changed then
		StateService.sync(player, STATE_KEY)
	end
end

local function onClaim(player: Player, kind: any, index: any)
	if typeof(kind) ~= "string" or #kind == 0 or #kind > Config.Remote.MaxStringLen then
		return
	end
	if kind ~= KIND_DAILY and kind ~= KIND_WEEKLY and kind ~= KIND_TRIO then
		return
	end
	-- index selects a daily quest: a finite integer >= 1 (upper bound checked against the day's list below).
	-- "weekly" and "trio" have a single target, so index is not read for them (the UI sends 0).
	if kind == KIND_DAILY and (typeof(index) ~= "number" or not finite(index) or index % 1 ~= 0 or index < 1) then
		return
	end
	if not RateLimit.check(player, "ClaimQuest") then
		return
	end
	-- Roll the day/week first so yesterday's entries can never be claimed (and never re-arm the trio).
	QuestService.ensure(player)
	local profile = DataService.get(player)
	if not profile or type(profile.quests) ~= "table" then
		return
	end
	local q = questsOf(profile)

	if kind == KIND_DAILY or kind == KIND_TRIO then
		if q.day ~= WorldClock.dayIndex() then
			return
		end
	elseif q.week ~= WorldClock.weekIndex() then
		return
	end

	if kind == KIND_DAILY then
		local list = validDaily(q)
		local i = index :: number
		if i < 1 or i > #list then
			return
		end
		local pair = list[i]
		if pair.entry.c or pair.entry.p < pair.row.Target then
			return
		end
		pair.entry.c = true
		EconomyService.grantAll(player, Q.DailyRewards, SOURCE)
	elseif kind == KIND_TRIO then
		if not trioReady(q) then
			return
		end
		q.trio = true
		EconomyService.grantAll(player, Q.TrioRewards, SOURCE)
	else
		local weekly = q.weekly
		local row = weeklyById[weekly.id]
		if not row or weekly.c or weekly.p < row.Target then
			return
		end
		weekly.c = true
		EconomyService.grantAll(player, Q.WeeklyRewards, SOURCE)
	end

	Bus.fire(player, "QuestClaim", 1)
	StateService.sync(player, STATE_KEY)
end

local function provide(_player: Player, profile: { [string]: any }): any
	local level = levelOf(profile)
	local q = questsOf(profile)

	local daily = {}
	for _, pair in validDaily(q) do
		table.insert(daily, {
			Text = string.format(pair.row.Text, pair.row.Target),
			Progress = pair.entry.p,
			Target = pair.row.Target,
			Claimed = pair.entry.c,
		})
	end

	local weekly: { Text: string, Progress: number, Target: number, Claimed: boolean }? = nil
	local weeklyRow = weeklyById[q.weekly.id]
	if weeklyRow then
		weekly = {
			Text = string.format(weeklyRow.Text, weeklyRow.Target),
			Progress = q.weekly.p,
			Target = weeklyRow.Target,
			Claimed = q.weekly.c,
		}
	end

	return {
		Daily = daily,
		Trio = { Ready = trioReady(q), Claimed = q.trio },
		Weekly = weekly,
		DailyRewards = RewardText.list(Q.DailyRewards, level),
		TrioRewards = RewardText.list(Q.TrioRewards, level),
		WeeklyRewards = RewardText.list(Q.WeeklyRewards, level),
		DayEndsAt = WorldClock.dayEndsAt(),
		WeekEndsAt = weekEndsAt(WorldClock.weekIndex()),
	}
end

local function ensureLoop()
	while true do
		task.wait(Config.QuestRules.EnsureInterval)
		for _, player in Players:GetPlayers() do
			if DataService.get(player) then
				local ok, err = pcall(QuestService.ensure, player)
				if not ok then
					warn(`[QuestService] ensure failed for {player.Name}: {tostring(err)}`)
				end
			end
		end
	end
end

function QuestService.init()
	for _, row in Q.Daily do
		dailyById[row.Id] = row
	end
	for _, row in Q.Weekly do
		weeklyById[row.Id] = row
	end
	StateService.provide(STATE_KEY, provide)
end

function QuestService.start()
	DataService.onLoaded(function(player: Player, _profile: { [string]: any })
		QuestService.ensure(player)
	end)
	Bus.on(onBusEvent)
	Remotes.event("ClaimQuest").OnServerEvent:Connect(onClaim)
	task.spawn(ensureLoop)
end

return QuestService
