--!strict
-- Cove decor (GDD 5.7, 4.4, 12.9): ownership, the DecorSlots stat, BuyDecor / SetDecor remotes and the decor
-- Models on the owner's plot anchors. Prices in pearls (rising per owned piece, T113) or flat Star Shells via
-- shared/DecorPrice; rows need the row Level to buy; reward-only rows come from grants.
-- Decor is owned per piece (T108): each purchase adds one piece (up to DecorRules.MaxPieces), a reward grant gives
-- exactly one, and a slot needs a piece not placed in any other slot.
-- Wonder rows (T114): one piece each (row MaxPieces), at most one Wonder placed per cove, only on
-- Config.DecorRules.WonderSpots.
-- Glim statues (T116): CommissionStatue buys profile.statues[key] = true (caught keys only, once each, price from
-- shared/StatueInfo). A slot holding Config.Statues.SlotPrefix .. key shows that statue's pedestal; statues are
-- not decor pieces (no MaxPieces), each one stands in at most one spot. Curator titles at Config.Statues.Titles.
-- Decor dyes (T118): DyeDecor recolours the decor row in a spot (profile.decor.Dyes, Config.Dye, paid in pearls,
-- resets free); the dye is cleared whenever the spot's item changes. Statues are not dyeable.
-- Tide Market (T121): rows in Config.Market.Lookup.Decor are refused by BuyDecor and sold through BuyMarket("Decor",
-- id) on their UTC weekday only (same piece rules, telemetry transaction Market).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local DecorPrice = require(Shared:WaitForChild("DecorPrice"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local StatueInfo = require(Shared:WaitForChild("StatueInfo"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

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
local MARKET = Config.Market
local MARKET_DECOR: { [string]: { number } } = MARKET.Lookup[MARKET.DecorKind] or {}
local STATUES = Config.Statues
local DYE = Config.Dye
local COSMETIC_KIND = "Cosmetic"

local cosmeticById: { [string]: { [string]: any } } = {}
for _, row in Config.Cosmetics do
	cosmeticById[row.Id] = row
end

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
	-- T118: Dyes = { [tostring(spot)] = { c1?, c2? } }. Rebuilt clean: only spots holding a decor row keep a dye,
	-- and only valid palette indexes.
	local dyes: { [string]: DecorPrice.Dye } = {}
	if type(d.Dyes) == "table" then
		for key, value in d.Dyes do
			local spot = if type(key) == "string" then tonumber(key) else nil
			if spot == nil or spot % 1 ~= 0 or spot < 1 or spot > SLOT_COUNT or type(value) ~= "table" then
				continue
			end
			if rowById[d.Slots[spot]] == nil then
				continue
			end
			local c1 = if DecorPrice.validDye(value.c1) then value.c1 else nil
			local c2 = if DecorPrice.validDye(value.c2) then value.c2 else nil
			if c1 ~= nil or c2 ~= nil then
				dyes[key] = { c1 = c1, c2 = c2 }
			end
		end
	end
	d.Dyes = dyes
	return d
end

-- Dye of spot `slot` (T118), or nil.
local function dyeOf(decor: { [string]: any }, slot: number): DecorPrice.Dye?
	return decor.Dyes[tostring(slot)]
end

-- The spot's item changed (T118): its dye goes with it.
local function clearDye(decor: { [string]: any }, slot: number)
	decor.Dyes[tostring(slot)] = nil
end

local function piecesOf(decor: { [string]: any }, id: string): number
	local value = decor.Owned[id]
	return if type(value) == "number" then value else 0
end

-- Pieces of `id` not placed in any slot other than `except` (0 = count every slot).
local function freePieces(decor: { [string]: any }, id: string, except: number): number
	return piecesOf(decor, id) - placedCount(decor.Slots, id, except)
end

-- profile.statues = { [glim key] = true } (T116). Normalises in place: unknown keys and non-true values dropped.
local function statuesOf(profile: Profile): { [string]: boolean }
	local s = profile.statues
	if type(s) ~= "table" then
		s = {}
		profile.statues = s
	end
	local bad: { any } = {}
	for key, value in s do
		if type(key) ~= "string" or value ~= true or not GlimInfo.valid(key) then
			table.insert(bad, key)
		end
	end
	for _, key in bad do
		s[key] = nil
	end
	return s
end

-- True when the player has caught glim `key` at least once.
local function hasCaught(profile: Profile, key: string): boolean
	local glims = profile.glims
	local count = if type(glims) == "table" then glims[key] else nil
	return type(count) == "number" and count >= 1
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

local function rebuildSlot(
	folder: Instance,
	plot: PlotService.Plot,
	decor: { [string]: any },
	statues: { [string]: boolean },
	available: number,
	i: number
)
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
	-- T116: a statue slot builds its pedestal (the client adds the Glim) when the statue is owned.
	local statueKey = StatueInfo.keyOf(id)
	if statueKey ~= nil then
		local anchor = plot.Anchors[i]
		if statues[statueKey] ~= true or anchor == nil then
			return
		end
		local speciesId, variantId = GlimInfo.split(statueKey)
		local model = DecorBuilder.buildStatue(speciesId, variantId, anchor, folder)
		model.Name = name
		return
	end
	local row = if type(id) == "string" then rowById[id] else nil
	local anchor = plot.Anchors[i]
	if not row or piecesOf(decor, id) < 1 or anchor == nil then
		return
	end
	if DecorPrice.isWonder(row) and not DecorPrice.isWonderSpot(i) then
		return -- T114: never build a Wonder where it does not fit (SetDecor refuses this already)
	end
	local main, accent = DecorPrice.dyedColors(row, dyeOf(decor, i))
	local model = DecorBuilder.build(row, anchor, folder, { Main = main, Accent = accent })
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
	local statues = statuesOf(profile)
	local available = StatService.get(player).DecorSlots
	if slot ~= nil then
		if slot >= 1 and slot <= SLOT_COUNT then
			rebuildSlot(folder, plot, decor, statues, available, slot)
		end
		return
	end
	for i = 1, SLOT_COUNT do
		rebuildSlot(folder, plot, decor, statues, available, i)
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

-- One more piece of `row` by the normal piece rules (price curve, level, MaxPieces); pearls are logged as
-- `transaction`.
local function buyPiece(player: Player, profile: Profile, row: { [string]: any }, id: string, transaction: string)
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
		if not EconomyService.spendPearls(player, price, transaction) then
			toast(player, RULES.NoPearlsText, "bad")
			return
		end
	elseif not EconomyService.spendShells(player, price) then
		toast(player, RULES.NoShellsText, "bad")
		return
	end
	addPiece(player, profile, id)
end

local function onBuy(player: Player, id: any)
	if typeof(id) ~= "string" or #id == 0 or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "BuyDecor", RULES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local row = rowById[id]
	if not profile or not row or MARKET_DECOR[id] ~= nil then
		return -- T121: market rows are sold only through BuyMarket
	end
	buyPiece(player, profile, row, id, Config.Telemetry.Transactions.Decor)
end

-- Tide Market (T121): BuyMarket("Decor", id) buys one piece of a market decor row, only on its UTC weekday, pearls
-- only. CosmeticService handles kind "Cosmetic".
local function onMarket(player: Player, kind: any, id: any)
	if kind ~= MARKET.DecorKind then
		return
	end
	if typeof(id) ~= "string" or #id == 0 or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "BuyMarket", MARKET.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local row = rowById[id]
	local days = MARKET_DECOR[id]
	if not profile or not row or days == nil or type(row.Pearls) ~= "number" then
		return
	end
	if table.find(days, WorldClock.weekday() + 1) == nil then
		toast(player, MARKET.NotTodayText, "bad")
		return
	end
	buyPiece(player, profile, row, id, Config.Telemetry.Transactions.Market)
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
	-- T116: statue slot value: a known glim key and an owned statue. A statue stands in one spot only: placing it
	-- where it already stands elsewhere moves it (the old spot is emptied).
	if StatueInfo.isSlotId(id) then
		local key = StatueInfo.keyOf(id)
		if key == nil or statuesOf(profile)[key] ~= true then
			return
		end
		decor.Slots[slot] = id
		clearDye(decor, slot)
		DecorService.rebuild(player, slot)
		for i = 1, SLOT_COUNT do
			if i ~= slot and decor.Slots[i] == id then
				decor.Slots[i] = ""
				clearDye(decor, i)
				DecorService.rebuild(player, i)
			end
		end
		StateService.sync(player, STATE_KEY)
		return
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
	clearDye(decor, slot)
	DecorService.rebuild(player, slot)
	StateService.sync(player, STATE_KEY)
end

-- Dyes (T118) -----------------------------------------------------------------------------------------

-- DyeDecor(slot, which, index): which = DYE.Main / DYE.Accent with a palette index (paid) or DYE.ResetIndex (free
-- reset of that channel), or DYE.ResetAll with DYE.ResetIndex (free reset of both). Only an unlocked spot holding
-- a placed decor row (statues are not dyeable); rare colours need their Tide Rank; a pearl / Star Shell row never
-- gets a reward-only row's exact colour pair (shared/DecorPrice.dyeForbidden).
local function onDye(player: Player, slot: any, which: any, index: any)
	if typeof(slot) ~= "number" or slot ~= slot or slot % 1 ~= 0 then
		return
	end
	if typeof(which) ~= "string" or (which ~= DYE.Main and which ~= DYE.Accent and which ~= DYE.ResetAll) then
		return
	end
	if typeof(index) ~= "number" or (index ~= DYE.ResetIndex and not DecorPrice.validDye(index)) then
		return
	end
	if which == DYE.ResetAll and index ~= DYE.ResetIndex then
		return
	end
	if not RateLimit.check(player, "DyeDecor", DYE.RateInterval) then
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
	local id = decor.Slots[slot]
	local row = rowById[id]
	if row == nil or piecesOf(decor, id) < 1 then
		return
	end
	local current = dyeOf(decor, slot)
	if which == DYE.ResetAll then
		if current == nil then
			return
		end
		clearDye(decor, slot)
		DecorService.rebuild(player, slot)
		StateService.sync(player, STATE_KEY)
		return
	end
	local nextDye: DecorPrice.Dye = if current then table.clone(current) else {}
	local value: number? = if index == DYE.ResetIndex then nil else index
	if which == DYE.Main then
		if nextDye.c1 == value then
			return
		end
		nextDye.c1 = value
	else
		if nextDye.c2 == value then
			return
		end
		nextDye.c2 = value
	end
	if value ~= nil then
		local rank = DecorPrice.dyeRank(value)
		local have = profile.tideRank
		if rank > 0 and (if type(have) == "number" then have else 0) < rank then
			toast(player, string.format(DYE.LockedText, rank), "bad")
			return
		end
	end
	-- NOTE: a free single-channel reset is checked too, so resetting one channel cannot land on a reward pair.
	if DecorPrice.dyeForbidden(row, nextDye) then
		toast(player, DYE.ForbiddenText, "bad")
		return
	end
	if value ~= nil then
		local price = DecorPrice.dyePrice(row, value)
		if price == nil then
			return
		end
		if not EconomyService.spendPearls(player, price, Config.Telemetry.Transactions.Dye) then
			toast(player, DYE.NoPearlsText, "bad")
			return
		end
	end
	decor.Dyes[tostring(slot)] = if nextDye.c1 == nil and nextDye.c2 == nil then nil else nextDye
	DecorService.rebuild(player, slot)
	StateService.sync(player, STATE_KEY)
	if value ~= nil then
		toast(player, DYE.DyedText, "good")
	end
end

-- Glim statues (T116) --------------------------------------------------------------------------------

-- Grants every Curator title whose statue count is reached and that the player does not own yet (so each is
-- granted once; a missing one is re-granted on load). announce: toast each new title.
local function grantCuratorTitles(player: Player, profile: Profile, announce: boolean)
	local count = StatueInfo.count(statuesOf(profile))
	local cosmetics = profile.cosmetics
	local owned = if type(cosmetics) == "table" and type(cosmetics.Owned) == "table" then cosmetics.Owned else {}
	for _, step in STATUES.Titles do
		local row = cosmeticById[step.Id]
		if count < step.Count or row == nil or owned[step.Id] == true then
			continue
		end
		EconomyService.grant(player, { Kind = COSMETIC_KIND, Id = step.Id }, STATUES.RewardSource)
		if announce then
			toast(player, string.format(STATUES.RewardText, row.Name :: string), "good")
		end
	end
end

local function onCommission(player: Player, key: any)
	if typeof(key) ~= "string" or #key == 0 or #key > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "CommissionStatue", STATUES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local price = StatueInfo.price(key)
	if not profile or price == nil then
		return
	end
	if not hasCaught(profile, key) then
		toast(player, STATUES.NotCaughtText, "bad")
		return
	end
	local statues = statuesOf(profile)
	if statues[key] == true then
		toast(player, STATUES.OwnedText, "bad")
		return
	end
	if not EconomyService.spendPearls(player, price, Config.Telemetry.Transactions.Statue) then
		toast(player, STATUES.NoPearlsText, "bad")
		return
	end
	statues[key] = true
	StateService.sync(player, STATE_KEY)
	toast(player, string.format(STATUES.CommissionedText, GlimInfo.displayName(key)), "good")
	grantCuratorTitles(player, profile, true)
end

local function provide(_player: Player, profile: Profile): any
	local d = decorOf(profile)
	local dyes: { [string]: DecorPrice.Dye } = {}
	for key, dye in d.Dyes do
		dyes[key] = table.clone(dye)
	end
	return {
		Owned = table.clone(d.Owned),
		Slots = table.clone(d.Slots),
		Statues = table.clone(statuesOf(profile)),
		Dyes = dyes,
	}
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
	Remotes.event("CommissionStatue").OnServerEvent:Connect(onCommission)
	Remotes.event("DyeDecor").OnServerEvent:Connect(onDye)
	Remotes.event("BuyMarket").OnServerEvent:Connect(onMarket)

	DataService.onLoaded(function(player: Player, profile: Profile)
		if player.Parent ~= Players then
			return
		end
		grantCuratorTitles(player, profile, false)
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
