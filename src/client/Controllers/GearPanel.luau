--!strict
-- Gear panel (GDD 5.2, 5.3, 5.8, 9): Tools tab (family slots + tool Inventory, T109), Charms tab (charm slots + charm Inventory, T110),
-- Presets tab and Style tab (GDD 5.6: titles, trails, bubbles). Display only: the server owns ownership, equips
-- and presets; buttons fire BuyGear, EquipGear, SavePreset, ApplyPreset, BuyCosmetic and EquipCosmetic.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Format"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Sound = require(Lib:WaitForChild("Sound"))
local ItemIcon = require(Lib:WaitForChild("ItemIcon"))
local SlotGrid = require(Lib:WaitForChild("SlotGrid"))
local Inventory = require(Lib:WaitForChild("Inventory"))

local State = require(script.Parent:WaitForChild("State"))

type ToolRow = { Id: string, Family: string, Name: string, Level: number, Price: number, Line: string }
type CharmRow = { Id: string, Name: string, Level: number, Price: number, Line: string }
type CosmeticRow = { Id: string, Slot: string, Name: string, Color: Color3, Color2: Color3?, Price: number?, Source: string }

local P = Config.Panel
local TOOLS_TAB = "Tools"
local CHARMS_TAB = "Charms"
local PRESETS_TAB = "Presets"
local STYLE_TAB = "Style"
local STYLE_SLOTS: { string } = Config.CosmeticRules.Slots
local NONE_TEXT = "None"
local KIND_TOOL = "Tool"
local KIND_CHARM = "Charm"
local KIND_GOOD = "good" -- Inventory action kinds
local KIND_BAD = "bad"
local KIND_DISABLED = "disabled"
local EMPTY_TEXT = "Empty"
local CHARM_NOTE = "Every charm has a plus and a minus. Pick what fits your trip."
local STATE_KEYS: { string } = { "tools", "charms", "presets", "stats", "level", "pearls", "cosmetics", "shells" }

local TOOLS = (Config.Tools :: any) :: { ToolRow }
local CHARMS = (Config.Charms :: any) :: { CharmRow }
local COSMETICS = (Config.Cosmetics :: any) :: { CosmeticRow }
local FAMILIES = Config.Loadout.Families
local ABILITIES = Config.Abilities :: any

local toolById: { [string]: ToolRow } = {}
for _, row in TOOLS do
	toolById[row.Id] = row
end
local charmById: { [string]: CharmRow } = {}
for _, row in CHARMS do
	charmById[row.Id] = row
end

-- Charm slot n unlocks at Config.Unlocks[key] where Config.CharmSlots[key] == n (GDD 5.3).
local MAX_CHARM_SLOTS = 0
local charmSlotUnlock: { [number]: number } = {}
for key, count in Config.CharmSlots :: { [string]: number } do
	MAX_CHARM_SLOTS = math.max(MAX_CHARM_SLOTS, count)
	local unlock = (Config.Unlocks :: any)[key]
	if type(unlock) == "number" then
		local current = charmSlotUnlock[count]
		charmSlotUnlock[count] = if current then math.min(current, unlock) else unlock
	end
end

local GearPanel = {}

GearPanel.panel = (nil :: any) :: Panel.PanelObj

local contents: { [string]: Frame } = {}
local rebuildQueued = false
local started = false
local lastSignature: string? = nil
local confirmUntil = 0

-- Safe readers --------------------------------------------------------------------------------------

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

local function tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

local function str(v: any): string
	return if type(v) == "string" then v else ""
end

local function level(): number
	return num(State.get("level"))
end

local function pearls(): number
	return num(State.get("pearls"))
end

local function stats(): { [any]: any }
	return tbl(State.get("stats"))
end

local function charmSlots(): number
	return math.clamp(math.floor(num(stats().CharmSlots)), 0, MAX_CHARM_SLOTS)
end

local function presetSlots(): number
	return math.max(0, math.floor(num(stats().PresetSlots)))
end

local function toolsState(): ({ [any]: any }, { [any]: any })
	local t = tbl(State.get("tools"))
	return tbl(t.Owned), tbl(t.Equipped)
end

local function charmsState(): ({ [any]: any }, { [any]: any })
	local c = tbl(State.get("charms"))
	return tbl(c.Owned), tbl(c.Equipped)
end

local function cosmeticsState(): ({ [any]: any }, { [any]: any })
	local c = tbl(State.get("cosmetics"))
	return tbl(c.Owned), tbl(c.Equipped)
end

local function shells(): number
	return num(State.get("shells"))
end

-- Confirm sound -------------------------------------------------------------------------------------

-- Equipped tools, equipped charm slots and owned ids in a fixed order; a change after a press = confirm.
local function signature(): string
	local parts: { string } = {}
	local toolOwned, toolEquipped = toolsState()
	for _, family in FAMILIES do
		table.insert(parts, str(toolEquipped[family]))
	end
	for _, row in TOOLS do
		table.insert(parts, if toolOwned[row.Id] == true then row.Id else "")
	end
	local charmOwned, charmEquipped = charmsState()
	for slot = 1, MAX_CHARM_SLOTS do
		table.insert(parts, str(charmEquipped[slot]))
	end
	for _, row in CHARMS do
		table.insert(parts, if charmOwned[row.Id] == true then row.Id else "")
	end
	local styleOwned, styleEquipped = cosmeticsState()
	for _, slot in STYLE_SLOTS do
		table.insert(parts, str(styleEquipped[slot]))
	end
	for _, row in COSMETICS do
		table.insert(parts, if styleOwned[row.Id] == true then row.Id else "")
	end
	return table.concat(parts, "|")
end

local function checkConfirm()
	local sig = signature()
	if lastSignature ~= nil and sig ~= lastSignature and os.clock() <= confirmUntil then
		confirmUntil = 0
		Sound.play("ui_confirm")
	end
	lastSignature = sig
end

local function fire(remote: string, ...: any)
	confirmUntil = os.clock() + P.GearConfirmWindow
	Remotes.event(remote):FireServer(...)
end

-- Building blocks -----------------------------------------------------------------------------------

local function makeContent(body: Frame, name: string): Frame
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Size = UDim2.fromScale(1, 1)
	content.Parent = body
	contents[name] = content
	return content
end

-- Clears a tab and returns a fresh list scrolled to where the old one was.
local function freshList(name: string): ScrollingFrame?
	local content = contents[name]
	if content == nil then
		return nil
	end
	local old = content:FindFirstChild("List")
	local canvas = if old and old:IsA("ScrollingFrame") then old.CanvasPosition else Vector2.zero
	content:ClearAllChildren()
	local list = Panel.list(content)
	task.defer(function()
		if list.Parent ~= nil then
			list.CanvasPosition = canvas
		end
	end)
	return list
end

local function textLine(list: ScrollingFrame, order: number, text: string, height: number, color: Color3?): TextLabel
	local label = Ui.label({
		Name = "Line",
		Text = text,
		TextColor3 = color or Ui.colors.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, height),
		LayoutOrder = order,
		Parent = list,
	})
	return label
end

local function singleWidth(): number
	return math.max(P.GearButtonWidth, P.ButtonMin.X)
end

local function smallWidth(): number
	return math.max(P.GearSmallButtonWidth, P.ButtonMin.X)
end

-- Width reserved on the right of a row for `count` buttons of `width` with RowInset between and around.
local function rightArea(width: number, count: number): number
	return width * count + P.RowInset * (count + 1)
end

-- Name over line on the left; `reserved` UI units are kept free on the right for buttons.
local function infoColumn(frame: Frame, name: string, line: string, reserved: number, wrapLine: boolean?)
	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(P.RowTextPad, 0)
	info.Size = UDim2.new(1, -(P.RowTextPad + reserved), 1, 0)
	info.ClipsDescendants = true
	info.Parent = frame

	Ui.label({
		Name = "Name",
		Text = name,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.UpgradeNameFrac),
		Parent = info,
	})
	local lineLabel = Ui.label({
		Name = "Line",
		Text = line,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, P.UpgradeNameFrac),
		Size = UDim2.fromScale(1, 1 - P.UpgradeNameFrac),
		Parent = info,
	})
	if wrapLine then
		Ui.hintText(lineLabel)
	end
end

-- Button `index` counted from the right edge (1 = rightmost).
local function rightButton(frame: Frame, text: string, width: number, height: number, index: number): TextButton
	local button = Panel.button(frame, text, Vector2.new(width, height - P.RowInset * 2))
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -(P.RowInset + (index - 1) * (width + P.RowInset)), 0.5, 0)
	return button
end

local function styleDisabled(button: TextButton)
	button.Active = false
	button.AutoButtonColor = false
	button.BackgroundColor3 = P.Disabled
	button.TextColor3 = Ui.colors.Text
end

local function styleGood(button: TextButton)
	button.BackgroundColor3 = Ui.colors.Good
	button.TextColor3 = P.DarkText
end

-- Tools tab (GDD 5.2, T109) -------------------------------------------------------------------------
-- A SlotGrid with one cell per family (built once in init, updated in place). Pressing an unlocked family opens
-- the tool Inventory of that family: Equip fires EquipGear and closes, Buy fires BuyGear and stays open.

local GHOST_PREFIX = "ghost:" -- IconKey of a family's ghost glyph (locked / empty slot)

local toolGrid: SlotGrid.Grid? = nil
local toolInv: Inventory.Handle? = nil
local invFamily: string? = nil

local function familyCaption(family: string): string
	local ability = ABILITIES[family]
	local abilityName = if type(ability) == "table" then str(ability.Name) else ""
	return string.format(P.GearToolCaption, family, abilityName)
end

local function drawGhostFamily(family: string): (holder: Frame) -> ()
	return function(holder: Frame)
		ItemIcon.glyph(holder, ItemIcon.familySpec(family), { Ghost = true })
	end
end

local function drawTool(id: string, family: string): (holder: Frame) -> ()
	return function(holder: Frame)
		ItemIcon.glyph(holder, ItemIcon.toolSpec(id, family))
	end
end

local function toolItems(family: string): { Inventory.Item }
	local lvl = level()
	local balance = pearls()
	local owned, equipped = toolsState()
	local items: { Inventory.Item } = {}
	for _, row in TOOLS do
		if row.Family ~= family then
			continue
		end
		local id = row.Id
		local priceText = Format.number(row.Price)
		local lines: { Inventory.Line } = { { Text = row.Line } }
		local badge: string
		local badgeColor: Color3? = nil
		local dim = false
		local action: Inventory.Action
		if equipped[family] == id then
			badge = P.GearEquippedText
			badgeColor = Ui.colors.Good
			action = { Text = P.GearEquippedText, Kind = KIND_DISABLED }
		elseif owned[id] == true then
			badge = ""
			action = {
				Text = P.GearEquipText,
				Kind = KIND_GOOD,
				OnPress = function()
					fire("EquipGear", KIND_TOOL, id, 0)
					local inv = toolInv
					if inv then
						inv.close()
					end
				end,
			}
		elseif lvl < row.Level then
			dim = true
			badge = string.format(P.GearToolLockText, row.Level)
			table.insert(lines, { Text = string.format(P.GearNeedsLevelText, row.Level), Color = Ui.colors.Bad })
			table.insert(lines, { Text = string.format(P.GearPriceText, priceText) })
			action = { Text = string.format(P.GearLevelText, row.Level), Kind = KIND_DISABLED }
		else
			badge = string.format(P.GearPriceBadge, priceText)
			table.insert(lines, { Text = string.format(P.GearPriceText, priceText) })
			action = {
				Text = string.format(P.GearBuyText, priceText),
				Kind = if balance >= row.Price then KIND_GOOD else KIND_DISABLED,
				OnPress = function()
					if pearls() >= row.Price then
						fire("BuyGear", KIND_TOOL, id)
					else
						Sound.play("ui_error")
					end
				end,
			}
		end
		table.insert(items, {
			Id = id,
			Name = row.Name,
			IconKey = id,
			DrawIcon = drawTool(id, family),
			Badge = badge,
			BadgeColor = badgeColor,
			Dim = dim,
			Lines = lines,
			Actions = { action },
		})
	end
	return items
end

local refreshTools: () -> ()

local function openToolInventory(family: string)
	local _, equipped = toolsState()
	local current = str(equipped[family])
	local handle = Inventory.open(GearPanel.panel, {
		Title = string.format(P.GearToolInvTitle, family),
		EmptyText = P.GearToolInvEmpty,
		SelectedId = if current ~= "" then current else nil,
	})
	toolInv = handle
	invFamily = family
	-- Back, panel close, tab change or our own close: forget the handle and drop the slot highlight.
	handle.Frame.Destroying:Once(function()
		if toolInv == handle then
			toolInv = nil
			invFamily = nil
			refreshTools()
		end
	end)
	handle.setItems(toolItems(family))
	refreshTools()
end

-- Updates every family cell in place, then the open inventory (or closes it when its family became locked).
refreshTools = function()
	local grid = toolGrid
	if grid == nil then
		return
	end
	local lvl = level()
	local _, equipped = toolsState()
	for n, family in FAMILIES do
		local caption = familyCaption(family)
		local unlock = ZoneUtil.unlockLevelOfFamily(family)
		if lvl < unlock then
			grid.set(n, {
				Caption = caption,
				IconKey = GHOST_PREFIX .. family,
				DrawIcon = drawGhostFamily(family),
				Locked = if unlock == math.huge then P.GearToolLockedText else string.format(P.GearToolLockText, unlock),
			})
			continue
		end
		local open = function()
			openToolInventory(family)
		end
		local id = str(equipped[family])
		local row = toolById[id]
		if row ~= nil and row.Family == family then
			grid.set(n, {
				Caption = caption,
				Label = row.Name,
				IconKey = id,
				DrawIcon = drawTool(id, family),
				Action = P.GearToolChangeText,
				OnPress = open,
				Highlight = invFamily == family,
			})
		else
			grid.set(n, {
				Caption = caption,
				Label = P.GearToolEmptyLabel,
				LabelColor = P.SubText,
				IconKey = GHOST_PREFIX .. family,
				DrawIcon = drawGhostFamily(family),
				OnPress = open,
				Highlight = invFamily == family,
			})
		end
	end

	local inv = toolInv
	local current = invFamily
	if inv and current then
		if lvl < ZoneUtil.unlockLevelOfFamily(current) then
			inv.close()
		else
			inv.setItems(toolItems(current))
		end
	end
end

-- Charms tab (GDD 5.3) ------------------------------------------------------------------------------

local function charmName(id: any): string
	local row = if type(id) == "string" then charmById[id] else nil
	return if row then row.Name else EMPTY_TEXT
end

-- A SlotGrid of MAX_CHARM_SLOTS cells (built once in init, updated in place) over the CHARM_NOTE hint. Pressing an
-- unlocked slot opens the charm Inventory for that slot: Equip / Move / Remove fire EquipGear and close, Buy fires
-- BuyGear and stays open.

local CHARM_GHOST_KEY = Config.Icons.CharmGeneric.Key -- IconKey of the generic charm ghost glyph (empty / locked slot)

local charmGrid: SlotGrid.Grid? = nil
local charmInv: Inventory.Handle? = nil
local invSlot: number? = nil

local function drawGhostCharm(holder: Frame)
	ItemIcon.glyph(holder, Config.Icons.CharmGeneric, { Ghost = true })
end

local function drawCharm(id: string): (holder: Frame) -> ()
	return function(holder: Frame)
		ItemIcon.glyph(holder, ItemIcon.charmSpec(id))
	end
end

-- Slot index holding `id` among the unlocked slots, or nil.
local function slotOfCharm(equipped: { [any]: any }, id: string, slots: number): number?
	for i = 1, slots do
		if equipped[i] == id then
			return i
		end
	end
	return nil
end

local function closeCharmInv()
	local inv = charmInv
	if inv then
		inv.close()
	end
end

local function charmItems(slot: number): { Inventory.Item }
	local lvl = level()
	local balance = pearls()
	local slots = charmSlots()
	local owned, equipped = charmsState()
	local items: { Inventory.Item } = {}
	for _, row in CHARMS do
		local id = row.Id
		local priceText = Format.number(row.Price)
		local lines: { Inventory.Line } = { { Text = row.Line } }
		local badge = ""
		local badgeColor: Color3? = nil
		local dim = false
		local action: Inventory.Action
		if owned[id] == true then
			local at = slotOfCharm(equipped, id, slots)
			if at == slot then
				badge = P.GearCharmHereText
				badgeColor = Ui.colors.Good
				action = {
					Text = P.GearCharmRemoveText,
					Kind = KIND_BAD,
					OnPress = function()
						fire("EquipGear", KIND_CHARM, "", slot)
						closeCharmInv()
					end,
				}
			else
				local actionText: string
				if at ~= nil then
					badge = string.format(P.GearCharmSlotBadge, at)
					badgeColor = Ui.colors.Accent
					actionText = string.format(P.GearCharmMoveText, slot)
				else
					actionText = string.format(P.GearCharmEquipText, slot)
				end
				action = {
					Text = actionText,
					Kind = KIND_GOOD,
					OnPress = function()
						fire("EquipGear", KIND_CHARM, id, slot)
						closeCharmInv()
					end,
				}
			end
		elseif lvl < row.Level then
			dim = true
			badge = string.format(P.GearToolLockText, row.Level)
			table.insert(lines, { Text = string.format(P.GearNeedsLevelText, row.Level), Color = Ui.colors.Bad })
			table.insert(lines, { Text = string.format(P.GearPriceText, priceText) })
			action = { Text = string.format(P.GearLevelText, row.Level), Kind = KIND_DISABLED }
		else
			badge = string.format(P.GearPriceBadge, priceText)
			table.insert(lines, { Text = string.format(P.GearPriceText, priceText) })
			action = {
				Text = string.format(P.GearBuyText, priceText),
				Kind = if balance >= row.Price then KIND_GOOD else KIND_DISABLED,
				OnPress = function()
					if pearls() >= row.Price then
						fire("BuyGear", KIND_CHARM, id)
					else
						Sound.play("ui_error")
					end
				end,
			}
		end
		table.insert(items, {
			Id = id,
			Name = row.Name,
			IconKey = id,
			DrawIcon = drawCharm(id),
			Badge = badge,
			BadgeColor = badgeColor,
			Dim = dim,
			Lines = lines,
			Actions = { action },
		})
	end
	return items
end

local refreshCharms: () -> ()

local function openCharmInventory(slot: number)
	local _, equipped = charmsState()
	local current = str(equipped[slot])
	local handle = Inventory.open(GearPanel.panel, {
		Title = string.format(P.GearCharmInvTitle, slot),
		EmptyText = P.GearCharmInvEmpty,
		SelectedId = if charmById[current] ~= nil then current else nil,
	})
	charmInv = handle
	invSlot = slot
	-- Back, panel close, tab change or our own close: forget the handle and drop the slot highlight.
	handle.Frame.Destroying:Once(function()
		if charmInv == handle then
			charmInv = nil
			invSlot = nil
			refreshCharms()
		end
	end)
	handle.setItems(charmItems(slot))
	refreshCharms()
end

-- Updates every charm slot cell in place, then the open inventory (or closes it when its slot became locked).
refreshCharms = function()
	local grid = charmGrid
	if grid == nil then
		return
	end
	local slots = charmSlots()
	local _, equipped = charmsState()
	for slot = 1, MAX_CHARM_SLOTS do
		local caption = string.format(P.GearCharmCaption, slot)
		if slot > slots then
			local unlock = charmSlotUnlock[slot]
			grid.set(slot, {
				Caption = caption,
				IconKey = CHARM_GHOST_KEY,
				DrawIcon = drawGhostCharm,
				Locked = if unlock then string.format(P.GearToolLockText, unlock) else P.GearToolLockedText,
			})
			continue
		end
		local open = function()
			openCharmInventory(slot)
		end
		local id = str(equipped[slot])
		local row = charmById[id]
		if row ~= nil then
			grid.set(slot, {
				Caption = caption,
				Label = row.Name,
				IconKey = id,
				DrawIcon = drawCharm(id),
				Action = P.GearToolChangeText,
				OnPress = open,
				Highlight = invSlot == slot,
			})
		else
			grid.set(slot, {
				Caption = caption,
				Label = P.GearToolEmptyLabel,
				LabelColor = P.SubText,
				IconKey = CHARM_GHOST_KEY,
				DrawIcon = drawGhostCharm,
				OnPress = open,
				Highlight = invSlot == slot,
			})
		end
	end

	local inv = charmInv
	local current = invSlot
	if inv and current then
		if current > slots then
			inv.close()
		else
			inv.setItems(charmItems(current))
		end
	end
end

-- Presets tab (GDD 5.8) -----------------------------------------------------------------------------

local function presetSummary(entry: any): string?
	if type(entry) ~= "table" then
		return nil
	end
	local presetTools = tbl(entry.Tools)
	local presetCharms = tbl(entry.Charms)
	local names: { string } = {}
	for _, family in FAMILIES do
		local id = presetTools[family]
		local row = if type(id) == "string" then toolById[id] else nil
		table.insert(names, if row then row.Name else EMPTY_TEXT)
	end
	local charmNames: { string } = {}
	for slot = 1, MAX_CHARM_SLOTS do
		table.insert(charmNames, charmName(presetCharms[slot]))
	end
	return `{table.concat(names, ", ")} | {table.concat(charmNames, ", ")}`
end

local function buildPresets()
	local list = freshList(PRESETS_TAB)
	if list == nil then
		return
	end
	local count = presetSlots()
	local height = Panel.rowHeight()
	if count == 0 then
		local locked = textLine(list, 1, `Reach level {Config.Unlocks.Presets} to save loadouts`, height, P.Disabled)
		locked.Name = "Locked"
		locked.TextXAlignment = Enum.TextXAlignment.Center
		return
	end

	local presets = tbl(State.get("presets"))
	local small = smallWidth()
	local reserved = rightArea(small, 2)
	for i = 1, count do
		local frame = Panel.row(list, height)
		frame.Name = `Preset{i}`
		frame.LayoutOrder = i
		local summary = presetSummary(presets[i])
		infoColumn(frame, `Preset {i}`, summary or EMPTY_TEXT, reserved, true)

		local save = rightButton(frame, "Save", small, height, 2)
		save.Name = "Save"
		save.Activated:Connect(function()
			fire("SavePreset", i)
		end)
		if summary ~= nil then
			local apply = rightButton(frame, "Apply", small, height, 1)
			apply.Name = "Apply"
			styleGood(apply)
			apply.Activated:Connect(function()
				fire("ApplyPreset", i)
			end)
		end
	end
end

-- Style tab (GDD 5.6) -------------------------------------------------------------------------------

-- Square colour swatch; split into two halves when the row has Color2.
local function swatch(frame: Frame, color: Color3?, color2: Color3?)
	local size = P.GearSwatchSize
	local box = Instance.new("Frame")
	box.Name = "Swatch"
	box.AnchorPoint = Vector2.new(0, 0.5)
	box.Position = UDim2.new(0, P.RowTextPad, 0.5, 0)
	box.Size = UDim2.fromOffset(size, size)
	box.BackgroundColor3 = color or P.Disabled
	box.BackgroundTransparency = if color then 0 else 1
	box.BorderSizePixel = 0
	box.ClipsDescendants = true
	box.Parent = frame
	if color2 then
		local half = Instance.new("Frame")
		half.Name = "Half"
		half.BackgroundColor3 = color2
		half.BorderSizePixel = 0
		half.Position = UDim2.fromScale(1 / 2, 0)
		half.Size = UDim2.fromScale(1 / 2, 1)
		half.Parent = box
	end
	Ui.stroke(box, P.SubText, P.GearSwatchStroke)
end

-- Name label right of the swatch, `reserved` UI units kept free on the right. With a non-empty `source`
-- the name takes the top part and a grey "From: <source>" line sits below it.
local function styleName(frame: Frame, text: string, reserved: number, source: string?)
	local left = P.RowTextPad * 2 + P.GearSwatchSize
	local hasSource = source ~= nil and source ~= ""
	local nameFrac = if hasSource then P.GearStyleNameFrac else 1
	Ui.label({
		Name = "Name",
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(left, 0),
		Size = UDim2.new(1, -(left + reserved), nameFrac, 0),
		Parent = frame,
	})
	if hasSource then
		local from = Ui.label({
			Name = "From",
			Text = `From: {source}`,
			TextColor3 = P.GearFromColor,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.new(0, left, nameFrac, 0),
			Size = UDim2.new(1, -(left + reserved), 1 - nameFrac, 0),
			Parent = frame,
		})
		Ui.hintText(from)
	end
end

local function equipButton(frame: Frame, slot: string, id: string, isEquipped: boolean, width: number, height: number)
	if isEquipped then
		local button = rightButton(frame, "Equipped", width, height, 1)
		button.Name = "Equipped"
		styleDisabled(button)
		return
	end
	local button = rightButton(frame, "Equip", width, height, 1)
	button.Name = "Equip"
	button.Activated:Connect(function()
		fire("EquipCosmetic", slot, id)
	end)
end

-- Rows of one slot, owned first (catalogue order kept within each group).
local function rowsOfSlot(slot: string, owned: { [any]: any }): { CosmeticRow }
	local rows: { CosmeticRow } = {}
	local index: { [CosmeticRow]: number } = {}
	for i, row in COSMETICS do
		if row.Slot == slot then
			table.insert(rows, row)
			index[row] = i
		end
	end
	table.sort(rows, function(a: CosmeticRow, b: CosmeticRow): boolean
		local ao = owned[a.Id] == true
		local bo = owned[b.Id] == true
		if ao ~= bo then
			return ao
		end
		return index[a] < index[b]
	end)
	return rows
end

local function buildStyle()
	local list = freshList(STYLE_TAB)
	if list == nil then
		return
	end
	local owned, equipped = cosmeticsState()
	local balance = shells()
	local height = Panel.rowHeight()
	local width = singleWidth()
	local reserved = rightArea(width, 1)
	local order = 1

	local header = textLine(list, order, `Star Shells: {Format.number(balance)}`, P.GearHeaderHeight, Ui.colors.Accent)
	header.Name = "Header"

	for _, slot in STYLE_SLOTS do
		order += 1
		textLine(list, order, slot, P.GearSectionHeight, Ui.colors.Accent).Name = slot

		local current = str(equipped[slot])
		order += 1
		local none = Panel.row(list, height)
		none.Name = `{slot}None`
		none.LayoutOrder = order
		swatch(none, nil, nil)
		styleName(none, NONE_TEXT, reserved)
		equipButton(none, slot, "", current == "", width, height)

		for _, row in rowsOfSlot(slot, owned) do
			order += 1
			local frame = Panel.row(list, height)
			frame.Name = row.Id
			frame.LayoutOrder = order
			swatch(frame, row.Color, row.Color2)

			local price = row.Price
			if owned[row.Id] == true then
				styleName(frame, row.Name, reserved, row.Source)
				equipButton(frame, slot, row.Id, current == row.Id, width, height)
			elseif type(price) == "number" then
				styleName(frame, row.Name, reserved)
				local button = rightButton(frame, `Buy {Format.number(price)}`, width, height, 1)
				button.Name = "Buy"
				if balance >= price then
					styleGood(button)
				else
					button.BackgroundColor3 = P.Disabled
				end
				local id = row.Id
				button.Activated:Connect(function()
					if shells() >= price then
						fire("BuyCosmetic", id)
					else
						Sound.play("ui_error")
					end
				end)
			else
				-- Reward-only: the source text takes the button's place, wider so long sources fit.
				local fromWidth = rightArea(width, P.GearFromButtons)
				styleName(frame, row.Name, fromWidth)
				local from = Ui.label({
					Name = "From",
					Text = `From: {row.Source}`,
					TextColor3 = P.GearFromColor,
					TextXAlignment = Enum.TextXAlignment.Right,
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -P.RowInset, 0, 0),
					Size = UDim2.new(0, fromWidth - P.RowInset, 1, 0),
					Parent = frame,
				})
				Ui.hintText(from)
			end
		end
	end
end

-- Rebuild -------------------------------------------------------------------------------------------

local function rebuildAll()
	checkConfirm()
	-- Tools: in place (never destroys the grid or an open Inventory overlay).
	refreshTools()
	-- Charms: in place as well (T110).
	refreshCharms()
	buildPresets()
	buildStyle()
end

-- Several keys often change in one patch: coalesce them into one rebuild.
local function queueRebuild()
	if rebuildQueued then
		return
	end
	rebuildQueued = true
	task.defer(function()
		rebuildQueued = false
		rebuildAll()
	end)
end

function GearPanel.init()
	local panel = Panel.create({ Name = "Gear", Title = "Gear", Tabs = { TOOLS_TAB, CHARMS_TAB, PRESETS_TAB, STYLE_TAB } })
	GearPanel.panel = panel
	Panel.sideButton("Gear", "Gear", P.SideOrder.Gear, panel)

	-- Tools: built once and updated in place, so the list keeps its scroll position across state changes.
	local toolsList = Panel.list(makeContent(panel.Tabs[TOOLS_TAB], TOOLS_TAB))
	toolGrid = SlotGrid.new(toolsList, { Count = #FAMILIES })
	local charmsList = Panel.list(makeContent(panel.Tabs[CHARMS_TAB], CHARMS_TAB))
	charmGrid = SlotGrid.new(charmsList, { Count = MAX_CHARM_SLOTS, LayoutOrder = 1 })
	local note = textLine(charmsList, 2, CHARM_NOTE, P.GearNoteHeight, P.SubText)
	note.Name = "Note"
	Ui.hintText(note)
	makeContent(panel.Tabs[PRESETS_TAB], PRESETS_TAB)
	makeContent(panel.Tabs[STYLE_TAB], STYLE_TAB)
	rebuildAll()
end

function GearPanel.start()
	if started then
		return
	end
	started = true
	-- Registered once; rebuilds only replace rows, never these listeners.
	for _, key in STATE_KEYS do
		State.onChanged(key, queueRebuild)
	end
	queueRebuild()
end

return GearPanel
