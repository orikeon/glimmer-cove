--!strict
-- Side-button "!" badges (GDD 9 HUD): Goals while any quest, trio, weekly, streak or season tier is claimable
-- (only once Goals are unlocked), Cove while the clam is full. Display only; values come from State.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))

local State = require(script.Parent:WaitForChild("State"))

local J = Config.Juice
local SIDE_SCREEN = "SideMenu"
local BUTTONS = "Buttons"
local GOALS_BUTTON = "Goals"
local COVE_BUTTON = "Cove"

local Badges = {}

local goalsBadge: TextLabel? = nil
local coveBadge: TextLabel? = nil
local started = false

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

local function tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

local function questClaimable(q: { [any]: any }): boolean
	return num(q.Progress) >= num(q.Target) and q.Claimed ~= true
end

local function seasonClaimable(season: { [any]: any }): boolean
	local perTier = num(season.StarsPerTier)
	if perTier <= 0 then
		perTier = Config.Season.StarsPerTier
	end
	local tiers = if type(season.Tiers) == "number" then num(season.Tiers) else Config.Season.Tiers
	local stars = num(season.Stars)
	local free = tbl(season.Free)
	local premium = tbl(season.Premium)
	local hasPremium = season.HasPremium == true
	for t = 1, tiers do
		if stars < t * perTier then
			break
		end
		if tbl(free[t]).Claimed ~= true then
			return true
		end
		if hasPremium and tbl(premium[t]).Claimed ~= true then
			return true
		end
	end
	return false
end

local function goalsClaimable(): boolean
	local quests = tbl(State.get("quests"))
	for i, raw in tbl(quests.Daily) do
		if type(i) == "number" and type(raw) == "table" and questClaimable(raw) then
			return true
		end
	end
	local trio = tbl(quests.Trio)
	if trio.Ready == true and trio.Claimed ~= true then
		return true
	end
	if type(quests.Weekly) == "table" and questClaimable(quests.Weekly) then
		return true
	end
	if tbl(State.get("streak")).CanClaim == true then
		return true
	end
	return seasonClaimable(tbl(State.get("season")))
end

local function refreshGoals()
	local badge = goalsBadge
	if badge == nil then
		return
	end
	local unlocked = num(State.get("level")) >= Config.Unlocks.Goals
	badge.Visible = unlocked and goalsClaimable()
end

local function refreshCove()
	local badge = coveBadge
	if badge == nil then
		return
	end
	-- The server computes Full from unfloored Pending vs Cap (the synced Pending is floored, Cap may be fractional).
	badge.Visible = tbl(State.get("pool")).Full == true
end

-- Finds a side button by name, waiting at most Config.Juice.BadgeWait seconds in total.
local function findButton(name: string): GuiObject?
	local deadline = os.clock() + J.BadgeWait
	local function waitChild(parent: Instance, child: string): Instance?
		local left = deadline - os.clock()
		if left <= 0 then
			return parent:FindFirstChild(child)
		end
		return parent:WaitForChild(child, left)
	end
	local playerGui = waitChild(Players.LocalPlayer, "PlayerGui")
	local screen = if playerGui then waitChild(playerGui, SIDE_SCREEN) else nil
	local buttons = if screen then waitChild(screen, BUTTONS) else nil
	local button = if buttons then waitChild(buttons, name) else nil
	return if button and button:IsA("GuiObject") then button else nil
end

function Badges.start()
	if started then
		return
	end
	started = true

	task.spawn(function()
		local button = findButton(GOALS_BUTTON)
		if button == nil then
			warn("[Badges] Goals side button not found")
			return
		end
		goalsBadge = Ui.badge(button)
		for _, key in { "quests", "streak", "season", "level" } do
			State.onChanged(key, refreshGoals)
		end
		refreshGoals()
	end)

	task.spawn(function()
		local button = findButton(COVE_BUTTON)
		if button == nil then
			warn("[Badges] Cove side button not found")
			return
		end
		coveBadge = Ui.badge(button)
		State.onChanged("pool", refreshCove)
		refreshCove()
	end)
end

return Badges
