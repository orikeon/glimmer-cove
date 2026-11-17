--!strict
-- Cove panel (GDD 9): Pool tab (GDD 3.6), Upgrades tab (GDD 4.5) and Decor tab (GDD 5.7). The client only
-- displays state; purchases go through BuyUpgrade / BuyDecor, resident changes through SetResident and decor
-- placement through SetDecor (the server owns the residents list and decor slots). The decor Inventory also lists
-- Glim statues (T116): place owned ones through SetDecor, commission new ones through CommissionStatue.
-- Decor dyes (T118): the piece placed in the open spot gets a Dye section (main / accent palette rows) that fires
-- DyeDecor.
-- Upgrade cove tab (T120): one row per cove upgrade track; Buy fires BuyCoveUpgrade, the Look Inventory fires
-- ShowCoveUpgrade (purely visual plot upgrades, server-checked).
-- Tide Market tab (T121): today's market items (UTC weekday, Config.Market) as cards with a Buy button (BuyMarket),
-- then the full weekly schedule. No countdowns, timers, urgency text or badges.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Format"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local DecorPrice = require(Shared:WaitForChild("DecorPrice"))
local StatueInfo = require(Shared:WaitForChild("StatueInfo"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Sound = require(Lib:WaitForChild("Sound"))
local ItemIcon = require(Lib:WaitForChild("ItemIcon"))
local SlotGrid = require(Lib:WaitForChild("SlotGrid"))
local Inventory = require(Lib:WaitForChild("Inventory"))

local State = require(script.Parent:WaitForChild("State"))

local P = Config.Panel
local UPGRADES_TAB = "Upgrades"
local POOL_TAB = "Pool"
local DECOR_TAB = "Decor"
local EMPTY = ""
local POOL_STAT = "PoolSlots"

type UpgradeRow = {
	id: string,
	max: number,
	base: number,
	growth: number,
	frame: Frame,
	name: TextLabel,
	line: TextLabel,
	level: TextLabel,
	buy: TextButton,
	lastLevel: number?,
}

local TIDE = Config.TideRank
local tideRow: UpgradeRow? = nil

local CovePanel = {}

CovePanel.panel = (nil :: any) :: Panel.PanelObj

local rows: { UpgradeRow } = {}
local started = false

local function pearls(): number
	local v = State.get("pearls")
	return if type(v) == "number" then v else 0
end

local function levelOf(id: string, max: number): number
	local upgrades = State.get("upgrades")
	if type(upgrades) ~= "table" then
		return 0
	end
	local raw = upgrades[id]
	if type(raw) ~= "number" or raw ~= raw then
		return 0
	end
	return math.clamp(math.floor(raw), 0, max)
end

-- GDD 4.5: cost of the next level, `level` is the current level (0 first).
local function costOf(row: UpgradeRow, level: number): number
	return math.floor(row.base * row.growth ^ level + 0.5)
end

-- Tide Rank (T115) ------------------------------------------------------------------------------------
local function tideRank(): number
	local v = State.get("tideRank")
	if type(v) ~= "number" or v ~= v or v == math.huge then
		return 0
	end
	return math.max(0, math.floor(v))
end

local function tideCost(rank: number): number
	return math.floor(TIDE.Base * TIDE.Growth ^ rank + TIDE.Round)
end

local function allMaxed(): boolean
	for _, data in Config.Upgrades do
		local row = data :: any
		if levelOf(row.Id, row.Max) < row.Max then
			return false
		end
	end
	return true
end

local function setBuyLook(buy: TextButton, text: string, enabled: boolean, affordable: boolean)
	buy.Text = text
	buy.Active = enabled
	buy.AutoButtonColor = enabled
	buy.BackgroundColor3 = if enabled and affordable then Ui.colors.Good else P.Disabled
	buy.TextColor3 = if enabled and affordable then P.DarkText else Ui.colors.Text
end

-- Last row of the Upgrades tab: shown locked with a hint until every upgrade is maxed.
local function refreshTide()
	local row = tideRow
	if not row then
		return
	end
	local rank = tideRank()
	row.name.Text = string.format(TIDE.NameText, rank)
	row.level.Text = string.format(TIDE.RankText, rank)
	if allMaxed() then
		local cost = tideCost(rank)
		row.line.Text = TIDE.LineText
		setBuyLook(row.buy, Format.number(cost), true, pearls() >= cost)
	else
		row.line.Text = TIDE.LockedLine
		setBuyLook(row.buy, TIDE.LockedButton, false, false)
	end
	local last = row.lastLevel
	if last ~= nil and rank > last then
		Sound.play("ui_confirm")
		Ui.pop(row.frame)
	end
	row.lastLevel = rank
end

local function onBuyTide()
	if allMaxed() and pearls() >= tideCost(tideRank()) then
		Remotes.event("BuyTideRank"):FireServer()
	else
		Sound.play("ui_error")
	end
end

local function refresh()
	refreshTide()
	local have = pearls()
	for _, row in rows do
		local level = levelOf(row.id, row.max)
		row.level.Text = `Lv {level}/{row.max}`
		if level >= row.max then
			row.buy.Text = "Max"
			row.buy.Active = false
			row.buy.AutoButtonColor = false
			row.buy.BackgroundColor3 = P.Disabled
			row.buy.TextColor3 = Ui.colors.Text
		else
			local cost = costOf(row, level)
			local affordable = have >= cost
			row.buy.Text = Format.number(cost)
			row.buy.Active = true
			row.buy.AutoButtonColor = true
			row.buy.BackgroundColor3 = if affordable then Ui.colors.Good else P.Disabled
			row.buy.TextColor3 = if affordable then P.DarkText else Ui.colors.Text
		end
		local last = row.lastLevel
		if last ~= nil and level > last then
			Sound.play("ui_confirm")
			Ui.pop(row.frame)
		end
		row.lastLevel = level
	end
end

local function onBuy(row: UpgradeRow)
	local level = levelOf(row.id, row.max)
	if level >= row.max then
		Sound.play("ui_error")
		return
	end
	if pearls() >= costOf(row, level) then
		Remotes.event("BuyUpgrade"):FireServer(row.id)
	else
		Sound.play("ui_error")
	end
end

-- onActivate: Buy handler; nil = BuyUpgrade for this row.
local function buildRow(
	list: ScrollingFrame,
	index: number,
	data: { [string]: any },
	onActivate: (() -> ())?
): UpgradeRow
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = data.Id
	frame.LayoutOrder = index

	-- Fixed-width columns from the right edge: [inset][Buy][inset][Level], the info column fills the rest,
	-- so the Buy button can never cover the level text on narrow panels.
	local buyWidth = math.max(P.BuyButtonWidth, P.ButtonMin.X)
	local buyArea = buyWidth + P.RowInset * 2
	local rightArea = buyArea + P.UpgradeLevelWidth

	-- Icon tile on the left: a square of the row height minus the inset on both sides.
	local iconSide = math.max(0, height - P.RowInset * 2)
	local icon = Instance.new("Frame")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Position = UDim2.fromOffset(P.RowInset, P.RowInset)
	icon.Size = UDim2.fromOffset(iconSide, iconSide)
	icon.Parent = frame
	ItemIcon.glyph(icon, ItemIcon.upgradeSpec(data.Id))
	local infoLeft = P.RowInset + iconSide + P.RowTextPad

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(infoLeft, 0)
	info.Size = UDim2.new(1, -(infoLeft + rightArea), 1, 0)
	info.ClipsDescendants = true
	info.Parent = frame

	local nameLabel = Ui.label({
		Name = "Name",
		Text = data.Name,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.UpgradeNameFrac),
		Parent = info,
	})
	local lineLabel = Ui.label({
		Name = "Line",
		Text = data.Line,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, P.UpgradeNameFrac),
		Size = UDim2.fromScale(1, 1 - P.UpgradeNameFrac),
		Parent = info,
	})

	local level = Ui.label({
		Name = "Level",
		Text = "",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -buyArea, 0, 0),
		Size = UDim2.new(0, P.UpgradeLevelWidth, 1, 0),
		Parent = frame,
	})

	local buy = Panel.button(frame, "", Vector2.new(buyWidth, height - P.RowInset * 2))
	buy.Name = "Buy"
	buy.AnchorPoint = Vector2.new(1, 0.5)
	buy.Position = UDim2.new(1, -P.RowInset, 0.5, 0)

	local row: UpgradeRow = {
		id = data.Id,
		max = data.Max,
		base = data.Base,
		growth = data.Growth,
		frame = frame,
		name = nameLabel,
		line = lineLabel,
		level = level,
		buy = buy,
		lastLevel = nil,
	}
	buy.Activated:Connect(function()
		if onActivate then
			onActivate()
		else
			onBuy(row)
		end
	end)
	return row
end

-- Pool tab (GDD 3.6) ----------------------------------------------------------------------------
-- Header (rate / clam / hint) over a SlotGrid of MAX_POOL_SLOTS resident slots, updated in place. Pressing an
-- unlocked slot opens the glim Inventory for that slot (T107); every action fires SetResident and closes it.

type PendingPlace = { slot: number, key: string }
type GlimEntry = { key: string, count: number, rate: number }

local KIND_GOOD = "good"
local KIND_BAD = "bad"
local GHOST_ICON = Config.Icons.EmptyPlus.Key -- IconKey of the ghost EmptyPlus icon (empty and locked slots); glim keys never equal it
local SORT_RATE = "rate"

local poolRateLabel: TextLabel? = nil
local poolClamLabel: TextLabel? = nil
local poolGrid: SlotGrid.Grid? = nil
local poolInv: Inventory.Handle? = nil
local invSlot: number? = nil
local pendingPlace: PendingPlace? = nil
local refreshQueued = false

local function stateTable(key: string): { [any]: any }
	local v = State.get(key)
	return if type(v) == "table" then v else {}
end

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

local function poolSlotCount(): number
	return math.max(0, math.floor(num(stateTable("stats")[POOL_STAT])))
end

local function residentAt(residents: { [any]: any }, slot: number): string
	local key = residents[slot]
	return if type(key) == "string" then key else EMPTY
end

local function countOf(glims: { [any]: any }, key: string): number
	return num(glims[key])
end

-- Base slots plus every upgrade that adds PoolSlots at its max level (GDD 3.6: 3 base, up to 12).
local poolUpgradeName = ""
local function maxPoolSlots(): number
	local total = Config.Base.PoolSlots
	for _, data in Config.Upgrades do
		local row = data :: any
		if row.Stat == POOL_STAT then
			total += row.Add * row.Max
			poolUpgradeName = row.Name
		end
	end
	return total
end
local MAX_POOL_SLOTS = maxPoolSlots()

local function traitLine(key: string): string
	local speciesId = GlimInfo.split(key)
	local trait = GlimInfo.trait(speciesId)
	return if trait then trait.Line else EMPTY
end

local function rateNumber(rate: number): string
	return string.format(`%.{P.PoolRateDecimals}f`, rate)
end

local function rateText(key: string, count: number): string
	return string.format(P.PoolRateBadgeText, rateNumber(GlimInfo.poolRate(key, count)))
end

local function updatePoolHeader()
	local pool = stateTable("pool")
	if poolRateLabel then
		poolRateLabel.Text = `Pool: {Format.number(num(pool.Rate))}/min`
	end
	if poolClamLabel then
		poolClamLabel.Text = `Clam: {Format.number(num(pool.Pending))}/{Format.number(num(pool.Cap))}`
	end
end

local function drawGhost(holder: Frame)
	ItemIcon.glyph(holder, Config.Icons.EmptyPlus, { Ghost = true })
end

-- Inventory sort modes: one comparator per mode, so more modes can be added later (T107: pool rate only).
local SORTS: { [string]: (a: GlimEntry, b: GlimEntry) -> boolean } = {
	[SORT_RATE] = function(a: GlimEntry, b: GlimEntry): boolean
		if a.rate ~= b.rate then
			return a.rate > b.rate
		end
		return a.key < b.key
	end,
}

-- Every owned, valid glim key, sorted by `mode`.
local function ownedGlims(mode: string): { GlimEntry }
	local entries: { GlimEntry } = {}
	for key, raw in stateTable("glims") do
		if type(key) == "string" and key ~= EMPTY then
			local count = num(raw)
			if count >= 1 and GlimInfo.valid(key) then
				table.insert(entries, { key = key, count = count, rate = GlimInfo.poolRate(key, count) })
			end
		end
	end
	table.sort(entries, SORTS[mode] or SORTS[SORT_RATE])
	return entries
end

local function closeInventory()
	local inv = poolInv
	if inv then
		inv.close()
	end
end

local function placeResident(slot: number, key: string)
	if residentAt(stateTable("residents"), slot) ~= key then
		pendingPlace = { slot = slot, key = key }
		Remotes.event("SetResident"):FireServer(slot, key)
	end
	closeInventory()
end

-- Side-panel lines: rarity, variant (when not the default), caught count, bond, pearls/min, trait.
local function glimLines(entry: GlimEntry): { Inventory.Line }
	local key = entry.key
	local speciesId, variantId = GlimInfo.split(key)
	local species = GlimInfo.species(speciesId)
	local lines: { Inventory.Line } = {}
	if species then
		table.insert(lines, { Text = species.Rarity, Color = GlimInfo.rarityColor((GlimInfo.split(key)), Ui.colors.Text) })
		-- displayName only differs from the species name for a named, non-default variant.
		local variant = GlimInfo.variant(variantId)
		if variant and GlimInfo.displayName(key) ~= species.Name then
			table.insert(lines, { Text = variant.Name, Color = Ui.colors.Text })
		end
	end
	table.insert(lines, { Text = string.format(P.PoolCaughtText, Format.number(entry.count)) })
	table.insert(lines, {
		Text = string.format(P.PoolBondText, tostring(GlimInfo.stars(entry.count)), tostring(#Config.Glims.Bond.Thresholds)),
	})
	table.insert(lines, { Text = string.format(P.PoolInvRateText, rateNumber(entry.rate)) })
	local trait = traitLine(key)
	if trait ~= EMPTY then
		table.insert(lines, { Text = trait, Color = P.SubText })
	end
	return lines
end

local function inventoryItems(slot: number): { Inventory.Item }
	local residents = stateTable("residents")
	local slots = math.min(poolSlotCount(), MAX_POOL_SLOTS)
	local placedAt: { [string]: number } = {}
	for s = 1, slots do
		local key = residentAt(residents, s)
		if key ~= EMPTY then
			placedAt[key] = s
		end
	end

	local items: { Inventory.Item } = {}
	for _, entry in ownedGlims(SORT_RATE) do
		local key = entry.key
		local where = placedAt[key]
		local badge: string
		local badgeColor: Color3? = nil
		local action: Inventory.Action
		if where == slot then
			badge = P.PoolHereText
			badgeColor = Ui.colors.Good
			action = {
				Text = P.PoolRemoveText,
				Kind = KIND_BAD,
				OnPress = function()
					placeResident(slot, EMPTY)
				end,
			}
		elseif where ~= nil then
			badge = string.format(P.PoolOtherSlotText, where)
			action = {
				Text = P.PoolMoveText,
				Kind = KIND_GOOD,
				OnPress = function()
					placeResident(slot, key)
				end,
			}
		else
			badge = rateText(key, entry.count)
			action = {
				Text = string.format(P.PoolAssignText, slot),
				Kind = KIND_GOOD,
				OnPress = function()
					placeResident(slot, key)
				end,
			}
		end
		table.insert(items, {
			Id = key,
			Name = GlimInfo.displayName(key),
			NameColor = GlimInfo.rarityColor((GlimInfo.split(key)), Ui.colors.Text),
			IconKey = key,
			DrawIcon = function(holder: Frame)
				ItemIcon.glim(holder, key)
			end,
			Badge = badge,
			BadgeColor = badgeColor,
			Lines = glimLines(entry),
			Actions = { action },
		})
	end
	return items
end

local refreshPool: () -> ()

local function openInventory(slot: number)
	local resident = residentAt(stateTable("residents"), slot)
	local handle = Inventory.open(CovePanel.panel, {
		Title = string.format(P.PoolInvTitle, slot),
		SortText = P.PoolInvSort,
		EmptyText = P.PoolInvEmpty,
		SelectedId = if resident ~= EMPTY then resident else nil,
	})
	poolInv = handle
	invSlot = slot
	-- Back, panel close, tab change or our own close: forget the handle and drop the slot highlight.
	handle.Frame.Destroying:Once(function()
		if poolInv == handle then
			poolInv = nil
			invSlot = nil
			refreshPool()
		end
	end)
	handle.setItems(inventoryItems(slot))
	refreshPool()
end

-- Updates every slot cell in place (SlotGrid redraws an icon only when its IconKey changes), then the open
-- inventory (setItems diffs by key) or closes it when its slot became locked.
refreshPool = function()
	local grid = poolGrid
	if grid == nil then
		return
	end
	local slots = poolSlotCount()
	local residents = stateTable("residents")
	local glims = stateTable("glims")
	for n = 1, MAX_POOL_SLOTS do
		local caption = string.format(P.PoolSlotCaption, n)
		if n > slots then
			grid.set(n, {
				Caption = caption,
				IconKey = GHOST_ICON,
				DrawIcon = drawGhost,
				Locked = poolUpgradeName,
			})
			continue
		end
		local key = residentAt(residents, n)
		local open = function()
			openInventory(n)
		end
		if key ~= EMPTY then
			-- Filled slot: the income takes the caption line instead of "Slot n" (a corner badge overlapped the
			-- caption and was cut off); empty slots keep their slot number.
			grid.set(n, {
				Caption = rateText(key, countOf(glims, key)),
				Label = GlimInfo.displayName(key),
				LabelColor = GlimInfo.rarityColor((GlimInfo.split(key)), Ui.colors.Text),
				IconKey = key,
				DrawIcon = function(holder: Frame)
					ItemIcon.glim(holder, key)
				end,
				OnPress = open,
				Highlight = invSlot == n,
			})
		else
			grid.set(n, {
				Caption = caption,
				Label = P.PoolEmptyLabel,
				LabelColor = P.SubText,
				IconKey = GHOST_ICON,
				DrawIcon = drawGhost,
				OnPress = open,
				Highlight = invSlot == n,
			})
		end
	end

	local inv = poolInv
	local current = invSlot
	if inv and current then
		if current > slots then
			inv.close()
		else
			inv.setItems(inventoryItems(current))
		end
	end
end

-- Several state keys often change in one patch: coalesce them into one refresh.
local function queuePoolRefresh()
	if refreshQueued then
		return
	end
	refreshQueued = true
	task.defer(function()
		refreshQueued = false
		refreshPool()
	end)
end

local function onResidentsChanged(residents: any)
	local pending = pendingPlace
	if pending and type(residents) == "table" and residentAt(residents, pending.slot) == pending.key then
		pendingPlace = nil
		Sound.play("ui_confirm")
	end
	queuePoolRefresh()
end

local function buildPoolTab(body: Frame)
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, P.PoolHeaderHeight)
	header.Parent = body

	poolRateLabel = Ui.label({
		Name = "Rate",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(P.PoolHeaderSplit, P.PoolHeaderLineFrac),
		Parent = header,
	})
	poolClamLabel = Ui.label({
		Name = "Clam",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.fromScale(P.PoolHeaderSplit, 0),
		Size = UDim2.fromScale(1 - P.PoolHeaderSplit, P.PoolHeaderLineFrac),
		Parent = header,
	})
	local hint = Ui.label({
		Name = "Hint",
		Text = "Walk to your clam to collect",
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, P.PoolHeaderLineFrac),
		Size = UDim2.fromScale(1, 1 - P.PoolHeaderLineFrac),
		Parent = header,
	})
	Ui.hintText(hint)

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(0, P.PoolHeaderHeight + P.Pad)
	content.Size = UDim2.new(1, 0, 1, -(P.PoolHeaderHeight + P.Pad))
	content.Parent = body
	-- Built once and updated in place, so the list keeps its scroll position across state changes.
	local list = Panel.list(content)
	poolGrid = SlotGrid.new(list, { Count = MAX_POOL_SLOTS, LayoutOrder = 1 })
end

-- Decor tab (GDD 5.7, T108) ---------------------------------------------------------------------
-- A hint line over a SlotGrid of decor spots, updated in place. Pressing an unlocked spot opens the decor
-- Inventory for it: owned pieces (free count / Here), buyable rows (price) and reward-only rows (dim, From).
-- Decor is owned per piece: Buy adds one piece and keeps the window open, Place here / Remove fire SetDecor.

local DECOR_LEVELS = Config.DecorSlots.Levels
local DECOR_SLOT_COUNT = #DECOR_LEVELS
local KIND_DISABLED = "disabled"
local KIND_ACCENT = "accent" -- Inventory paints unknown kinds in the accent colour (T118 dye reset)
local DECOR_GROUP_READY = 1 -- free pieces, or the piece placed in this spot
local DECOR_GROUP_BUY = 2 -- buyable rows, cheapest next piece first (pearl rows before Star Shell rows)
local DECOR_GROUP_LOCKED = 3 -- buyable rows above the player's level (T113), lowest level first
local DECOR_GROUP_OWNED = 4 -- owned reward-only rows with every piece placed elsewhere
local DECOR_GROUP_REWARD = 5 -- reward-only rows not owned yet
local CURRENCY_PEARLS = 1
local CURRENCY_SHELLS = 2

type DecorEntry = {
	row: { [string]: any },
	index: number,
	group: number,
	currency: number,
	price: number,
	level: number,
}

local decorLockedLabel: TextLabel? = nil
local decorMain: Frame? = nil
local decorGrid: SlotGrid.Grid? = nil
local decorInv: Inventory.Handle? = nil
local decorInvSlot: number? = nil
local decorQueued = false
local decorConfirmUntil = 0
local lastDecorSig: string? = nil

local decorById: { [string]: { [string]: any } } = {}
for _, row in Config.Decor do
	decorById[row.Id :: string] = row
end

local MARKET = Config.Market
local MARKET_DECOR: { [string]: { number } } = MARKET.Lookup[MARKET.DecorKind] or {}

local function decorState(): ({ [any]: any }, { [any]: any })
	local d = stateTable("decor")
	local owned = if type(d.Owned) == "table" then d.Owned else {}
	local slots = if type(d.Slots) == "table" then d.Slots else {}
	return owned, slots
end

local function decorSlotCount(): number
	return math.clamp(math.floor(num(stateTable("stats").DecorSlots)), 0, DECOR_SLOT_COUNT)
end

local function slotId(slots: { [any]: any }, i: number): string
	local id = slots[i]
	return if type(id) == "string" then id else EMPTY
end

local function piecesOf(owned: { [any]: any }, id: string): number
	return math.max(0, math.floor(num(owned[id])))
end

-- Pieces of `id` not placed in any spot.
local function freeOf(owned: { [any]: any }, slots: { [any]: any }, id: string): number
	local placed = 0
	for i = 1, DECOR_SLOT_COUNT do
		if slotId(slots, i) == id then
			placed += 1
		end
	end
	return math.max(0, piecesOf(owned, id) - placed)
end

-- Owned Glim statues (T116): { [glim key] = true } from the decor state.
local function statuesState(): { [any]: any }
	local s = stateTable("decor").Statues
	return if type(s) == "table" then s else {}
end

local function decorSignature(): string
	local owned, slots = decorState()
	local parts: { string } = {}
	for _, row in Config.Decor do
		local pieces = piecesOf(owned, row.Id)
		if pieces >= 1 then
			table.insert(parts, `{row.Id}={pieces}`)
		end
	end
	local statueKeys: { string } = {}
	for key, value in statuesState() do
		if type(key) == "string" and value == true then
			table.insert(statueKeys, key)
		end
	end
	table.sort(statueKeys)
	for _, key in statueKeys do
		table.insert(parts, StatueInfo.slotId(key))
	end
	table.insert(parts, "|")
	local dyes = stateTable("decor").Dyes
	for i = 1, DECOR_SLOT_COUNT do
		table.insert(parts, slotId(slots, i))
		-- T118: a dye change is a confirmed decor change too.
		local dye = if type(dyes) == "table" then dyes[tostring(i)] else nil
		if type(dye) == "table" then
			table.insert(parts, `{tostring(dye.c1)}/{tostring(dye.c2)}`)
		end
	end
	return table.concat(parts, ",")
end

local function fireDecor(remote: string, ...: any)
	decorConfirmUntil = os.clock() + P.DecorConfirmWindow
	Remotes.event(remote):FireServer(...)
end

-- Price of the next piece of a buyable row: (price, isPearls); nil for reward-only rows. Same shared function
-- as the server's BuyDecor (pearl rows rise per owned piece, T113). Tide Market rows (T121) are bought only in the
-- Market tab, so the Inventory shows them like reward rows ("From: Tide Market").
local function decorPrice(owned: { [any]: any }, row: { [string]: any }): (number?, boolean)
	if MARKET_DECOR[row.Id] ~= nil then
		return nil, false
	end
	return DecorPrice.nextPrice(row, piecesOf(owned, row.Id))
end

-- T114: why a Wonder row cannot go into `slot` (too small, or another spot already holds a Wonder), or nil.
-- Same rules as the server's SetDecor.
local function wonderBlock(row: { [string]: any }, slots: { [any]: any }, slot: number): string?
	if not DecorPrice.isWonder(row) then
		return nil
	end
	if not DecorPrice.isWonderSpot(slot) then
		local names: { string } = {}
		for _, spot in Config.DecorRules.WonderSpots do
			table.insert(names, tostring(spot))
		end
		return string.format(P.DecorWonderSpotText, table.concat(names, P.DecorSpotSeparator))
	end
	for i = 1, DECOR_SLOT_COUNT do
		local other = decorById[slotId(slots, i)]
		if i ~= slot and other ~= nil and DecorPrice.isWonder(other) then
			return string.format(P.DecorWonderTakenText, i)
		end
	end
	return nil
end

local function playerLevel(): number
	return num(State.get("level"))
end

local function balance(isPearls: boolean): number
	return if isPearls then pearls() else num(State.get("shells"))
end

local function drawDecor(row: { [string]: any }): (holder: Frame) -> ()
	return function(holder: Frame)
		ItemIcon.glyph(holder, ItemIcon.decorSpec(row.Archetype, row.Color), { Color2 = row.Color2 })
	end
end

local function closeDecorInventory()
	local inv = decorInv
	if inv then
		inv.close()
	end
end

local function placeDecor(slot: number, id: string)
	local _, slots = decorState()
	if slotId(slots, slot) ~= id then
		fireDecor("SetDecor", slot, id)
	end
	closeDecorInventory()
end

local function buyDecor(id: string, price: number, isPearls: boolean)
	if balance(isPearls) >= price then
		fireDecor("BuyDecor", id)
	else
		Sound.play("ui_error")
	end
end

-- Dyes (T118) ------------------------------------------------------------------------------------------
-- On the piece placed in the open spot: a Dye section (Inventory Extra) with a main and an accent palette row.
-- The first swatch of each row is the row's own colour (free reset of that channel). Pressing a palette swatch
-- picks it; the Apply action buys it through DyeDecor (same DecorPrice.dyePrice / dyeForbidden / Tide Rank gates
-- as the server). Locked rare swatches are dimmed with a lock, and a side line names their Tide Rank.

local DYE = Config.Dye
local DYE_UI = DYE.Ui
local PALETTE = DYE.Palette
local DYE_KEY_SEP = "/"

type DyePick = { slot: number, which: string, index: number }
local dyePick: DyePick? = nil

-- First normal and first rare palette index (for the price line).
local DYE_NORMAL_INDEX = 0
local DYE_RARE_INDEX = 0
for index = 1, #PALETTE do
	if DecorPrice.dyeRank(index) > 0 then
		if DYE_RARE_INDEX == 0 then
			DYE_RARE_INDEX = index
		end
	elseif DYE_NORMAL_INDEX == 0 then
		DYE_NORMAL_INDEX = index
	end
end

-- Dye of spot `slot` from the decor state, or nil.
local function dyeAt(slot: number): DecorPrice.Dye?
	local dyes = stateTable("decor").Dyes
	local raw = if type(dyes) == "table" then dyes[tostring(slot)] else nil
	if type(raw) ~= "table" then
		return nil
	end
	local c1 = if DecorPrice.validDye(raw.c1) then raw.c1 else nil
	local c2 = if DecorPrice.validDye(raw.c2) then raw.c2 else nil
	if c1 == nil and c2 == nil then
		return nil
	end
	return { c1 = c1, c2 = c2 }
end

local function dyeLocked(index: number): boolean
	return tideRank() < DecorPrice.dyeRank(index)
end

-- The spot's dye with `which` set to `index` (DYE.ResetIndex = back to the row colour).
local function withDye(dye: DecorPrice.Dye?, which: string, index: number): DecorPrice.Dye
	local nextDye: DecorPrice.Dye = if dye then table.clone(dye) else {}
	local value: number? = if index == DYE.ResetIndex then nil else index
	if which == DYE.Main then
		nextDye.c1 = value
	else
		nextDye.c2 = value
	end
	return nextDye
end

local function channelOf(dye: DecorPrice.Dye?, which: string): number
	local value = if dye == nil then nil elseif which == DYE.Main then dye.c1 else dye.c2
	return value or DYE.ResetIndex
end

-- Grid / item icon in the spot's dyed colours. IconKey changes with the colours so the icon is redrawn.
local function dyedIcon(row: { [string]: any }, dye: DecorPrice.Dye?): (string, (holder: Frame) -> ())
	local main, accent = DecorPrice.dyedColors(row, dye)
	local key = row.Id
	if dye ~= nil and main ~= nil and accent ~= nil then
		key = row.Id .. DYE_KEY_SEP .. main:ToHex() .. DYE_KEY_SEP .. accent:ToHex()
	end
	return key, function(holder: Frame)
		ItemIcon.glyph(holder, ItemIcon.decorSpec(row.Archetype, main), { Color2 = accent })
	end
end

local refreshDecorLater: () -> ()

local function pickDye(slot: number, which: string, index: number)
	local dye = dyeAt(slot)
	if index == DYE.ResetIndex then
		-- Free reset of one channel: no confirmation needed.
		dyePick = nil
		if channelOf(dye, which) ~= DYE.ResetIndex then
			fireDecor("DyeDecor", slot, which, DYE.ResetIndex)
		end
		refreshDecorLater()
		return
	end
	if dyeLocked(index) then
		Sound.play("ui_error")
		return
	end
	if channelOf(dye, which) == index then
		dyePick = nil
	else
		dyePick = { slot = slot, which = which, index = index }
	end
	refreshDecorLater()
end

-- One palette row: Original swatch, then every palette colour.
local function drawDyeRow(holder: Frame, order: number, slot: number, row: { [string]: any }, which: string, title: string): number
	local dye = dyeAt(slot)
	local current = channelOf(dye, which)
	local pick = dyePick
	local picked = if pick and pick.slot == slot and pick.which == which then pick.index else nil
	order += 1
	Ui.label({
		Name = "DyeTitle",
		Text = title,
		TextColor3 = Ui.colors.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, DYE_UI.LabelHeight),
		LayoutOrder = order,
		Parent = holder,
	})
	order += 1
	local rowFrame = Instance.new("Frame")
	rowFrame.Name = "DyeRow"
	rowFrame.BackgroundTransparency = 1
	rowFrame.BorderSizePixel = 0
	rowFrame.Size = UDim2.fromScale(1, 0)
	rowFrame.AutomaticSize = Enum.AutomaticSize.Y
	rowFrame.LayoutOrder = order
	rowFrame.Parent = holder
	local grid = Instance.new("UIGridLayout")
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.CellSize = UDim2.fromOffset(DYE_UI.Swatch, DYE_UI.Swatch)
	grid.CellPadding = UDim2.fromOffset(DYE_UI.SwatchGap, DYE_UI.SwatchGap)
	grid.Parent = rowFrame
	-- Room for the selection stroke.
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, DYE_UI.SelectedStroke)
	pad.PaddingBottom = UDim.new(0, DYE_UI.SelectedStroke)
	pad.PaddingLeft = UDim.new(0, DYE_UI.SelectedStroke)
	pad.PaddingRight = UDim.new(0, DYE_UI.SelectedStroke)
	pad.Parent = rowFrame

	local original = if which == DYE.Main then row.Color else row.Color2
	for index = DYE.ResetIndex, #PALETTE do
		local isOriginal = index == DYE.ResetIndex
		local locked = not isOriginal and dyeLocked(index)
		local color = if isOriginal
			then (if typeof(original) == "Color3" then original else Config.DecorShapes.FallbackColor)
			else PALETTE[index].Color
		local swatch = Ui.button({
			Name = if isOriginal then DYE.OriginalText else PALETTE[index].Name,
			Text = if isOriginal then DYE_UI.OriginalGlyph elseif locked then DYE_UI.LockedGlyph else EMPTY,
			TextColor3 = P.DarkText,
			BackgroundColor3 = color,
			BackgroundTransparency = if locked then DYE_UI.LockedAlpha else 0,
			Selectable = true,
			LayoutOrder = index,
			Parent = rowFrame,
		})
		Ui.corner(swatch)
		local chosen = if picked ~= nil then index == picked else index == current
		Ui.stroke(
			swatch,
			if chosen then Ui.colors.Accent else P.SubText,
			if chosen then DYE_UI.SelectedStroke else DYE_UI.Stroke
		)
		-- The connection dies with the swatch (the Extra frame is cleared on every redraw).
		swatch.Activated:Connect(function()
			Sound.play("ui_click")
			pickDye(slot, which, index)
		end)
	end
	return order
end

local function drawDye(slot: number, row: { [string]: any }): (holder: Frame) -> ()
	return function(holder: Frame)
		local layout = Instance.new("UIListLayout")
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0, DYE_UI.SwatchGap)
		layout.Parent = holder
		local order = drawDyeRow(holder, 0, slot, row, DYE.Main, DYE.MainText)
		drawDyeRow(holder, order, slot, row, DYE.Accent, DYE.AccentText)
	end
end

-- Lines, Extra key and actions of the Dye section for `row` placed in `slot`.
local function dyeSection(slot: number, row: { [string]: any }): ({ Inventory.Line }, string, { Inventory.Action })
	local dye = dyeAt(slot)
	local pick = dyePick
	if pick and pick.slot ~= slot then
		pick = nil
	end
	local lines: { Inventory.Line } = {
		{ Text = DYE.SectionText, Color = Ui.colors.Text },
	}
	local normal = if DYE_NORMAL_INDEX > 0 then DecorPrice.dyePrice(row, DYE_NORMAL_INDEX) else nil
	local rare = if DYE_RARE_INDEX > 0 then DecorPrice.dyePrice(row, DYE_RARE_INDEX) else nil
	if normal ~= nil then
		table.insert(lines, {
			Text = string.format(DYE.PriceText, Format.number(normal), Format.number(rare or normal)),
		})
	end
	for index = 1, #PALETTE do
		if dyeLocked(index) then
			table.insert(lines, {
				Text = string.format(DYE.RankText, PALETTE[index].Name, DecorPrice.dyeRank(index)),
				Color = P.SubText,
			})
		end
	end

	local actions: { Inventory.Action } = {}
	if pick then
		local which = pick.which
		local index = pick.index
		local price = DecorPrice.dyePrice(row, index) or 0
		local forbidden = DecorPrice.dyeForbidden(row, withDye(dye, which, index))
		if forbidden then
			table.insert(lines, { Text = DYE.ForbiddenLine, Color = Ui.colors.Bad })
		end
		local ok = not forbidden and not dyeLocked(index) and pearls() >= price
		table.insert(actions, {
			Text = string.format(
				DYE.ApplyText,
				if which == DYE.Main then DYE.MainShort else DYE.AccentShort,
				PALETTE[index].Name,
				Format.number(price)
			),
			Kind = if ok then KIND_GOOD else KIND_DISABLED,
			OnPress = function()
				fireDecor("DyeDecor", slot, which, index)
				dyePick = nil
				refreshDecorLater()
			end,
		})
	end
	if dye ~= nil then
		table.insert(actions, {
			Text = DYE.ResetText,
			Kind = KIND_ACCENT,
			OnPress = function()
				fireDecor("DyeDecor", slot, DYE.ResetAll, DYE.ResetIndex)
				dyePick = nil
				refreshDecorLater()
			end,
		})
	end
	local key = table.concat({
		tostring(channelOf(dye, DYE.Main)),
		tostring(channelOf(dye, DYE.Accent)),
		if pick then pick.which else EMPTY,
		if pick then tostring(pick.index) else EMPTY,
		tostring(tideRank()),
	}, DYE_KEY_SEP)
	return lines, key, actions
end

-- Order: rows with free pieces or placed in this spot, then buyable rows by next price (pearls before Star
-- Shells), then level-locked rows by level, then owned reward-only rows with nothing free, then reward-only rows
-- not owned. Ties keep Config.Decor order.
local function decorEntries(owned: { [any]: any }, slots: { [any]: any }, slot: number): { DecorEntry }
	local current = slotId(slots, slot)
	local lvl = playerLevel()
	local entries: { DecorEntry } = {}
	for index, row in Config.Decor do
		local id = row.Id
		local price, isPearls = decorPrice(owned, row)
		local needLevel = DecorPrice.levelOf(row)
		local group: number
		if id == current then
			group = DECOR_GROUP_READY
		elseif freeOf(owned, slots, id) >= 1 then
			-- T114: a free Wonder that cannot go into this spot sorts with the owned rows that cannot be placed.
			group = if wonderBlock(row, slots, slot) == nil then DECOR_GROUP_READY else DECOR_GROUP_OWNED
		elseif price ~= nil and lvl < needLevel then
			group = DECOR_GROUP_LOCKED
		elseif price ~= nil then
			group = DECOR_GROUP_BUY
		elseif piecesOf(owned, id) >= 1 then
			group = DECOR_GROUP_OWNED
		else
			group = DECOR_GROUP_REWARD
		end
		table.insert(entries, {
			row = row,
			index = index,
			group = group,
			currency = if isPearls then CURRENCY_PEARLS else CURRENCY_SHELLS,
			price = price or 0,
			level = needLevel,
		})
	end
	table.sort(entries, function(a: DecorEntry, b: DecorEntry): boolean
		if a.group ~= b.group then
			return a.group < b.group
		end
		if a.group == DECOR_GROUP_LOCKED and a.level ~= b.level then
			return a.level < b.level
		end
		if a.group == DECOR_GROUP_BUY or a.group == DECOR_GROUP_LOCKED then
			if a.currency ~= b.currency then
				return a.currency < b.currency
			end
			if a.price ~= b.price then
				return a.price < b.price
			end
		end
		return a.index < b.index
	end)
	return entries
end

local function decorItems(slot: number): { Inventory.Item }
	local owned, slots = decorState()
	local current = slotId(slots, slot)
	local items: { Inventory.Item } = {}
	for _, entry in decorEntries(owned, slots, slot) do
		local row = entry.row
		local id: string = row.Id
		local pieces = piecesOf(owned, id)
		local free = freeOf(owned, slots, id)
		local here = id == current
		local price, isPearls = decorPrice(owned, row)
		local needLevel = entry.level
		local levelLocked = price ~= nil and playerLevel() < needLevel
		local tier = DecorPrice.tierOf(row)
		local maxPieces = DecorPrice.maxPiecesOf(row)
		local blocked = if here then nil else wonderBlock(row, slots, slot)

		-- Side panel: tier, archetype, owned / free pieces, Wonder rule and spot reason (T114), level gate, next
		-- piece's price or where reward-only decor comes from.
		local lines: { Inventory.Line } = {
			{ Text = P.DecorTierText[tier] or tier, Color = Ui.colors.Text },
			{ Text = row.Archetype, Color = Ui.colors.Text },
			{ Text = string.format(P.DecorOwnedText, pieces, free) },
		}
		if DecorPrice.isWonder(row) then
			table.insert(lines, { Text = P.DecorWonderRuleText, Color = Ui.colors.Text })
		end
		if blocked ~= nil then
			table.insert(lines, { Text = blocked, Color = Ui.colors.Bad })
		end
		if levelLocked then
			table.insert(lines, { Text = string.format(P.DecorNeedsLevelText, needLevel), Color = Ui.colors.Bad })
		end
		if price ~= nil then
			table.insert(lines, {
				Text = string.format(if isPearls then P.DecorPricePearlsText else P.DecorPriceShellsText, Format.number(price)),
			})
		else
			table.insert(lines, { Text = string.format(P.DecorFromText, tostring(row.Source or EMPTY)) })
		end

		local actions: { Inventory.Action } = {}
		if here then
			table.insert(actions, {
				Text = P.DecorRemoveText,
				Kind = KIND_BAD,
				OnPress = function()
					placeDecor(slot, EMPTY)
				end,
			})
		elseif free >= 1 and blocked == nil then
			table.insert(actions, {
				Text = P.DecorPlaceText,
				Kind = KIND_GOOD,
				OnPress = function()
					placeDecor(slot, id)
				end,
			})
		end
		if price ~= nil then
			if pieces >= maxPieces then
				table.insert(actions, { Text = string.format(P.DecorMaxText, maxPieces), Kind = KIND_DISABLED })
			elseif levelLocked then
				table.insert(actions, { Text = string.format(P.DecorLevelText, needLevel), Kind = KIND_DISABLED })
			else
				local cost: number = price
				local affordable = balance(isPearls) >= cost
				-- Buying keeps the window open: the next setItems shows 'Place here' for the new piece.
				table.insert(actions, {
					Text = string.format(if isPearls then P.DecorBuyPearlsText else P.DecorBuyShellsText, Format.number(cost)),
					Kind = if affordable then KIND_GOOD else KIND_DISABLED,
					OnPress = function()
						buyDecor(id, cost, isPearls)
					end,
				})
			end
		end

		local badge: string? = nil
		local badgeColor: Color3? = nil
		if here then
			badge = P.DecorHereText
			badgeColor = Ui.colors.Good
		elseif blocked ~= nil then
			badge = P.DecorWonderBadge
			badgeColor = Ui.colors.Bad
		elseif pieces >= 1 then
			badge = string.format(P.DecorFreeBadge, free)
		elseif levelLocked then
			badge = string.format(P.DecorSlotLockText, needLevel)
		elseif price ~= nil then
			badge = string.format(if isPearls then P.DecorPearlsBadge else P.DecorShellsBadge, Format.number(price))
		end

		-- T118: the piece in this spot shows its dyed colours and the Dye section.
		local iconKey: string = id
		local drawIcon = drawDecor(row)
		local extra: ((holder: Frame) -> ())? = nil
		local extraKey: string? = nil
		if here and pieces >= 1 then
			iconKey, drawIcon = dyedIcon(row, dyeAt(slot))
			local dyeLines, key, dyeActions = dyeSection(slot, row)
			for _, line in dyeLines do
				table.insert(lines, line)
			end
			for _, action in dyeActions do
				table.insert(actions, action)
			end
			extra = drawDye(slot, row)
			extraKey = key
		end

		table.insert(items, {
			Id = id,
			Name = row.Name,
			IconKey = iconKey,
			DrawIcon = drawIcon,
			Badge = badge,
			BadgeColor = badgeColor,
			Dim = entry.group == DECOR_GROUP_REWARD or entry.group == DECOR_GROUP_LOCKED or blocked ~= nil,
			Lines = lines,
			Actions = actions,
			Extra = extra,
			ExtraKey = extraKey,
		})
	end
	return items
end

-- Statues section (T116) ---------------------------------------------------------------------------
-- Appended after the decor rows: owned statues (this spot, then free, then standing elsewhere), then caught glim
-- keys without a statue, cheapest first, with a Commission button (CommissionStatue; same StatueInfo.price as the
-- server). Item ids are the statue slot values, so they never collide with decor ids.
-- NOTE: Inventory has no section headers; the section is the group of items after the decor rows, and every
-- statue item's first side line names it (Config.Statues.SectionText).

local STATUES = Config.Statues
local STATUE_GROUP_HERE = 1
local STATUE_GROUP_FREE = 2
local STATUE_GROUP_ELSEWHERE = 3
local STATUE_GROUP_COMMISSION = 4

type StatueEntry = { key: string, name: string, group: number, price: number, spot: number? }

local function drawStatue(key: string): (holder: Frame) -> ()
	return function(holder: Frame)
		ItemIcon.glim(holder, key)
	end
end

local function statueEntries(slots: { [any]: any }, slot: number): { StatueEntry }
	local placedAt: { [string]: number } = {}
	for i = 1, DECOR_SLOT_COUNT do
		local key = StatueInfo.keyOf(slotId(slots, i))
		if key ~= nil and (placedAt[key] == nil or i == slot) then
			placedAt[key] = i
		end
	end
	local owned = statuesState()
	local entries: { StatueEntry } = {}
	for key, raw in stateTable("glims") do
		if type(key) ~= "string" or num(raw) < 1 then
			continue
		end
		local price = StatueInfo.price(key)
		if price == nil then
			continue
		end
		local spot = placedAt[key]
		local group: number
		if owned[key] ~= true then
			group = STATUE_GROUP_COMMISSION
		elseif spot == slot then
			group = STATUE_GROUP_HERE
		elseif spot == nil then
			group = STATUE_GROUP_FREE
		else
			group = STATUE_GROUP_ELSEWHERE
		end
		table.insert(entries, { key = key, name = GlimInfo.displayName(key), group = group, price = price, spot = spot })
	end
	table.sort(entries, function(a: StatueEntry, b: StatueEntry): boolean
		if a.group ~= b.group then
			return a.group < b.group
		end
		if a.group == STATUE_GROUP_COMMISSION and a.price ~= b.price then
			return a.price < b.price
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.key < b.key
	end)
	return entries
end

local function statueItems(slot: number): { Inventory.Item }
	local _, slots = decorState()
	local items: { Inventory.Item } = {}
	for _, entry in statueEntries(slots, slot) do
		local key = entry.key
		local id = StatueInfo.slotId(key)
		local speciesId = GlimInfo.split(key)
		local species = GlimInfo.species(speciesId)
		local lines: { Inventory.Line } = {
			{ Text = STATUES.SectionText, Color = Ui.colors.Text },
			{ Text = if species then species.Rarity else EMPTY, Color = GlimInfo.rarityColor((GlimInfo.split(key)), Ui.colors.Text) },
			{ Text = STATUES.InfoText, Color = P.SubText },
		}
		local actions: { Inventory.Action } = {}
		local badge: string? = nil
		local badgeColor: Color3? = nil
		local group = entry.group
		if group == STATUE_GROUP_HERE then
			badge = P.DecorHereText
			badgeColor = Ui.colors.Good
			table.insert(actions, {
				Text = P.DecorRemoveText,
				Kind = KIND_BAD,
				OnPress = function()
					placeDecor(slot, EMPTY)
				end,
			})
		elseif group == STATUE_GROUP_FREE then
			table.insert(lines, { Text = STATUES.UnplacedText })
			table.insert(actions, {
				Text = P.DecorPlaceText,
				Kind = KIND_GOOD,
				OnPress = function()
					placeDecor(slot, id)
				end,
			})
		elseif group == STATUE_GROUP_ELSEWHERE then
			local spot = entry.spot or 0
			table.insert(lines, { Text = string.format(STATUES.OtherSpotText, spot) })
			badge = string.format(STATUES.OtherSpotBadge, spot)
			-- The server moves it: the other spot is emptied.
			table.insert(actions, {
				Text = STATUES.MoveText,
				Kind = KIND_GOOD,
				OnPress = function()
					placeDecor(slot, id)
				end,
			})
		else
			local cost = entry.price
			local affordable = pearls() >= cost
			table.insert(lines, { Text = string.format(STATUES.PriceText, Format.number(cost)) })
			badge = string.format(STATUES.PriceBadge, Format.number(cost))
			-- Commissioning keeps the window open: the next setItems shows 'Place here' for the new statue.
			table.insert(actions, {
				Text = string.format(STATUES.CommissionText, Format.number(cost)),
				Kind = if affordable then KIND_GOOD else KIND_DISABLED,
				OnPress = function()
					if pearls() >= cost then
						fireDecor("CommissionStatue", key)
					else
						Sound.play("ui_error")
					end
				end,
			})
		end
		table.insert(items, {
			Id = id,
			Name = string.format(STATUES.NameText, entry.name),
			NameColor = GlimInfo.rarityColor((GlimInfo.split(key)), Ui.colors.Text),
			IconKey = id,
			DrawIcon = drawStatue(key),
			Badge = badge,
			BadgeColor = badgeColor,
			Dim = group == STATUE_GROUP_ELSEWHERE,
			Lines = lines,
			Actions = actions,
		})
	end
	return items
end

-- Decor rows, then the Statues section.
local function spotItems(slot: number): { Inventory.Item }
	local items = decorItems(slot)
	for _, item in statueItems(slot) do
		table.insert(items, item)
	end
	return items
end

local refreshDecor: () -> ()

local function openDecorInventory(slot: number)
	local _, slots = decorState()
	local current = slotId(slots, slot)
	local handle = Inventory.open(CovePanel.panel, {
		Title = string.format(P.DecorInvTitle, slot),
		EmptyText = P.DecorInvEmpty,
		SelectedId = if current ~= EMPTY then current else nil,
	})
	decorInv = handle
	decorInvSlot = slot
	dyePick = nil
	-- Back, panel close, tab change or our own close: forget the handle and drop the spot highlight.
	handle.Frame.Destroying:Once(function()
		if decorInv == handle then
			decorInv = nil
			decorInvSlot = nil
			dyePick = nil
			refreshDecor()
		end
	end)
	handle.setItems(spotItems(slot))
	refreshDecor()
end

-- Updates every spot cell in place (SlotGrid redraws an icon only when its IconKey changes), then the open
-- inventory (setItems diffs by Id) or closes it when its spot became locked.
refreshDecor = function()
	local grid = decorGrid
	local main = decorMain
	local lockedLabel = decorLockedLabel
	if grid == nil or main == nil or lockedLabel == nil then
		return
	end
	local available = decorSlotCount()
	lockedLabel.Visible = available == 0
	main.Visible = available > 0
	if available == 0 then
		closeDecorInventory()
		return
	end

	local _, slots = decorState()
	for n = 1, DECOR_SLOT_COUNT do
		local caption = string.format(P.DecorSlotCaption, n)
		if n > available then
			grid.set(n, {
				Caption = caption,
				IconKey = GHOST_ICON,
				DrawIcon = drawGhost,
				Locked = string.format(P.DecorSlotLockText, DECOR_LEVELS[n]),
			})
			continue
		end
		local open = function()
			openDecorInventory(n)
		end
		local id = slotId(slots, n)
		local row = decorById[id]
		local statueKey = StatueInfo.keyOf(id)
		if statueKey ~= nil and statuesState()[statueKey] == true then
			grid.set(n, {
				Caption = caption,
				Label = string.format(STATUES.NameText, GlimInfo.displayName(statueKey)),
				IconKey = id,
				DrawIcon = drawStatue(statueKey),
				OnPress = open,
				Highlight = decorInvSlot == n,
			})
		elseif row then
			local iconKey, drawIcon = dyedIcon(row, dyeAt(n))
			grid.set(n, {
				Caption = caption,
				Label = row.Name,
				IconKey = iconKey,
				DrawIcon = drawIcon,
				OnPress = open,
				Highlight = decorInvSlot == n,
			})
		else
			grid.set(n, {
				Caption = caption,
				Label = P.DecorEmptyLabel,
				LabelColor = P.SubText,
				IconKey = GHOST_ICON,
				DrawIcon = drawGhost,
				OnPress = open,
				Highlight = decorInvSlot == n,
			})
		end
	end

	local inv = decorInv
	local current = decorInvSlot
	if inv and current then
		if current > available then
			inv.close()
		else
			inv.setItems(spotItems(current))
		end
	end
end

-- Several state keys often change in one patch: coalesce them into one refresh.
local function queueDecorRefresh()
	if decorQueued then
		return
	end
	decorQueued = true
	task.defer(function()
		decorQueued = false
		refreshDecor()
	end)
end
refreshDecorLater = queueDecorRefresh

local function onDecorChanged()
	local sig = decorSignature()
	if lastDecorSig ~= nil and sig ~= lastDecorSig and os.clock() <= decorConfirmUntil then
		decorConfirmUntil = 0
		Sound.play("ui_confirm")
	end
	lastDecorSig = sig
	queueDecorRefresh()
end

local function buildDecorTab(body: Frame)
	local locked = Ui.label({
		Name = "Locked",
		Text = string.format(P.DecorLockedText, Config.Unlocks.Decor),
		TextColor3 = P.SubText,
		Size = UDim2.new(1, 0, 0, Panel.rowHeight()),
		Visible = false,
		Parent = body,
	})
	Ui.hintText(locked)
	decorLockedLabel = locked

	local main = Instance.new("Frame")
	main.Name = "Main"
	main.BackgroundTransparency = 1
	main.BorderSizePixel = 0
	main.Size = UDim2.fromScale(1, 1)
	main.Visible = false
	main.Parent = body
	decorMain = main

	local hint = Ui.label({
		Name = "Hint",
		Text = P.DecorHintText,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, P.DecorHintHeight),
		Parent = main,
	})
	Ui.hintText(hint)

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(0, P.DecorHintHeight + P.Pad)
	content.Size = UDim2.new(1, 0, 1, -(P.DecorHintHeight + P.Pad))
	content.Parent = main
	-- Built once and updated in place, so the list keeps its scroll position across state changes.
	local list = Panel.list(content)
	decorGrid = SlotGrid.new(list, { Count = DECOR_SLOT_COUNT, LayoutOrder = 1 })
end

-- Upgrade cove tab (T120) -----------------------------------------------------------------------
-- A hint line over one row per Config.CoveUpgradeTracks track: [shown look icon][track name / showing + next]
-- [Look][Buy]. Buy fires BuyCoveUpgrade (next level in order); Look opens an Inventory of the track's looks
-- (default + every level) where an owned look is shown through ShowCoveUpgrade and the next level can be bought.
-- The server checks order, price and ownership; the client only mirrors state.cove.

local CU_UI = Config.CoveUpgrades.Ui
local COVE_TAB = CU_UI.TabName
local COVE_DEFAULT_ID = "default" -- Inventory item Id of the default look (level id "")
local COVE_ICON_PREFIX = "cove_"

type CoveTrack = typeof(Config.CoveUpgradeTracks[1])
type CoveLevel = typeof(Config.CoveUpgradeTracks[1].Levels[1])
type CoveRow = {
	track: CoveTrack,
	frame: Frame,
	icon: Frame,
	iconKey: string?,
	line: TextLabel,
	buy: TextButton,
	lastOwned: number?,
	lastShown: number?,
}

local coveRows: { CoveRow } = {}
local coveInv: Inventory.Handle? = nil
local coveInvTrack: CoveTrack? = nil
local coveQueued = false
local coveConfirmUntil = 0

-- Owned level count (0..#Levels) of `track` from state.cove.
local function coveOwned(track: CoveTrack): number
	local cove = stateTable("cove")
	local owned = if type(cove.owned) == "table" then cove.owned else {}
	local n = owned[track.Id]
	if type(n) ~= "number" or n ~= n then
		return 0
	end
	return math.clamp(math.floor(n), 0, #track.Levels)
end

-- Index (1..#Levels) of the shown level, 0 = the default look.
local function coveShownIndex(track: CoveTrack): number
	local cove = stateTable("cove")
	local shown = if type(cove.shown) == "table" then cove.shown else {}
	local id = shown[track.Id]
	if type(id) ~= "string" or id == EMPTY then
		return 0
	end
	for i, level in track.Levels do
		if level.Id == id and i <= coveOwned(track) then
			return i
		end
	end
	return 0
end

local function coveLevelName(track: CoveTrack, index: number): string
	local level = track.Levels[index]
	return if level then level.Name else track.DefaultName
end

local function coveSpec(track: CoveTrack, index: number): ItemIcon.IconSpec
	local level = track.Levels[index]
	if level then
		return { Glyph = level.Glyph, Color = level.Color, Key = `{COVE_ICON_PREFIX}{track.Id}_{level.Id}` }
	end
	return { Glyph = track.DefaultGlyph, Color = track.DefaultColor, Key = `{COVE_ICON_PREFIX}{track.Id}_{COVE_DEFAULT_ID}` }
end

local function fireCove(remote: string, ...: any)
	coveConfirmUntil = os.clock() + CU_UI.ConfirmWindow
	Remotes.event(remote):FireServer(...)
end

local function buyCove(track: CoveTrack)
	local level = track.Levels[coveOwned(track) + 1]
	if level == nil or pearls() < level.Pearls then
		Sound.play("ui_error")
		return
	end
	fireCove("BuyCoveUpgrade", track.Id)
end

local function showCove(track: CoveTrack, index: number)
	if index > coveOwned(track) or index == coveShownIndex(track) then
		Sound.play("ui_error")
		return
	end
	local level = track.Levels[index]
	fireCove("ShowCoveUpgrade", track.Id, if level then level.Id else EMPTY)
end

-- One Inventory item per look of `track`: the default (index 0) then every level in order.
local function coveItems(track: CoveTrack): { Inventory.Item }
	local owned = coveOwned(track)
	local shown = coveShownIndex(track)
	local have = pearls()
	local items: { Inventory.Item } = {}
	for index = 0, #track.Levels do
		local level: CoveLevel? = track.Levels[index]
		local spec = coveSpec(track, index)
		local isOwned = index <= owned
		local lines: { Inventory.Line } = { { Text = if level then level.Line else track.DefaultLine } }
		local badge: string
		local badgeColor: Color3? = nil
		local action: Inventory.Action
		if index == shown then
			badge = CU_UI.ShownBadge
			badgeColor = Ui.colors.Good
			action = { Text = CU_UI.ShownText, Kind = KIND_DISABLED }
		elseif isOwned then
			badge = if level then CU_UI.OwnedBadge else CU_UI.DefaultBadge
			action = {
				Text = CU_UI.ShowText,
				Kind = KIND_GOOD,
				OnPress = function()
					showCove(track, index)
				end,
			}
		else
			local price = if level then level.Pearls else 0
			badge = string.format(CU_UI.PriceBadge, Format.number(price))
			if index == owned + 1 then
				action = {
					Text = string.format(CU_UI.BuyText, Format.number(price)),
					Kind = if have >= price then KIND_GOOD else KIND_DISABLED,
					OnPress = function()
						buyCove(track)
					end,
				}
			else
				action = {
					Text = string.format(CU_UI.LockedText, coveLevelName(track, index - 1)),
					Kind = KIND_DISABLED,
				}
			end
		end
		if level then
			table.insert(lines, {
				Text = if isOwned then CU_UI.OwnedText else string.format(CU_UI.PriceText, Format.number(level.Pearls)),
				Color = if isOwned then Ui.colors.Good else P.SubText,
			})
		end
		table.insert(items, {
			Id = if level then level.Id else COVE_DEFAULT_ID,
			Name = coveLevelName(track, index),
			IconKey = spec.Key,
			DrawIcon = function(holder: Frame)
				ItemIcon.glyph(holder, spec)
			end,
			Badge = badge,
			BadgeColor = badgeColor,
			Dim = not isOwned,
			Lines = lines,
			Actions = { action },
		})
	end
	return items
end

local function closeCoveInventory()
	local inv = coveInv
	if inv then
		inv.close()
	end
end

local function openCoveInventory(track: CoveTrack)
	local shown = track.Levels[coveShownIndex(track)]
	local handle = Inventory.open(CovePanel.panel, {
		Title = string.format(CU_UI.InvTitle, track.Name),
		EmptyText = CU_UI.InvEmpty,
		SelectedId = if shown then shown.Id else COVE_DEFAULT_ID,
	})
	coveInv = handle
	coveInvTrack = track
	handle.Frame.Destroying:Once(function()
		if coveInv == handle then
			coveInv = nil
			coveInvTrack = nil
		end
	end)
	handle.setItems(coveItems(track))
end

local function refreshCove()
	local have = pearls()
	local pressed = os.clock() <= coveConfirmUntil
	local confirm = false
	for _, row in coveRows do
		local track = row.track
		local owned = coveOwned(track)
		local shown = coveShownIndex(track)
		local spec = coveSpec(track, shown)
		if row.iconKey ~= spec.Key then
			row.iconKey = spec.Key
			ItemIcon.clear(row.icon)
			ItemIcon.glyph(row.icon, spec)
		end
		local nextLevel = track.Levels[owned + 1]
		local text = string.format(CU_UI.ShowingText, coveLevelName(track, shown))
		if nextLevel then
			text ..= string.format(CU_UI.NextText, nextLevel.Name)
			setBuyLook(row.buy, Format.number(nextLevel.Pearls), true, have >= nextLevel.Pearls)
		else
			text ..= CU_UI.AllOwnedText
			setBuyLook(row.buy, CU_UI.MaxText, false, false)
		end
		row.line.Text = text
		-- Our own Buy / Show landed (state changed within ConfirmWindow of the press): pop on a buy, confirm sound.
		local last, lastShown = row.lastOwned, row.lastShown
		if pressed and last ~= nil and (owned ~= last or shown ~= lastShown) then
			confirm = true
			if owned > last then
				Ui.pop(row.frame)
			end
		end
		row.lastOwned = owned
		row.lastShown = shown
	end
	if confirm then
		coveConfirmUntil = 0
		Sound.play("ui_confirm")
	end
	local inv, track = coveInv, coveInvTrack
	if inv and track then
		inv.setItems(coveItems(track))
	end
end

-- Several state keys often change in one patch: coalesce them into one refresh.
local function queueCoveRefresh()
	if coveQueued then
		return
	end
	coveQueued = true
	task.defer(function()
		coveQueued = false
		refreshCove()
	end)
end

local function buildCoveRow(list: ScrollingFrame, index: number, track: CoveTrack): CoveRow
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = track.Id
	frame.LayoutOrder = index

	-- Fixed-width columns from the right edge: [inset][Buy][inset][Look][inset]; the info column fills the rest.
	local buyWidth = math.max(P.BuyButtonWidth, P.ButtonMin.X)
	local lookWidth = math.max(CU_UI.LookButtonWidth, P.ButtonMin.X)
	local buttonHeight = height - P.RowInset * 2
	local rightArea = P.RowInset + buyWidth + P.RowInset + lookWidth + P.RowInset

	local iconSide = math.max(0, buttonHeight)
	local icon = Instance.new("Frame")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Position = UDim2.fromOffset(P.RowInset, P.RowInset)
	icon.Size = UDim2.fromOffset(iconSide, iconSide)
	icon.Parent = frame
	local infoLeft = P.RowInset + iconSide + P.RowTextPad

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(infoLeft, 0)
	info.Size = UDim2.new(1, -(infoLeft + rightArea), 1, 0)
	info.ClipsDescendants = true
	info.Parent = frame

	Ui.label({
		Name = "Name",
		Text = track.Name,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.UpgradeNameFrac),
		Parent = info,
	})
	local line = Ui.label({
		Name = "Line",
		Text = "",
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, P.UpgradeNameFrac),
		Size = UDim2.fromScale(1, 1 - P.UpgradeNameFrac),
		Parent = info,
	})

	local look = Panel.button(frame, CU_UI.LookText, Vector2.new(lookWidth, buttonHeight))
	look.Name = "Look"
	look.AnchorPoint = Vector2.new(1, 0.5)
	look.Position = UDim2.new(1, -(buyWidth + P.RowInset * 2), 0.5, 0)
	look.Activated:Connect(function()
		openCoveInventory(track)
	end)

	local buy = Panel.button(frame, "", Vector2.new(buyWidth, buttonHeight))
	buy.Name = "Buy"
	buy.AnchorPoint = Vector2.new(1, 0.5)
	buy.Position = UDim2.new(1, -P.RowInset, 0.5, 0)
	buy.Activated:Connect(function()
		buyCove(track)
	end)

	return {
		track = track,
		frame = frame,
		icon = icon,
		iconKey = nil,
		line = line,
		buy = buy,
		lastOwned = nil,
		lastShown = nil,
	}
end

local function buildCoveTab(body: Frame)
	local hint = Ui.label({
		Name = "Hint",
		Text = CU_UI.HintText,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, CU_UI.HintHeight),
		Parent = body,
	})
	Ui.hintText(hint)

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(0, CU_UI.HintHeight + P.Pad)
	content.Size = UDim2.new(1, 0, 1, -(CU_UI.HintHeight + P.Pad))
	content.Parent = body
	local list = Panel.list(content)
	for i, track in Config.CoveUpgradeTracks do
		table.insert(coveRows, buildCoveRow(list, i, track))
	end
end

-- Tide Market tab (T121) ------------------------------------------------------------------------
-- A hint over one scrolling list: "Today: <day>", one card per item of today ([icon][name / kind | days | owned]
-- [Buy]), then "Weekly schedule" with one row per weekday (day name over its item names, today stroked). The server
-- checks the weekday, price and ownership; the client only mirrors state. The list is rebuilt when the UTC weekday
-- changes (polled every Ui.DayPoll seconds, nothing about it is shown); cards update in place otherwise.

local MK_UI = MARKET.Ui
local MARKET_TAB = MK_UI.TabName

type MarketRef = { Kind: string, Id: string }
type MarketCard = {
	ref: MarketRef,
	row: { [string]: any },
	frame: Frame,
	line: TextLabel,
	buy: TextButton,
	lastOwned: number?,
}

local cosmeticById: { [string]: { [string]: any } } = {}
for _, row in Config.Cosmetics do
	cosmeticById[row.Id :: string] = row
end

local marketList: ScrollingFrame? = nil
local marketCards: { MarketCard } = {}
local marketDay = 0
local marketQueued = false
local marketConfirmUntil = 0

local function marketToday(): number
	return WorldClock.weekday() + 1
end

local function marketRowOf(ref: MarketRef): { [string]: any }?
	if ref.Kind == MARKET.DecorKind then
		return decorById[ref.Id]
	elseif ref.Kind == MARKET.CosmeticKind then
		return cosmeticById[ref.Id]
	end
	return nil
end

-- Owned count of a market item: cosmetics 0/1, decor pieces.
local function marketOwned(ref: MarketRef): number
	if ref.Kind == MARKET.DecorKind then
		local owned = decorState()
		return piecesOf(owned, ref.Id)
	end
	local owned = stateTable("cosmetics").Owned
	return if type(owned) == "table" and owned[ref.Id] == true then 1 else 0
end

-- Button state of a card: (text, enabled, price or nil).
local function marketButton(ref: MarketRef, row: { [string]: any }): (string, boolean, number?)
	local owned = marketOwned(ref)
	if ref.Kind == MARKET.DecorKind then
		local maxPieces = DecorPrice.maxPiecesOf(row)
		if owned >= maxPieces then
			return string.format(MK_UI.MaxText, maxPieces), false, nil
		end
		local needLevel = DecorPrice.levelOf(row)
		if playerLevel() < needLevel then
			return string.format(MK_UI.LevelText, needLevel), false, nil
		end
		local price = DecorPrice.nextPrice(row, owned)
		if price == nil then
			return EMPTY, false, nil
		end
		return Format.number(price), true, price
	end
	if owned >= 1 then
		return MK_UI.OwnedText, false, nil
	end
	local price = row.Pearls
	if type(price) ~= "number" then
		return EMPTY, false, nil
	end
	return Format.number(price), true, price
end

-- Kind | the item's other weekdays (or "Every <today>") | owned pieces for decor.
local function marketLine(ref: MarketRef, row: { [string]: any }, day: number): string
	local kindKey = if ref.Kind == MARKET.DecorKind then MARKET.DecorKind else tostring(row.Slot)
	local parts: { string } = { MK_UI.KindText[kindKey] or kindKey }
	local byId = MARKET.Lookup[ref.Kind]
	local days: { number } = if byId and byId[ref.Id] then byId[ref.Id] else {}
	local others: { string } = {}
	for _, index in days do
		if index ~= day then
			table.insert(others, MARKET.DayNames[index])
		end
	end
	if #others > 0 then
		table.insert(parts, string.format(MK_UI.AlsoOnText, table.concat(others, MK_UI.DaySeparator)))
	else
		table.insert(parts, string.format(MK_UI.EveryText, MARKET.DayNames[day]))
	end
	if ref.Kind == MARKET.DecorKind then
		table.insert(parts, string.format(MK_UI.DecorOwnedText, marketOwned(ref), DecorPrice.maxPiecesOf(row)))
	end
	return table.concat(parts, MK_UI.LineSeparator)
end

local function buyMarket(card: MarketCard)
	local _, enabled, price = marketButton(card.ref, card.row)
	if not enabled or price == nil or pearls() < price then
		Sound.play("ui_error")
		return
	end
	marketConfirmUntil = os.clock() + MK_UI.ConfirmWindow
	Remotes.event("BuyMarket"):FireServer(card.ref.Kind, card.ref.Id)
end

local function refreshMarket()
	local have = pearls()
	local pressed = os.clock() <= marketConfirmUntil
	local confirm = false
	for _, card in marketCards do
		local text, enabled, price = marketButton(card.ref, card.row)
		setBuyLook(card.buy, text, enabled, price ~= nil and have >= price)
		card.line.Text = marketLine(card.ref, card.row, marketDay)
		local owned = marketOwned(card.ref)
		local last = card.lastOwned
		if pressed and last ~= nil and owned > last then
			confirm = true
			Ui.pop(card.frame)
		end
		card.lastOwned = owned
	end
	if confirm then
		marketConfirmUntil = 0
		Sound.play("ui_confirm")
	end
end

local function queueMarketRefresh()
	if marketQueued then
		return
	end
	marketQueued = true
	task.defer(function()
		marketQueued = false
		refreshMarket()
	end)
end

local function marketHeader(list: ScrollingFrame, order: number, text: string)
	Ui.label({
		Name = `Header{order}`,
		Text = text,
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, MK_UI.HeaderHeight),
		LayoutOrder = order,
		Parent = list,
	})
end

local function buildMarketCard(list: ScrollingFrame, order: number, ref: MarketRef, row: { [string]: any }): MarketCard
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = ref.Id
	frame.LayoutOrder = order

	local buyWidth = math.max(P.BuyButtonWidth, P.ButtonMin.X)
	local buttonHeight = height - P.RowInset * 2
	local rightArea = P.RowInset + buyWidth + P.RowInset

	local iconSide = math.max(0, buttonHeight)
	local icon = Instance.new("Frame")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Position = UDim2.fromOffset(P.RowInset, P.RowInset)
	icon.Size = UDim2.fromOffset(iconSide, iconSide)
	icon.Parent = frame
	if ref.Kind == MARKET.DecorKind then
		drawDecor(row)(icon)
	else
		ItemIcon.swatch(icon, row.Color, row.Color2, row.Slot)
	end
	local infoLeft = P.RowInset + iconSide + P.RowTextPad

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(infoLeft, 0)
	info.Size = UDim2.new(1, -(infoLeft + rightArea), 1, 0)
	info.ClipsDescendants = true
	info.Parent = frame

	Ui.label({
		Name = "Name",
		Text = row.Name,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.UpgradeNameFrac),
		Parent = info,
	})
	local line = Ui.label({
		Name = "Line",
		Text = "",
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, P.UpgradeNameFrac),
		Size = UDim2.fromScale(1, 1 - P.UpgradeNameFrac),
		Parent = info,
	})

	local buy = Panel.button(frame, "", Vector2.new(buyWidth, buttonHeight))
	buy.Name = "Buy"
	buy.AnchorPoint = Vector2.new(1, 0.5)
	buy.Position = UDim2.new(1, -P.RowInset, 0.5, 0)

	local card: MarketCard = { ref = ref, row = row, frame = frame, line = line, buy = buy, lastOwned = nil }
	buy.Activated:Connect(function()
		buyMarket(card)
	end)
	return card
end

local function buildMarketDay(list: ScrollingFrame, order: number, day: number, today: boolean)
	local frame = Panel.row(list, Panel.rowHeight())
	frame.Name = `Day{day}`
	frame.LayoutOrder = order
	if today then
		Ui.stroke(frame, Ui.colors.Accent)
	end
	local names: { string } = {}
	for _, ref in MARKET.Days[day] do
		local row = marketRowOf(ref)
		if row then
			table.insert(names, row.Name)
		end
	end
	Ui.label({
		Name = "Day",
		Text = MARKET.DayNames[day],
		TextColor3 = if today then Ui.colors.Accent else Ui.colors.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(P.RowTextPad, 0),
		Size = UDim2.new(1, -P.RowTextPad * 2, P.UpgradeNameFrac, 0),
		Parent = frame,
	})
	Ui.label({
		Name = "Items",
		Text = table.concat(names, MK_UI.ItemSeparator),
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.new(0, P.RowTextPad, P.UpgradeNameFrac, 0),
		Size = UDim2.new(1, -P.RowTextPad * 2, 1 - P.UpgradeNameFrac, 0),
		Parent = frame,
	})
end

-- Rebuilds today's cards and the weekly schedule for the current UTC weekday.
local function rebuildMarket()
	local list = marketList
	if not list then
		return
	end
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	table.clear(marketCards)
	local day = marketToday()
	marketDay = day
	local order = 1
	marketHeader(list, order, string.format(MK_UI.TodayText, MARKET.DayNames[day]))
	for _, ref in MARKET.Days[day] or {} do
		local row = marketRowOf(ref)
		if row then
			order += 1
			table.insert(marketCards, buildMarketCard(list, order, ref, row))
		end
	end
	order += 1
	marketHeader(list, order, MK_UI.WeekText)
	for index = 1, #MARKET.Days do
		order += 1
		buildMarketDay(list, order, index, index == day)
	end
	refreshMarket()
end

local function buildMarketTab(body: Frame)
	local hint = Ui.label({
		Name = "Hint",
		Text = MK_UI.HintText,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, MK_UI.HintHeight),
		Parent = body,
	})
	Ui.hintText(hint)

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(0, MK_UI.HintHeight + P.Pad)
	content.Size = UDim2.new(1, 0, 1, -(MK_UI.HintHeight + P.Pad))
	content.Parent = body
	marketList = Panel.list(content)
	rebuildMarket()
end

function CovePanel.init()
	local panel = Panel.create({ Name = "Cove", Title = "Your Cove", Tabs = { UPGRADES_TAB } })
	CovePanel.panel = panel
	Panel.sideButton("Cove", "Cove", P.SideOrder.Cove, panel)

	local list = Panel.list(panel.Tabs[UPGRADES_TAB])
	for i, data in Config.Upgrades do
		table.insert(rows, buildRow(list, i, data :: any))
	end
	-- Tide Rank row (T115): last in the list. Max/Base/Growth are unused by refreshTide but keep the row shape.
	tideRow = buildRow(list, #Config.Upgrades + 1, {
		Id = TIDE.IconId,
		Name = string.format(TIDE.NameText, 0),
		Line = TIDE.LockedLine,
		Max = math.huge,
		Base = TIDE.Base,
		Growth = TIDE.Growth,
	}, onBuyTide)

	buildPoolTab(panel.addTab(POOL_TAB))
	buildDecorTab(panel.addTab(DECOR_TAB))
	buildCoveTab(panel.addTab(COVE_TAB))
	buildMarketTab(panel.addTab(MARKET_TAB))
	panel.setTab(POOL_TAB)
	-- Every open starts on the Pool tab's slot grid (and the Decor tab's slot grid); the inventories also close
	-- themselves on panel close / tab change.
	panel.onOpen(function()
		panel.setTab(POOL_TAB)
		closeInventory()
		closeDecorInventory()
		closeCoveInventory()
	end)
	updatePoolHeader()
	refreshPool()
	refreshDecor()
	refreshCove()
end

function CovePanel.start()
	if started then
		return
	end
	started = true
	State.onChanged("upgrades", function()
		refresh()
	end)
	State.onChanged("pearls", function()
		refresh()
	end)
	State.onChanged("tideRank", function()
		refreshTide()
		queueDecorRefresh() -- T118: rare dye colours unlock at Tide Ranks
	end)
	refresh()

	-- Registered once; refreshes only update cells in place, never these listeners.
	State.onChanged("residents", onResidentsChanged)
	State.onChanged("stats", queuePoolRefresh)
	State.onChanged("glims", queuePoolRefresh)
	State.onChanged("pool", updatePoolHeader)

	State.onChanged("decor", onDecorChanged)
	State.onChanged("stats", queueDecorRefresh)
	State.onChanged("pearls", queueDecorRefresh)
	State.onChanged("shells", queueDecorRefresh)
	State.onChanged("level", queueDecorRefresh)
	State.onChanged("glims", queueDecorRefresh) -- T116: newly caught keys can be commissioned as statues
	lastDecorSig = decorSignature()

	State.onChanged("cove", queueCoveRefresh) -- T120
	State.onChanged("pearls", queueCoveRefresh)

	-- T121: Tide Market cards; a new UTC weekday rebuilds the tab silently.
	State.onChanged("cosmetics", queueMarketRefresh)
	State.onChanged("decor", queueMarketRefresh)
	State.onChanged("pearls", queueMarketRefresh)
	State.onChanged("level", queueMarketRefresh)
	refreshMarket()
	task.spawn(function()
		while true do
			task.wait(MK_UI.DayPoll)
			if marketToday() ~= marketDay then
				rebuildMarket()
			end
		end
	end)
end

return CovePanel
