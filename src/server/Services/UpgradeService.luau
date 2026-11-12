--!strict
-- Pearl upgrades (GDD 4.5): BuyUpgrade remote, cost = floor(Base * Growth ^ level + 0.5).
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

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[UpgradeService] toast failed: {tostring(err)}`)
	end
end

local function onBuy(player: Player, id: any)
	if typeof(id) ~= "string" or #id == 0 or #id > Config.Remote.MaxStringLen then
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

function UpgradeService.init() end

function UpgradeService.start()
	Remotes.event("BuyUpgrade").OnServerEvent:Connect(onBuy)
end

return UpgradeService
