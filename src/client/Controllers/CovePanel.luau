--!strict
-- Cove panel (GDD 9): Pool tab (GDD 3.6) and Upgrades tab (GDD 4.5). Later tasks add the Decor tab via
-- CovePanel.panel. The client only displays state; purchases go through BuyUpgrade, resident changes
-- through SetResident (the server owns the residents list).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Format"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Sound = require(Lib:WaitForChild("Sound"))

local State = require(script.Parent:WaitForChild("State"))

local P = Config.Panel
local UPGRADES_TAB = "Upgrades"
local POOL_TAB = "Pool"
local EMPTY = ""
local POOL_STAT = "PoolSlots"

type UpgradeRow = {
	id: string,
	max: number,
	base: number,
	growth: number,
	frame: Frame,
	level: TextLabel,
	buy: TextButton,
	lastLevel: number?,
}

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

local function refresh()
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

local function buildRow(list: ScrollingFrame, index: number, data: { [string]: any }): UpgradeRow
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = data.Id
	frame.LayoutOrder = index

	-- Fixed-width columns from the right edge: [inset][Buy][inset][Level], the info column fills the rest,
	-- so the Buy button can never cover the level text on narrow panels.
	local buyWidth = math.max(P.BuyButtonWidth, P.ButtonMin.X)
	local buyArea = buyWidth + P.RowInset * 2
	local rightArea = buyArea + P.UpgradeLevelWidth

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(P.RowTextPad, 0)
	info.Size = UDim2.new(1, -(P.RowTextPad + rightArea), 1, 0)
	info.ClipsDescendants = true
	info.Parent = frame

	Ui.label({
		Name = "Name",
		Text = data.Name,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.UpgradeNameFrac),
		Parent = info,
	})
	Ui.label({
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
		level = level,
		buy = buy,
		lastLevel = nil,
	}
	buy.Activated:Connect(function()
		onBuy(row)
	end)
	return row
end

-- Pool tab (GDD 3.6) ----------------------------------------------------------------------------

type PendingPlace = { slot: number, key: string }

local poolContent: Frame? = nil
local poolRateLabel: TextLabel? = nil
local poolClamLabel: TextLabel? = nil
local pickerSlot: number? = nil
local pendingPlace: PendingPlace? = nil
local rebuildQueued = false
local lastView: string? = nil
local lastCanvas = Vector2.zero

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

local function rarityColor(key: string): Color3
	local speciesId = GlimInfo.split(key)
	local rarity = GlimInfo.rarityRow(speciesId)
	return if rarity then rarity.Color else Ui.colors.Text
end

local function traitLine(key: string): string
	local speciesId = GlimInfo.split(key)
	local trait = GlimInfo.trait(speciesId)
	return if trait then trait.Line else EMPTY
end

local function rateText(key: string, count: number): string
	return string.format(`%.{P.PoolRateDecimals}f/min`, GlimInfo.poolRate(key, count))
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

-- Right-aligned columns: [stats][inset][button][inset]; the name/trait column fills the rest.
local function rightArea(): number
	return P.PoolStatsWidth + P.RowInset * 2 + math.max(P.PoolButtonWidth, P.ButtonMin.X)
end

local function glimInfoColumn(frame: Frame, key: string)
	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(P.RowTextPad, 0)
	info.Size = UDim2.new(1, -(P.RowTextPad + rightArea()), 1, 0)
	info.ClipsDescendants = true
	info.Parent = frame

	Ui.label({
		Name = "Name",
		Text = GlimInfo.displayName(key),
		TextColor3 = rarityColor(key),
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.UpgradeNameFrac),
		Parent = info,
	})
	Ui.label({
		Name = "Trait",
		Text = traitLine(key),
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, P.UpgradeNameFrac),
		Size = UDim2.fromScale(1, 1 - P.UpgradeNameFrac),
		Parent = info,
	})
end

-- Stats column left of the button. One line fills the height, two lines split it.
local function statsColumn(frame: Frame, lines: { string })
	local buttonArea = math.max(P.PoolButtonWidth, P.ButtonMin.X) + P.RowInset * 2
	local column = Instance.new("Frame")
	column.Name = "Stats"
	column.BackgroundTransparency = 1
	column.BorderSizePixel = 0
	column.AnchorPoint = Vector2.new(1, 0)
	column.Position = UDim2.new(1, -buttonArea, 0, 0)
	column.Size = UDim2.new(0, P.PoolStatsWidth, 1, 0)
	column.Parent = frame
	local share = 1 / math.max(#lines, 1)
	for i, text in lines do
		Ui.label({
			Name = `Line{i}`,
			Text = text,
			TextXAlignment = Enum.TextXAlignment.Right,
			Position = UDim2.fromScale(0, share * (i - 1)),
			Size = UDim2.fromScale(1, share),
			Parent = column,
		})
	end
end

local function rowButton(frame: Frame, text: string, height: number): TextButton
	local button = Panel.button(frame, text, Vector2.new(P.PoolButtonWidth, height - P.RowInset * 2))
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -P.RowInset, 0.5, 0)
	return button
end

local rebuildPool: () -> ()

local function openPicker(slot: number)
	pickerSlot = slot
	rebuildPool()
end

local function closePicker()
	pickerSlot = nil
	rebuildPool()
end

local function placeResident(slot: number, key: string)
	if residentAt(stateTable("residents"), slot) ~= key then
		pendingPlace = { slot = slot, key = key }
		Remotes.event("SetResident"):FireServer(slot, key)
	end
	closePicker()
end

local function buildSlotList(content: Frame, slots: number): ScrollingFrame
	local list = Panel.list(content)
	local residents = stateTable("residents")
	local glims = stateTable("glims")
	local height = Panel.rowHeight()
	for slot = 1, slots do
		local frame = Panel.row(list, height)
		frame.Name = `Slot{slot}`
		frame.LayoutOrder = slot
		local key = residentAt(residents, slot)
		local button: TextButton
		if key ~= EMPTY then
			local count = countOf(glims, key)
			glimInfoColumn(frame, key)
			statsColumn(frame, {
				rateText(key, count),
				`Bond {GlimInfo.stars(count)}/{#Config.Glims.Bond.Thresholds}`,
			})
			button = rowButton(frame, "Change", height)
		else
			Ui.label({
				Name = "Empty",
				Text = "Empty slot",
				TextColor3 = P.SubText,
				TextXAlignment = Enum.TextXAlignment.Left,
				Position = UDim2.fromOffset(P.RowTextPad, 0),
				Size = UDim2.new(1, -(P.RowTextPad + rightArea()), 1, 0),
				Parent = frame,
			})
			button = rowButton(frame, "Choose", height)
		end
		button.Name = "Pick"
		button.Activated:Connect(function()
			openPicker(slot)
		end)
	end
	if slots < MAX_POOL_SLOTS then
		local more = Ui.label({
			Name = "MoreSlots",
			Text = `More slots: {poolUpgradeName} upgrade`,
			TextColor3 = P.Disabled,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.new(1, 0, 0, height),
			LayoutOrder = slots + 1,
			Parent = list,
		})
		Ui.hintText(more)
	end
	return list
end

local function buildPicker(content: Frame, slot: number, slots: number): ScrollingFrame
	local bar = Instance.new("Frame")
	bar.Name = "PickerBar"
	bar.BackgroundTransparency = 1
	bar.BorderSizePixel = 0
	bar.Size = UDim2.new(1, 0, 0, P.PoolPickerBarHeight)
	bar.Parent = content

	local back = Panel.button(bar, "Back", Vector2.new(P.PoolBackWidth, P.PoolPickerBarHeight))
	back.Name = "Back"
	back.Activated:Connect(closePicker)
	local backWidth = math.max(P.PoolBackWidth, P.ButtonMin.X)
	Ui.label({
		Name = "Title",
		Text = `Slot {slot}: choose a resident`,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(backWidth + P.RowTextPad, 0),
		Size = UDim2.new(1, -(backWidth + P.RowTextPad), 1, 0),
		Parent = bar,
	})

	local barHeight = math.max(P.PoolPickerBarHeight, P.ButtonMin.Y)
	local holder = Instance.new("Frame")
	holder.Name = "PickerList"
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Position = UDim2.fromOffset(0, barHeight + P.ListPadding)
	holder.Size = UDim2.new(1, 0, 1, -(barHeight + P.ListPadding))
	holder.Parent = content
	local list = Panel.list(holder)

	local height = Panel.rowHeight()
	local clear = Panel.button(list, "Leave empty", Vector2.new(P.ButtonMin.X, height))
	clear.Name = "LeaveEmpty"
	clear.Size = UDim2.new(1, 0, 0, height)
	clear.BackgroundColor3 = P.Disabled
	clear.LayoutOrder = 0
	clear.Activated:Connect(function()
		placeResident(slot, EMPTY)
	end)

	-- Owned keys that sit in no slot, best production first.
	local residents = stateTable("residents")
	local glims = stateTable("glims")
	local placed: { [string]: boolean } = {}
	for s = 1, slots do
		placed[residentAt(residents, s)] = true
	end
	type Candidate = { key: string, count: number, rate: number }
	local candidates: { Candidate } = {}
	for key, raw in glims do
		if type(key) == "string" and key ~= EMPTY and not placed[key] then
			local count = num(raw)
			if count >= 1 and GlimInfo.valid(key) then
				table.insert(candidates, { key = key, count = count, rate = GlimInfo.poolRate(key, count) })
			end
		end
	end
	table.sort(candidates, function(a: Candidate, b: Candidate): boolean
		if a.rate ~= b.rate then
			return a.rate > b.rate
		end
		return a.key < b.key
	end)

	for i, c in candidates do
		local frame = Panel.row(list, height)
		frame.Name = c.key
		frame.LayoutOrder = i
		glimInfoColumn(frame, c.key)
		statsColumn(frame, { rateText(c.key, c.count) })
		local place = rowButton(frame, "Place", height)
		place.Name = "Place"
		place.BackgroundColor3 = Ui.colors.Good
		place.TextColor3 = P.DarkText
		place.Activated:Connect(function()
			placeResident(slot, c.key)
		end)
	end
	if #candidates == 0 then
		local none = Ui.label({
			Name = "None",
			Text = "No other Glims to place yet",
			TextColor3 = P.Disabled,
			Size = UDim2.new(1, 0, 0, height),
			LayoutOrder = 1,
			Parent = list,
		})
		Ui.hintText(none)
	end
	return list
end

-- Rebuilds the slot list or picker; old rows (and their button connections) are destroyed with them.
rebuildPool = function()
	local content = poolContent
	if content == nil then
		return
	end
	local slots = poolSlotCount()
	local current = pickerSlot
	if current ~= nil and current > slots then
		pickerSlot = nil
		current = nil
	end
	local view = if current then `picker{current}` else "slots"
	local old = content:FindFirstChild("List", true)
	if old and old:IsA("ScrollingFrame") and view == lastView then
		lastCanvas = old.CanvasPosition
	else
		lastCanvas = Vector2.zero
	end
	content:ClearAllChildren()
	local list = if current then buildPicker(content, current, slots) else buildSlotList(content, slots)
	list.CanvasPosition = lastCanvas
	lastView = view
end

-- Several state keys often change in one patch: coalesce them into one rebuild.
local function queuePoolRebuild()
	if rebuildQueued then
		return
	end
	rebuildQueued = true
	task.defer(function()
		rebuildQueued = false
		rebuildPool()
	end)
end

local function onResidentsChanged(residents: any)
	local pending = pendingPlace
	if pending and type(residents) == "table" and residentAt(residents, pending.slot) == pending.key then
		pendingPlace = nil
		Sound.play("ui_confirm")
	end
	queuePoolRebuild()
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
	poolContent = content
end

function CovePanel.init()
	local panel = Panel.create({ Name = "Cove", Title = "Your Cove", Tabs = { UPGRADES_TAB } })
	CovePanel.panel = panel
	Panel.sideButton("Cove", "Cove", P.SideOrder.Cove, panel)

	local list = Panel.list(panel.Tabs[UPGRADES_TAB])
	for i, data in Config.Upgrades do
		table.insert(rows, buildRow(list, i, data :: any))
	end

	buildPoolTab(panel.addTab(POOL_TAB))
	panel.setTab(POOL_TAB)
	-- Every open starts on the Pool tab's slot list.
	panel.onOpen(function()
		panel.setTab(POOL_TAB)
		if pickerSlot ~= nil then
			closePicker()
		end
	end)
	updatePoolHeader()
	rebuildPool()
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
	refresh()

	-- Registered once; rebuilds only replace rows, never these listeners.
	State.onChanged("residents", onResidentsChanged)
	State.onChanged("stats", queuePoolRebuild)
	State.onChanged("glims", queuePoolRebuild)
	State.onChanged("pool", updatePoolHeader)
end

return CovePanel
