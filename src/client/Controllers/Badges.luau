--!strict
-- Side-button "!" badges (GDD 9 HUD): Goals while any quest, trio, weekly, streak or season tier is claimable
-- (only once Goals are unlocked) or a promo check-in strip is claimable (always, T166), Cove while the clam is full. Display only; values come from State.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Read = require(Lib:WaitForChild("Read"))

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

local num = Read.num
local tbl = Read.tbl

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

-- Promo check-in strips (T166) are shown on the Goals Today tab even while Goals are locked, so they count always.
local function promoClaimable(): boolean
	for _, raw in tbl(tbl(State.get("promos")).CheckIns) do
		if type(raw) == "table" and raw.CanClaim == true then
			return true
		end
	end
	return false
end

local function refreshGoals()
	local badge = goalsBadge
	if badge == nil then
		return
	end
	local unlocked = num(State.get("level")) >= Config.Unlocks.Goals
	badge.Visible = promoClaimable() or (unlocked and goalsClaimable())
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
-- The tab container (SideMenu.Buttons) is replaced when the layout switches between desktop and the phone
-- drawer (T55: e.g. the first layout runs before the camera reports the real viewport), so the path is
-- looked up fresh on every frame instead of waiting inside a container that may be destroyed.
local function findButton(name: string): GuiObject?
	local deadline = os.clock() + J.BadgeWait
	local function lookup(): GuiObject?
		local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local screen = playerGui and playerGui:FindFirstChild(SIDE_SCREEN)
		local buttons = screen and screen:FindFirstChild(BUTTONS)
		local button = buttons and buttons:FindFirstChild(name)
		return if button and button:IsA("GuiObject") then button else nil
	end
	local found = lookup()
	while found == nil and os.clock() < deadline do
		task.wait()
		found = lookup()
	end
	return found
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
		for _, key in { "quests", "streak", "season", "level", "promos" } do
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
