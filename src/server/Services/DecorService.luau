--!strict
-- Cove decor (GDD 5.7, 4.4, 12.9): ownership, the DecorSlots stat, BuyDecor / SetDecor remotes and the decor
-- Models on the owner's plot anchors. Prices in pearls (rising per owned piece, T113) or flat Star Shells via
-- shared/DecorPrice; rows need the row Level to buy; reward-only rows come from grants.
-- Decor is owned per piece (T108): each purchase adds one piece (up to DecorRules.MaxPieces), a reward grant gives
-- exactly one, and a slot needs a piece not placed in any other slot.
-- Wonder rows (T114): one piece each (row MaxPieces), at most one Wonder placed per cove, only on
-- Config.DecorRules.WonderSpots.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local DecorPrice = require(Shared:WaitForChild("DecorPrice"))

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

local MAX_PIECES = RULES.MaxPieces

-- Number of slots 1..SLOT_COUNT holding `id`, ignoring slot `except` (0 = ignore none).
local function placedCount(slots: { any }, id: string, except: number): number
	local n = 0
	for i = 1, SLOT_COUNT do
		if i ~= except and slots[i] == id then
			n += 1
		end
	end
	return n
end

-- profile.decor = { Owned = { [id]: pieces }, Slots = { SLOT_COUNT x id or "" } } (T108: decor is owned per piece).
-- Normalises in place; this is also the migration from the old { [id] = true } shape: a legacy `true` becomes
-- max(1, slots holding the id), so every placed decor stays in the cove. Bad values are dropped, counts floored
-- and capped at MAX_PIECES.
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
	local owned = d.Owned
	local changes: { [any]: number | false } = {}
	for id, value in owned do
		if type(id) ~= "string" then
			changes[id] = false
		elseif value == true then
			changes[id] = math.min(math.max(1, placedCount(d.Slots, id, 0)), MAX_PIECES)
		elseif type(value) ~= "number" or value ~= value or value < 1 then
			changes[id] = false
		else
			local row = rowById[id]
			local cap = if row then DecorPrice.maxPiecesOf(row) else MAX_PIECES
			local pieces = math.min(math.floor(value), cap)
			if pieces ~= value then
				changes[id] = pieces
			end
		end
	end
	for id, value in changes do
		owned[id] = if value == false then nil else value
	end
	return d
end

local function piecesOf(decor: { [string]: any }, id: string): number
	local value = decor.Owned[id]
	return if type(value) == "number" then value else 0
end

-- Pieces of `id` not placed in any slot other than `except` (0 = count every slot).
local function freePieces(decor: { [string]: any }, id: string, except: number): number
	return piecesOf(decor, id) - placedCount(decor.Slots, id, except)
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

-- Reward grant ('Decor' EconomyService kind: Sets, Season, Store passes): exactly one piece. Repeated grants (a
-- pass is re-applied on every join) never stack: the count only rises to 1, never above what the player had.
function DecorService.own(player: Player, id: string)
	local profile = DataService.get(player)
	if not profile or type(id) ~= "string" or rowById[id] == nil then
		return
	end
	local decor = decorOf(profile)
	local before = piecesOf(decor, id)
	if before >= 1 then
		return
	end
	decor.Owned[id] = 1
	StateService.sync(player, STATE_KEY)
end

-- Purchase: one more piece (caller checked the cap and took the price).
local function addPiece(player: Player, profile: Profile, id: string)
	local decor = decorOf(profile)
	local row = rowById[id]
	local cap = if row then DecorPrice.maxPiecesOf(row) else MAX_PIECES
	decor.Owned[id] = math.min(piecesOf(decor, id) + 1, cap)
	StateService.sync(player, STATE_KEY)
end

-- Slot (other than `except`) holding a Wonder row, or nil (T114: at most one Wonder per cove).
local function wonderSlot(decor: { [string]: any }, except: number): number?
	for i = 1, SLOT_COUNT do
		local row = rowById[decor.Slots[i]]
		if i ~= except and row ~= nil and DecorPrice.isWonder(row) then
			return i
		end
	end
	return nil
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
	if not row or piecesOf(decor, id) < 1 or anchor == nil then
		return
	end
	if DecorPrice.isWonder(row) and not DecorPrice.isWonderSpot(i) then
		return -- T114: never build a Wonder where it does not fit (SetDecor refuses this already)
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
	local owned = piecesOf(decorOf(profile), id)
	-- T113: pearl rows cost more per extra piece (shared/DecorPrice, same function as the client Inventory).
	local price, isPearls = DecorPrice.nextPrice(row, owned)
	if price == nil then
		return -- reward-only row
	end
	local needLevel = DecorPrice.levelOf(row)
	local level = profile.level
	if (if type(level) == "number" then level else RULES.FallbackLevel) < needLevel then
		toast(player, string.format(RULES.LevelText, needLevel), "bad")
		return
	end
	if owned >= DecorPrice.maxPiecesOf(row) then
		toast(player, if DecorPrice.isWonder(row) then RULES.WonderOwnedText else RULES.MaxPiecesText, "bad")
		return
	end
	if isPearls then
		if not EconomyService.spendPearls(player, price, Config.Telemetry.Transactions.Decor) then
			toast(player, RULES.NoPearlsText, "bad")
			return
		end
	elseif not EconomyService.spendShells(player, price) then
		toast(player, RULES.NoShellsText, "bad")
		return
	end
	addPiece(player, profile, id)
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
	if decor.Slots[slot] == id then
		return -- same item (or already empty): nothing to do
	end
	-- "" always empties the slot; otherwise a piece must be free in the other slots (the piece now in this slot,
	-- if any, is freed by the swap).
	local row = if id ~= "" then rowById[id] else nil
	if id ~= "" and (row == nil or freePieces(decor, id, slot) < 1) then
		return
	end
	-- T114: a Wonder only on a roomy spot, and only one per cove (replacing the Wonder in this slot is fine).
	if row ~= nil and DecorPrice.isWonder(row) then
		if not DecorPrice.isWonderSpot(slot) then
			toast(player, RULES.WonderSpotText, "bad")
			return
		end
		if wonderSlot(decor, slot) ~= nil then
			toast(player, RULES.WonderTakenText, "bad")
			return
		end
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
