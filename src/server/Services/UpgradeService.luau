--!strict
-- Pearl upgrades (GDD 4.5): BuyUpgrade remote, cost = floor(Base * Growth ^ level + 0.5).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Bus = require(script.Parent.Parent:WaitForChild("Bus"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local Util = require(script.Parent.Parent:WaitForChild("Util"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))

local NOT_ENOUGH_TEXT = "Not enough pearls"

local UpgradeService = {}

local function findRow(id: string)
	for _, row in Config.Upgrades do
		if row.Id == id then
			return row
		end
	end
	return nil
end

local toast = Util.toaster("UpgradeService")

-- Check and level bump run without yielding (spendPearls does not yield), and the RateLimit blocks a second
-- call in the same frame, so one purchase can never be applied twice.
local function onBuy(player: Player, id: any)
	if not Util.isId(id) then
		return
	end
	if not RateLimit.check(player, "BuyUpgrade") then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local row = findRow(id)
	if not row then
		return
	end
	if type(profile.upgrades) ~= "table" then
		profile.upgrades = {}
	end
	local upgrades = profile.upgrades
	local raw = upgrades[id]
	local level = if type(raw) == "number" then math.max(0, math.floor(raw)) else 0
	if level >= row.Max then
		return
	end

	local cost = math.floor(row.Base * row.Growth ^ level + 0.5)
	if not EconomyService.spendPearls(player, cost, Config.Telemetry.Transactions.Upgrade) then
		toast(player, NOT_ENOUGH_TEXT, "bad")
		return
	end

	upgrades[id] = level + 1
	StatService.recompute(player)
	StateService.sync(player, "upgrades")
	Bus.fire(player, "BuyUpgrade", 1, { Id = id })
end

-- Tide Rank (T115) -----------------------------------------------------------------------------------
-- Pure pearl sink: no StatService.recompute, no Derived stat reads it. Rewards are granted by CosmeticService
-- on the "TideRank" Bus event (and re-granted on load when missing).

local TIDE = Config.TideRank

function UpgradeService.tideRankOf(profile: { [string]: any }): number
	local raw = profile.tideRank
	-- -inf already gave max(0, floor(-inf)) = 0, so Util.finite keeps the old result.
	if not Util.finite(raw) then
		return 0
	end
	return math.max(0, math.floor(raw))
end

function UpgradeService.tideRankCost(rank: number): number
	return math.floor(TIDE.Base * TIDE.Growth ^ rank + TIDE.Round)
end

-- True when every Config.Upgrades row is at its Max level.
function UpgradeService.allMaxed(profile: { [string]: any }): boolean
	local upgrades = profile.upgrades
	if type(upgrades) ~= "table" then
		return false
	end
	for _, row in Config.Upgrades do
		local raw = upgrades[row.Id]
		if type(raw) ~= "number" or raw < row.Max then
			return false
		end
	end
	return true
end

-- BuyTideRank takes no arguments; extra arguments are rejected.
local function onBuyTideRank(player: Player, ...: any)
	if select("#", ...) > 0 then
		return
	end
	if not RateLimit.check(player, "BuyTideRank", TIDE.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	if not UpgradeService.allMaxed(profile) then
		toast(player, TIDE.LockedToast, "bad")
		return
	end
	local rank = UpgradeService.tideRankOf(profile)
	local cost = UpgradeService.tideRankCost(rank)
	if not EconomyService.spendPearls(player, cost, Config.Telemetry.Transactions.TideRank) then
		toast(player, TIDE.NoPearlsText, "bad")
		return
	end
	local newRank = rank + 1
	profile.tideRank = newRank
	StateService.sync(player, "tideRank")
	Bus.fire(player, "TideRank", 1, { Rank = newRank })
end

function UpgradeService.init()
	StateService.provide("tideRank", function(_player: Player, profile: { [string]: any }): any
		return UpgradeService.tideRankOf(profile)
	end)
end

function UpgradeService.start()
	Remotes.event("BuyUpgrade").OnServerEvent:Connect(onBuy)
	Remotes.event("BuyTideRank").OnServerEvent:Connect(onBuyTideRank)
end

return UpgradeService
