--!strict
-- Cove decor (GDD 5.7, 4.4, 12.9): ownership, the DecorSlots stat, BuyDecor / SetDecor remotes and the decor
-- Models on the owner's plot anchors. Fixed prices in pearls or Star Shells; reward-only rows come from grants.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local Bus = require(ServerRoot:WaitForChild("Bus"))
local DecorBuilder = require(ServerRoot:WaitForChild("World"):WaitForChild("DecorBuilder"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local PlotService = require(script.Parent:WaitForChild("PlotService"))

type Profile = { [string]: any }

local STATE_KEY = "decor"
local KIND = "Decor"
local FOLDER_NAME = "Decor"
local RULES = Config.DecorRules
local LEVELS = Config.DecorSlots.Levels
local SLOT_COUNT = #LEVELS

local DecorService = {}

local rowById: { [string]: { [string]: any } } = {}
for _, row in Config.Decor do
	rowById[row.Id :: string] = row
end

local loaded: { [Player]: boolean } = {}
local plotOf: { [Player]: PlotService.Plot } = {}

local function decorOf(profile: Profile): { [string]: any }
	local d = profile.decor
	if type(d) ~= "table" then
		d = { Owned = {}, Slots = {} }
		profile.decor = d
	end
	if type(d.Owned) ~= "table" then
		d.Owned = {}
	end
	if type(d.Slots) ~= "table" then
		d.Slots = {}
	end
	for i = 1, SLOT_COUNT do
		if type(d.Slots[i]) ~= "string" then
			d.Slots[i] = ""
		end
	end
	return d
end

local function slotsForLevel(level: number): number
	local count = 0
	for _, unlock in LEVELS do
		if unlock <= level then
			count += 1
		end
	end
	return count
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[DecorService] toast failed: {tostring(err)}`)
	end
end

local function decorFolder(plot: PlotService.Plot): Instance?
	return plot.Model:FindFirstChild(FOLDER_NAME)
end

local function clearFolder(plot: PlotService.Plot)
	local folder = decorFolder(plot)
	if folder then
		folder:ClearAllChildren()
	end
end

-- Ownership -----------------------------------------------------------------------------------------

function DecorService.own(player: Player, id: string)
	local profile = DataService.get(player)
	if not profile or type(id) ~= "string" or rowById[id] == nil then
		return
	end
	decorOf(profile).Owned[id] = true
	StateService.sync(player, STATE_KEY)
end

-- Plot models ---------------------------------------------------------------------------------------

local function rebuildSlot(folder: Instance, plot: PlotService.Plot, decor: { [string]: any }, available: number, i: number)
	local name = `Slot{i}`
	local old = folder:FindFirstChild(name)
	while old do
		old:Destroy()
		old = folder:FindFirstChild(name)
	end
	if i > available then
		return
	end
	local id = decor.Slots[i]
	local row = if type(id) == "string" then rowById[id] else nil
	local anchor = plot.Anchors[i]
	if not row or decor.Owned[id] ~= true or anchor == nil then
		return
	end
	local model = DecorBuilder.build(row, anchor, folder)
	model.Name = name
end

function DecorService.rebuild(player: Player, slot: number?)
	local profile = DataService.get(player)
	local plot = PlotService.getPlot(player)
	if not profile or not plot then
		return
	end
	local folder = decorFolder(plot)
	if not folder then
		warn(`[DecorService] plot {plot.Index} has no {FOLDER_NAME} folder`)
		return
	end
	local decor = decorOf(profile)
	local available = StatService.get(player).DecorSlots
	if slot ~= nil then
		if slot >= 1 and slot <= SLOT_COUNT then
			rebuildSlot(folder, plot, decor, available, slot)
		end
		return
	end
	for i = 1, SLOT_COUNT do
		rebuildSlot(folder, plot, decor, available, i)
	end
end

-- Runs once the second of (profile loaded, plot assigned) happens.
local function tryInitial(player: Player)
	if player.Parent ~= Players or not loaded[player] or plotOf[player] == nil then
		return
	end
	DecorService.rebuild(player)
end

-- Remotes -------------------------------------------------------------------------------------------

local function onBuy(player: Player, id: any)
	if typeof(id) ~= "string" or #id == 0 or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "BuyDecor", RULES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local row = rowById[id]
	if not profile or not row then
		return
	end
	if decorOf(profile).Owned[id] == true then
		return
	end
	local pearls = row.Pearls
	local shells = row.Shells
	if type(pearls) == "number" then
		if not EconomyService.spendPearls(player, pearls, Config.Telemetry.Transactions.Decor) then
			toast(player, RULES.NoPearlsText, "bad")
			return
		end
	elseif type(shells) == "number" then
		if not EconomyService.spendShells(player, shells) then
			toast(player, RULES.NoShellsText, "bad")
			return
		end
	else
		return -- reward-only row
	end
	DecorService.own(player, id)
end

local function onSet(player: Player, slot: any, id: any)
	if typeof(slot) ~= "number" or slot ~= slot or slot % 1 ~= 0 then
		return
	end
	if typeof(id) ~= "string" or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "SetDecor", RULES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local available = math.min(StatService.get(player).DecorSlots, SLOT_COUNT)
	if slot < 1 or slot > available then
		return
	end
	local decor = decorOf(profile)
	if id ~= "" and (rowById[id] == nil or decor.Owned[id] ~= true) then
		return
	end
	decor.Slots[slot] = id
	DecorService.rebuild(player, slot)
	StateService.sync(player, STATE_KEY)
end

local function provide(_player: Player, profile: Profile): any
	local d = decorOf(profile)
	return { Owned = table.clone(d.Owned), Slots = table.clone(d.Slots) }
end

function DecorService.init()
	StateService.provide(STATE_KEY, provide)
	StatService.addSource("decor", function(_player: Player, profile: Profile, d: StatService.Derived)
		local level = profile.level
		d.DecorSlots = slotsForLevel(if type(level) == "number" then level else 1)
	end)
	EconomyService.registerKind(KIND, function(player: Player, reward: EconomyService.Reward, _source: string)
		if type(reward.Id) == "string" then
			DecorService.own(player, reward.Id)
		end
	end)
end

function DecorService.start()
	Remotes.event("BuyDecor").OnServerEvent:Connect(onBuy)
	Remotes.event("SetDecor").OnServerEvent:Connect(onSet)

	DataService.onLoaded(function(player: Player, _profile: Profile)
		if player.Parent ~= Players then
			return
		end
		loaded[player] = true
		tryInitial(player)
	end)
	PlotService.onAssigned(function(player: Player, plot: PlotService.Plot)
		if player.Parent ~= Players then
			return
		end
		plotOf[player] = plot
		tryInitial(player)
	end)
	-- ProgressService recomputes stats before firing LevelUp, so new slots are already counted.
	Bus.on(function(player: Player, event: string)
		if event == "LevelUp" then
			DecorService.rebuild(player)
		end
	end)
	-- PlotService frees the plot index first; the plot is only reused by a later PlayerAdded, and we kept
	-- our own reference, so clearing here always happens before the next owner.
	Players.PlayerRemoving:Connect(function(player: Player)
		local plot = plotOf[player] or PlotService.getPlot(player)
		if plot then
			clearFolder(plot)
		end
		plotOf[player] = nil
		loaded[player] = nil
	end)
end

return DecorService
