--!strict
-- Gear panel (GDD 5.2, 5.3, 5.8, 9): Tools tab (sidegrades per family), Charms tab (two global slots) and
-- Presets tab. Display only: the server owns ownership, equips and presets; buttons fire BuyGear, EquipGear,
-- SavePreset and ApplyPreset. A later task adds the Style tab via GearPanel.panel.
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

local State = require(script.Parent:WaitForChild("State"))

type ToolRow = { Id: string, Family: string, Name: string, Level: number, Price: number, Line: string }
type CharmRow = { Id: string, Name: string, Level: number, Price: number, Line: string }

local P = Config.Panel
local TOOLS_TAB = "Tools"
local CHARMS_TAB = "Charms"
local PRESETS_TAB = "Presets"
local KIND_TOOL = "Tool"
local KIND_CHARM = "Charm"
local EMPTY_TEXT = "Empty"
local CHARM_NOTE = "Every charm has a plus and a minus. Pick what fits your trip."
local STATE_KEYS: { string } = { "tools", "charms", "presets", "stats", "level", "pearls" }

local TOOLS = (Config.Tools :: any) :: { ToolRow }
local CHARMS = (Config.Charms :: any) :: { CharmRow }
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

-- "Buy <price>": green when affordable; fires BuyGear only when the client sees enough pearls.
local function buyButton(frame: Frame, kind: string, id: string, price: number, width: number, height: number)
	local button = rightButton(frame, `Buy {Format.number(price)}`, width, height, 1)
	button.Name = "Buy"
	if pearls() >= price then
		styleGood(button)
	else
		button.BackgroundColor3 = P.Disabled
	end
	button.Activated:Connect(function()
		if pearls() >= price then
			fire("BuyGear", kind, id)
		else
			Sound.play("ui_error")
		end
	end)
end

-- Tools tab (GDD 5.2) -------------------------------------------------------------------------------

local function buildTools()
	local list = freshList(TOOLS_TAB)
	if list == nil then
		return
	end
	local lvl = level()
	local owned, equipped = toolsState()
	local height = Panel.rowHeight()
	local width = singleWidth()
	local reserved = rightArea(width, 1)
	local order = 0

	for _, family in FAMILIES do
		local ability = ABILITIES[family]
		local abilityName = if type(ability) == "table" then str(ability.Name) else ""
		order += 1
		textLine(list, order, `{family} ({abilityName})`, P.GearSectionHeight, Ui.colors.Accent).Name = family

		local unlock = ZoneUtil.unlockLevelOfFamily(family)
		if lvl < unlock then
			order += 1
			local text = if unlock == math.huge then "Locked" else `Unlocks at level {unlock}`
			local locked = textLine(list, order, text, height, P.Disabled)
			locked.Name = `{family}Locked`
			continue
		end

		for _, row in TOOLS do
			if row.Family ~= family then
				continue
			end
			order += 1
			local frame = Panel.row(list, height)
			frame.Name = row.Id
			frame.LayoutOrder = order
			infoColumn(frame, row.Name, row.Line, reserved)

			if equipped[family] == row.Id then
				local button = rightButton(frame, "Equipped", width, height, 1)
				button.Name = "Equipped"
				styleDisabled(button)
			elseif owned[row.Id] == true then
				local button = rightButton(frame, "Equip", width, height, 1)
				button.Name = "Equip"
				local id = row.Id
				button.Activated:Connect(function()
					fire("EquipGear", KIND_TOOL, id, 0)
				end)
			elseif lvl < row.Level then
				local button = rightButton(frame, `Level {row.Level}`, width, height, 1)
				button.Name = "Level"
				styleDisabled(button)
			else
				buyButton(frame, KIND_TOOL, row.Id, row.Price, width, height)
			end
		end
	end
end

-- Charms tab (GDD 5.3) ------------------------------------------------------------------------------

local function charmName(id: any): string
	local row = if type(id) == "string" then charmById[id] else nil
	return if row then row.Name else EMPTY_TEXT
end

local function buildCharmChips(list: ScrollingFrame, order: number, slots: number, equipped: { [any]: any })
	local bar = Instance.new("Frame")
	bar.Name = "Slots"
	bar.BackgroundTransparency = 1
	bar.BorderSizePixel = 0
	bar.Size = UDim2.new(1, 0, 0, math.max(P.GearChipHeight, P.ButtonMin.Y))
	bar.LayoutOrder = order
	bar.Parent = list

	local share = 1 / math.max(MAX_CHARM_SLOTS, 1)
	local gapShare = P.GearChipGap * (MAX_CHARM_SLOTS - 1) / math.max(MAX_CHARM_SLOTS, 1)
	for slot = 1, MAX_CHARM_SLOTS do
		local text: string
		local filled = false
		if slot > slots then
			local unlock = charmSlotUnlock[slot]
			text = if unlock then `Slot {slot}: Locked (level {unlock})` else `Slot {slot}: Locked`
		else
			local id = equipped[slot]
			filled = type(id) == "string" and charmById[id] ~= nil
			text = `Slot {slot}: {charmName(id)}`
		end
		local chip = Panel.button(bar, text)
		chip.Name = `Slot{slot}`
		chip.Size = UDim2.new(share, -gapShare, 1, 0)
		chip.Position = UDim2.new(share * (slot - 1), (P.GearChipGap - gapShare) * (slot - 1), 0, 0)
		if filled then
			-- Pressing a filled chip empties that slot.
			chip.Activated:Connect(function()
				fire("EquipGear", KIND_CHARM, "", slot)
			end)
		elseif slot > slots then
			styleDisabled(chip)
		else
			chip.BackgroundColor3 = Ui.colors.Panel
			chip.AutoButtonColor = false
		end
	end
end

local function buildCharms()
	local list = freshList(CHARMS_TAB)
	if list == nil then
		return
	end
	local lvl = level()
	local slots = charmSlots()
	local owned, equipped = charmsState()
	local height = Panel.rowHeight()
	local small = smallWidth()
	local single = singleWidth()
	local reserved = math.max(rightArea(single, 1), rightArea(small, MAX_CHARM_SLOTS))

	local order = 1
	buildCharmChips(list, order, slots, equipped)

	for _, row in CHARMS do
		order += 1
		local frame = Panel.row(list, height)
		frame.Name = row.Id
		frame.LayoutOrder = order
		infoColumn(frame, row.Name, row.Line, reserved)

		if owned[row.Id] == true then
			-- Slot buttons for unlocked slots only, Slot 1 leftmost.
			for slot = 1, slots do
				local index = slots - slot + 1
				if equipped[slot] == row.Id then
					local button = rightButton(frame, "Equipped", small, height, index)
					button.Name = `Slot{slot}`
					styleDisabled(button)
				else
					local button = rightButton(frame, `Slot {slot}`, small, height, index)
					button.Name = `Slot{slot}`
					local id = row.Id
					button.Activated:Connect(function()
						fire("EquipGear", KIND_CHARM, id, slot)
					end)
				end
			end
		elseif lvl < row.Level then
			local button = rightButton(frame, `Level {row.Level}`, single, height, 1)
			button.Name = "Level"
			styleDisabled(button)
		else
			buyButton(frame, KIND_CHARM, row.Id, row.Price, single, height)
		end
	end

	order += 1
	local note = textLine(list, order, CHARM_NOTE, P.GearNoteHeight, P.SubText)
	note.Name = "Note"
	Ui.hintText(note)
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

-- Rebuild -------------------------------------------------------------------------------------------

local function rebuildAll()
	checkConfirm()
	buildTools()
	buildCharms()
	buildPresets()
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
	local panel = Panel.create({ Name = "Gear", Title = "Gear", Tabs = { TOOLS_TAB, CHARMS_TAB, PRESETS_TAB } })
	GearPanel.panel = panel
	Panel.sideButton("Gear", "Gear", P.SideOrder.Gear, panel)

	makeContent(panel.Tabs[TOOLS_TAB], TOOLS_TAB)
	makeContent(panel.Tabs[CHARMS_TAB], CHARMS_TAB)
	makeContent(panel.Tabs[PRESETS_TAB], PRESETS_TAB)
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
