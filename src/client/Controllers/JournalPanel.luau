--!strict
-- Journal panel (GDD 5.1, 5.4, 5.5, 7.1, 9): Glims tab with one grid per zone, viewport icons for known species,
-- placeholders for unknown ones and a detail strip; Sets tab (collection sets, claims via ClaimSet) and Mastery tab
-- (rank, progress, next reward, passive bonus per track). Display only: `glims`, `sets` and `mastery` are owned
-- by the server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Format = require(Shared:WaitForChild("Format"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local SetInfo = require(Shared:WaitForChild("SetInfo"))
local RewardText = require(Shared:WaitForChild("RewardText"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Sound = require(Lib:WaitForChild("Sound"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local GlimIcon = require(Lib:WaitForChild("GlimIcon"))

local State = require(script.Parent:WaitForChild("State"))

local P = Config.Panel
local GLIMS_TAB = "Glims"
local SETS_TAB = "Sets"
local MASTERY_TAB = "Mastery"
local NORMAL = "normal"
local SEP = " - "
local LIST_SEP = ", "
local UNKNOWN_NAME = "???"
local CLAIM_SOUND = "quest_claim"
local CARE_TRACK = "Care"
local RULE_VARIANT = "Variant"
local RULE_RARITY = "Rarity"

type Cell = {
	id: string,
	button: TextButton,
	stroke: UIStroke,
	icon: Frame,
	question: TextLabel,
	name: TextLabel,
	count: TextLabel,
	known: boolean?,
	viewport: ViewportFrame?,
}

type Section = { zone: typeof(Config.Zones[1]), title: TextLabel }
type Entry = { sp: GlimInfo.SpeciesRow, index: number }

-- Per species: total caught, best single-key count, and owned variant counts.
type Owned = { total: number, best: number, variants: { [string]: number } }

local JournalPanel = {}

JournalPanel.panel = (nil :: any) :: Panel.PanelObj

local cells: { [string]: Cell } = {}
local cellOrder: { Cell } = {}
local sections: { Section } = {}
local headerLabel: TextLabel? = nil
local detailLine1: TextLabel? = nil
local detailLine2: TextLabel? = nil
local selected: string? = nil
local opened = false
local started = false
local owned: { [string]: Owned } = {}
local setsBody: Frame? = nil
local masteryBody: Frame? = nil
local badge: TextLabel? = nil
local rebuildQueued = false
-- Last seen "claimable" flag per set id; nil until first seen (seeded in start so the first sync is silent).
local prevClaimable: { [string]: boolean } = {}

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

local function rarityColor(speciesId: string): Color3
	local rarity = GlimInfo.rarityRow(speciesId)
	return if rarity then rarity.Color else Ui.colors.Text
end

local function rarityOrder(speciesId: string): number
	local rarity = GlimInfo.rarityRow(speciesId)
	return if rarity then rarity.Order else math.huge
end

-- Aggregates the `glims` map per species (keys of any variant with count >= 1).
local function collect(): { [string]: Owned }
	local result: { [string]: Owned } = {}
	local glims = State.get("glims")
	if type(glims) ~= "table" then
		return result
	end
	for key, raw in glims do
		if type(key) ~= "string" then
			continue
		end
		local count = math.floor(num(raw))
		if count < 1 or not GlimInfo.valid(key) then
			continue
		end
		local speciesId, variantId = GlimInfo.split(key)
		local entry = result[speciesId]
		if entry == nil then
			entry = { total = 0, best = 0, variants = {} }
			result[speciesId] = entry
		end
		local e = entry :: Owned
		e.total += count
		e.best = math.max(e.best, count)
		e.variants[variantId] = (e.variants[variantId] or 0) + count
	end
	return result
end

local function variantName(variantId: string): string
	if variantId == NORMAL then
		return "Normal"
	end
	local v = GlimInfo.variant(variantId)
	return if v and v.Name ~= "" then v.Name else variantId
end

-- "Normal x12, Pearly x1": normal first, then by name.
local function variantsText(entry: Owned): string
	local ids: { string } = {}
	for variantId in entry.variants do
		table.insert(ids, variantId)
	end
	table.sort(ids, function(a: string, b: string): boolean
		if (a == NORMAL) ~= (b == NORMAL) then
			return a == NORMAL
		end
		return variantName(a) < variantName(b)
	end)
	local parts: { string } = {}
	for _, variantId in ids do
		table.insert(parts, `{variantName(variantId)} x{Format.number(entry.variants[variantId])}`)
	end
	return table.concat(parts, ", ")
end

-- T116: "Statue: Normal, Golden" for the owned statues of a species (decor state Statues), "" when none.
local function statuesText(speciesId: string): string
	local decor = State.get("decor")
	local statues = if type(decor) == "table" and type(decor.Statues) == "table" then decor.Statues else {}
	local ids: { string } = {}
	for key, value in statues do
		if type(key) == "string" and value == true then
			local sid, variantId = GlimInfo.split(key)
			if sid == speciesId then
				table.insert(ids, variantId)
			end
		end
	end
	if #ids == 0 then
		return ""
	end
	table.sort(ids, function(a: string, b: string): boolean
		if (a == NORMAL) ~= (b == NORMAL) then
			return a == NORMAL
		end
		return variantName(a) < variantName(b)
	end)
	local names: { string } = {}
	for _, variantId in ids do
		table.insert(names, variantName(variantId))
	end
	return string.format(Config.Statues.JournalText, table.concat(names, Config.Statues.JournalSeparator))
end

local function updateDetail()
	local line1 = detailLine1
	local line2 = detailLine2
	if line1 == nil or line2 == nil then
		return
	end
	local speciesId = selected
	if speciesId == nil then
		line1.Text = "Tap a Glim to see details"
		line1.TextColor3 = P.SubText
		line2.Text = ""
		return
	end
	local sp = GlimInfo.species(speciesId)
	local entry = owned[speciesId]
	local first: { string } = {
		if entry and sp then sp.Name else "Unknown Glim",
		if sp then sp.Rarity else "",
	}
	if entry then
		local trait = GlimInfo.trait(speciesId)
		if trait then
			table.insert(first, trait.Line)
		end
	end
	line1.Text = table.concat(first, SEP)
	line1.TextColor3 = rarityColor(speciesId)

	local second: { string } = { GlimInfo.hint(speciesId) }
	if entry then
		table.insert(second, variantsText(entry))
		table.insert(second, `Bond {GlimInfo.stars(entry.best)}/{#Config.Glims.Bond.Thresholds}`)
		local statues = statuesText(speciesId)
		if statues ~= "" then
			table.insert(second, statues)
		end
	end
	line2.Text = table.concat(second, SEP)
end

local function buildViewport(cell: Cell)
	if cell.viewport ~= nil then
		return
	end
	-- The model is filled in asynchronously by GlimIcon; the empty viewport is transparent meanwhile.
	local viewport = GlimIcon.create(cell.id, NORMAL, cell.icon, GlimIcon.JournalView)
	viewport.Visible = cell.known == true
	cell.viewport = viewport
end

local function setKnown(cell: Cell, known: boolean)
	if cell.known == known then
		return
	end
	cell.known = known
	cell.button.BackgroundColor3 = if known then Ui.colors.Panel else P.JournalUnknownBg
	cell.question.Visible = not known
	cell.name.Visible = known
	cell.count.Visible = known
	local viewport = cell.viewport
	if viewport then
		viewport.Visible = known
	end
	if known and opened then
		buildViewport(cell)
	end
end

local function refresh()
	owned = collect()
	local discovered = 0
	for _, cell in cellOrder do
		local entry = owned[cell.id]
		if entry then
			discovered += 1
			cell.count.Text = `x{Format.number(entry.total)}`
		end
		setKnown(cell, entry ~= nil)
	end
	local header = headerLabel
	if header then
		header.Text = `Discovered {discovered} / {#Config.Glims.Species}`
	end
	updateDetail()
end

local function refreshSections()
	local level = State.get("level")
	for _, section in sections do
		local zone = section.zone
		local locked = type(level) == "number" and level < zone.UnlockLevel
		section.title.Text = if locked then `{zone.Name} (level {zone.UnlockLevel})` else zone.Name
	end
end

local function selectSpecies(speciesId: string)
	local previous = selected
	selected = speciesId
	if previous and cells[previous] then
		cells[previous].stroke.Thickness = Config.Ui.StrokeThickness
	end
	local cell = cells[speciesId]
	if cell then
		cell.stroke.Thickness = P.JournalSelectedStroke
		Ui.pop(cell.button)
	end
	Sound.play("ui_click")
	updateDetail()
end

local function buildCell(grid: Frame, sp: GlimInfo.SpeciesRow, order: number): Cell
	local button = Ui.button({
		Name = sp.Id,
		Text = "",
		AutoButtonColor = true,
		BackgroundColor3 = P.JournalUnknownBg,
		BackgroundTransparency = 0,
		LayoutOrder = order,
		Parent = grid,
	})
	Ui.corner(button)
	local stroke = Ui.stroke(button, rarityColor(sp.Id))

	local inset = P.JournalCellInset
	local icon = Instance.new("Frame")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Position = UDim2.fromOffset(inset, inset)
	icon.Size = UDim2.new(1, -inset * 2, P.JournalIconFrac, -inset)
	icon.Parent = button

	local question = Ui.label({
		Name = "Unknown",
		Text = "?",
		TextColor3 = rarityColor(sp.Id),
		Size = UDim2.fromScale(1, 1),
		Parent = icon,
	})
	local name = Ui.label({
		Name = "GlimName",
		Text = sp.Name,
		Position = UDim2.new(0, inset, P.JournalIconFrac, 0),
		Size = UDim2.new(1, -inset * 2, P.JournalNameFrac, 0),
		Visible = false,
		Parent = button,
	})
	local count = Ui.label({
		Name = "Count",
		Text = "",
		TextColor3 = P.SubText,
		Position = UDim2.new(0, inset, P.JournalIconFrac + P.JournalNameFrac, 0),
		Size = UDim2.new(1, -inset * 2, 1 - P.JournalIconFrac - P.JournalNameFrac, -inset),
		Visible = false,
		Parent = button,
	})

	local cell: Cell = {
		id = sp.Id,
		button = button,
		stroke = stroke,
		icon = icon,
		question = question,
		name = name,
		count = count,
		known = nil,
		viewport = nil,
	}
	button.Activated:Connect(function()
		selectSpecies(sp.Id)
	end)
	return cell
end

local function buildGlimsTab(body: Frame)
	headerLabel = Ui.label({
		Name = "Header",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, P.JournalHeaderHeight),
		Parent = body,
	})

	local listTop = P.JournalHeaderHeight + P.Pad
	local listBottom = P.JournalDetailHeight + P.Pad
	local holder = Instance.new("Frame")
	holder.Name = "Body"
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Position = UDim2.fromOffset(0, listTop)
	holder.Size = UDim2.new(1, 0, 1, -(listTop + listBottom))
	holder.Parent = body
	local list = Panel.list(holder)

	local cellSize = if Responsive.isTouch() then P.JournalCellTouch else P.JournalCell
	for zoneIndex, zone in Config.Zones do
		local title = Ui.label({
			Name = `{zone.Id}_Title`,
			Text = zone.Name,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.new(1, 0, 0, P.JournalSectionHeight),
			LayoutOrder = zoneIndex * 2 - 1,
			Parent = list,
		})
		table.insert(sections, { zone = zone, title = title })

		local grid = Instance.new("Frame")
		grid.Name = zone.Id
		grid.BackgroundTransparency = 1
		grid.BorderSizePixel = 0
		grid.Size = UDim2.fromScale(1, 0)
		grid.AutomaticSize = Enum.AutomaticSize.Y
		grid.LayoutOrder = zoneIndex * 2
		grid.Parent = list
		local layout = Instance.new("UIGridLayout")
		layout.CellSize = UDim2.fromOffset(cellSize.X, cellSize.Y)
		layout.CellPadding = UDim2.fromOffset(P.JournalCellGap, P.JournalCellGap)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = grid
		-- Room for the stroke so the outer cells are not clipped by the scrolling frame.
		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0, P.JournalSelectedStroke)
		padding.PaddingBottom = UDim.new(0, P.JournalSelectedStroke)
		padding.PaddingLeft = UDim.new(0, P.JournalSelectedStroke)
		padding.Parent = grid

		-- Species of this zone by rarity order, data order within a rarity.
		local entries: { Entry } = {}
		for index, sp in Config.Glims.Species do
			if sp.Zone == zone.Id then
				table.insert(entries, { sp = sp, index = index })
			end
		end
		table.sort(entries, function(a: Entry, b: Entry): boolean
			local ra, rb = rarityOrder(a.sp.Id), rarityOrder(b.sp.Id)
			if ra ~= rb then
				return ra < rb
			end
			return a.index < b.index
		end)
		for i, entry in entries do
			local cell = buildCell(grid, entry.sp, i)
			cells[entry.sp.Id] = cell
			table.insert(cellOrder, cell)
		end
	end

	local detail = Ui.frame({
		Name = "Detail",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, P.JournalDetailHeight),
		Parent = body,
	})
	Ui.corner(detail)
	detailLine1 = Ui.label({
		Name = "Line1",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(P.RowTextPad, 0),
		Size = UDim2.new(1, -P.RowTextPad * 2, P.JournalDetailSplit, 0),
		Parent = detail,
	})
	local line2 = Ui.label({
		Name = "Line2",
		Text = "",
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.new(0, P.RowTextPad, P.JournalDetailSplit, 0),
		Size = UDim2.new(1, -P.RowTextPad * 2, 1 - P.JournalDetailSplit, 0),
		Parent = detail,
	})
	Ui.hintText(line2)
	detailLine2 = line2
end

-- Shared helpers for the Sets and Mastery tabs ------------------------------------------------------

local function tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

local function levelNow(): number
	return num(State.get("level"))
end

-- Sanitised `glims` map for SetInfo (string keys, number counts only).
local function glimsMap(): { [string]: number }
	local result: { [string]: number } = {}
	for key, count in tbl(State.get("glims")) do
		if type(key) == "string" and type(count) == "number" then
			result[key] = count
		end
	end
	return result
end

local function setsMap(): { [string]: boolean }
	local result: { [string]: boolean } = {}
	for id, claimed in tbl(State.get("sets")) do
		if type(id) == "string" and claimed == true then
			result[id] = true
		end
	end
	return result
end

local function setClaimable(row: SetInfo.SetRow, glims: { [string]: number }, claimed: { [string]: boolean }): boolean
	return claimed[row.Id] ~= true and SetInfo.complete(row, glims)
end

-- Bar with a centred "text" label; `frac` in [0, 1].
local function progressBar(parent: GuiObject, frac: number, text: string, fillColor: Color3, position: UDim2, size: UDim2)
	local back = Ui.frame({
		Name = "Bar",
		BackgroundColor3 = P.GoalsBarBack,
		BackgroundTransparency = 0,
		Position = position,
		Size = size,
		Parent = parent,
	})
	Ui.corner(back)
	local fill = Ui.frame({
		Name = "Fill",
		BackgroundColor3 = fillColor,
		BackgroundTransparency = 0,
		Size = UDim2.fromScale(math.clamp(frac, 0, 1), 1),
		Parent = back,
	})
	Ui.corner(fill)
	local count = Ui.label({
		Name = "Count",
		Text = text,
		Size = UDim2.fromScale(1, 1),
		ZIndex = back.ZIndex + 1,
		Parent = back,
	})
	Ui.stroke(count, P.DarkText)
end

-- Replaces the tab content with a fresh list, keeping the scroll position.
local function freshList(body: Frame): ScrollingFrame
	local old = body:FindFirstChild("List")
	local canvas = if old and old:IsA("ScrollingFrame") then old.CanvasPosition else Vector2.zero
	body:ClearAllChildren()
	local list = Panel.list(body)
	task.defer(function()
		if list.Parent then
			list.CanvasPosition = canvas
		end
	end)
	return list
end

-- Sets tab -----------------------------------------------------------------------------------------

-- Rule text built from the Rule fields, e.g. "Catch 5 different Pearly Glims".
local function ruleText(rule: any): string
	local count = Format.number(num(rule.Count))
	local what = ""
	if rule.Kind == RULE_VARIANT and type(rule.Variant) == "string" then
		local v = GlimInfo.variant(rule.Variant)
		what = if v and v.Name ~= "" then v.Name else rule.Variant
	elseif rule.Kind == RULE_RARITY and type(rule.Rarity) == "string" then
		what = rule.Rarity
	end
	return if what ~= "" then `Catch {count} different {what} Glims` else `Catch {count} different Glims`
end

-- "Missing: ..." for member sets (name once the species' zone is unlocked, else "???"); rule text for rule sets.
local function missingText(row: SetInfo.SetRow, caught: { [string]: Owned }, level: number): string
	local members = row.Members
	if members == nil then
		return if row.Rule then ruleText(row.Rule) else ""
	end
	local names: { string } = {}
	for _, speciesId in members do
		if caught[speciesId] then
			continue
		end
		local sp = GlimInfo.species(speciesId)
		local zone = if sp then ZoneUtil.byId(sp.Zone) else nil
		local known = sp ~= nil and zone ~= nil and level >= zone.UnlockLevel
		table.insert(names, if known and sp then sp.Name else UNKNOWN_NAME)
	end
	return if #names > 0 then "Missing: " .. table.concat(names, LIST_SEP) else ""
end

local function setRow(list: ScrollingFrame, order: number, row: SetInfo.SetRow, glims: { [string]: number },
	claimed: { [string]: boolean }, caught: { [string]: Owned }, level: number)
	local height = P.JournalSetRowHeight
	local frame = Panel.row(list, height)
	frame.Name = row.Id
	frame.LayoutOrder = order

	local isClaimed = claimed[row.Id] == true
	local rightArea = math.max(P.JournalSetRightWidth, P.ButtonMin.X) + P.RowInset * 2
	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(P.RowTextPad, P.RowInset)
	info.Size = UDim2.new(1, -(P.RowTextPad + rightArea), 1, -P.RowInset * 2)
	info.ClipsDescendants = true
	info.Parent = frame

	local nameFrac = P.JournalSetNameFrac
	local missingFrac = P.JournalSetMissingFrac
	local rewardFrac = P.JournalSetRewardFrac
	Ui.label({
		Name = "SetName",
		Text = row.Name,
		TextColor3 = if isClaimed then P.SubText else Ui.colors.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1 - rewardFrac, nameFrac),
		Parent = info,
	})
	local reward = Ui.label({
		Name = "Reward",
		Text = RewardText.list(row.Rewards, level),
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.fromScale(1 - rewardFrac, 0),
		Size = UDim2.fromScale(rewardFrac, nameFrac),
		Parent = info,
	})
	Ui.hintText(reward)
	local missing = Ui.label({
		Name = "Missing",
		Text = missingText(row, caught, level),
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, nameFrac),
		Size = UDim2.fromScale(1, missingFrac),
		Parent = info,
	})
	Ui.hintText(missing)

	local have, need = SetInfo.progress(row, glims)
	progressBar(
		info,
		if need > 0 then have / need else 0,
		`{Format.number(have)}/{Format.number(need)}`,
		if isClaimed then P.Disabled else P.GoalsBarFill,
		UDim2.fromScale(0, nameFrac + missingFrac),
		UDim2.fromScale(1, 1 - nameFrac - missingFrac)
	)

	if isClaimed then
		Ui.label({
			Name = "Claimed",
			Text = "Claimed",
			TextColor3 = Ui.colors.Good,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -P.RowInset, 0, 0),
			Size = UDim2.new(0, rightArea - P.RowInset * 2, 1, 0),
			Parent = frame,
		})
	elseif setClaimable(row, glims, claimed) then
		local button = Panel.button(frame, "Claim", Vector2.new(P.JournalSetRightWidth, Panel.rowHeight() - P.RowInset * 2))
		button.Name = "Claim"
		button.BackgroundColor3 = Ui.colors.Good
		button.TextColor3 = P.DarkText
		button.AnchorPoint = Vector2.new(1, 0.5)
		button.Position = UDim2.new(1, -P.RowInset, 0.5, 0)
		local id = row.Id
		button.Activated:Connect(function()
			Remotes.event("ClaimSet"):FireServer(id)
		end)
	end
end

local function buildSets()
	local body = setsBody
	if body == nil then
		return
	end
	local list = freshList(body)
	local glims = glimsMap()
	local claimed = setsMap()
	local caught = collect()
	local level = levelNow()

	-- Data order, claimed sets at the bottom.
	local rows: { { row: SetInfo.SetRow, index: number } } = {}
	for index, row in Config.Sets do
		table.insert(rows, { row = row, index = index })
	end
	table.sort(rows, function(a, b): boolean
		local ca, cb = claimed[a.row.Id] == true, claimed[b.row.Id] == true
		if ca ~= cb then
			return cb
		end
		return a.index < b.index
	end)
	for order, entry in rows do
		setRow(list, order, entry.row, glims, claimed, caught, level)
	end
end

-- Badge on the side button while any set is claimable; quest_claim when a claimable set becomes claimed.
-- `silent` seeds the flags without a sound (first sync).
local function trackSets(silent: boolean)
	local glims = glimsMap()
	local claimed = setsMap()
	local anyClaimable = false
	local justClaimed = false
	for _, row in Config.Sets do
		local claimable = setClaimable(row, glims, claimed)
		if prevClaimable[row.Id] == true and claimed[row.Id] == true then
			justClaimed = true
		end
		prevClaimable[row.Id] = claimable
		anyClaimable = anyClaimable or claimable
	end
	local b = badge
	if b then
		b.Visible = anyClaimable
	end
	if justClaimed and not silent then
		Sound.play(CLAIM_SOUND)
	end
end

-- Mastery tab --------------------------------------------------------------------------------------

local function percent(fraction: number): string
	return Format.number(fraction * P.PercentScale)
end

local function masteryBlock(list: ScrollingFrame, order: number, track: string, data: { [any]: any }, level: number)
	local def = Config.Mastery.Tracks[track]
	local thresholds = Config.Mastery.Thresholds
	local rank = math.max(0, math.floor(num(data.Rank)))
	local points = num(data.Points)
	local nextAt: number? = if type(data.Next) == "number" then data.Next else nil
	local unlockLevel = if track == CARE_TRACK then 0 else ZoneUtil.unlockLevelOfFamily(track)
	local locked = level < unlockLevel

	local frame = Panel.row(list, P.JournalMasteryHeight)
	frame.Name = track
	frame.LayoutOrder = order
	if locked then
		frame.BackgroundColor3 = P.JournalMasteryLockedBg
	end

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(P.RowTextPad, P.RowInset)
	info.Size = UDim2.new(1, -P.RowTextPad * 2, 1, -P.RowInset * 2)
	info.Parent = frame

	local titleFrac = P.JournalMasteryTitleFrac
	local barFrac = P.JournalMasteryBarFrac
	local nextFrac = P.JournalMasteryNextFrac
	local rankWidth = P.JournalMasteryRankWidth
	Ui.label({
		Name = "TrackName",
		Text = if type(data.Name) == "string" then data.Name elseif def then def.Name else track,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, -rankWidth, titleFrac, 0),
		Parent = info,
	})
	Ui.label({
		Name = "Rank",
		Text = `Rank {Format.number(rank)}/{Format.number(#thresholds)}`,
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, rankWidth, titleFrac, 0),
		Parent = info,
	})

	local barText: string
	local frac: number
	if nextAt then
		local prev = thresholds[rank] or 0
		local span = nextAt - prev
		frac = if span > 0 then (points - prev) / span else 0
		barText = `{Format.number(points)}/{Format.number(nextAt)}`
	else
		frac = 1
		barText = "Max rank"
	end
	progressBar(
		info,
		frac,
		barText,
		if locked then P.Disabled else P.GoalsBarFill,
		UDim2.fromScale(0, titleFrac),
		UDim2.fromScale(1, barFrac)
	)

	local nextReward = if type(data.NextReward) == "string" then data.NextReward else nil
	local nextLabel = Ui.label({
		Name = "Next",
		Text = if nextReward then `Next: {nextReward}` else "All rank rewards earned",
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, titleFrac + barFrac),
		Size = UDim2.fromScale(1, nextFrac),
		Parent = info,
	})
	Ui.hintText(nextLabel)

	local passiveText: string
	if locked then
		passiveText = `Unlocks at level {Format.number(unlockLevel)}`
	elseif track == CARE_TRACK then
		passiveText = `+{percent(rank * Config.Mastery.CarePerRank)}% pool pearls`
	else
		passiveText = `+{percent(rank * Config.Catch.MasteryXpPerRank)}% XP with this tool`
	end
	local passive = Ui.label({
		Name = "Passive",
		Text = passiveText,
		TextColor3 = if locked then P.SubText else Ui.colors.Good,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, titleFrac + barFrac + nextFrac),
		Size = UDim2.fromScale(1, 1 - titleFrac - barFrac - nextFrac),
		Parent = info,
	})
	Ui.hintText(passive)
end

local function buildMastery()
	local body = masteryBody
	if body == nil then
		return
	end
	local list = freshList(body)
	local mastery = tbl(State.get("mastery"))
	local level = levelNow()
	for order, track in Config.Mastery.Order do
		masteryBlock(list, order, track, tbl(mastery[track]), level)
	end
end

-- Several keys often change in one patch: coalesce them into one rebuild.
local function queueRebuild()
	if rebuildQueued then
		return
	end
	rebuildQueued = true
	task.defer(function()
		rebuildQueued = false
		buildSets()
		buildMastery()
	end)
end

function JournalPanel.init()
	local panel = Panel.create({ Name = "Journal", Title = "Glim Journal", Tabs = { GLIMS_TAB } })
	JournalPanel.panel = panel
	local sideButton = Panel.sideButton("Journal", "Journal", P.SideOrder.Journal, panel)
	badge = Ui.badge(sideButton)

	buildGlimsTab(panel.Tabs[GLIMS_TAB])
	setsBody = panel.addTab(SETS_TAB)
	masteryBody = panel.addTab(MASTERY_TAB)
	buildSets()
	buildMastery()

	-- Viewports are built lazily: first open builds every known species, later discoveries build in place.
	panel.onOpen(function()
		if opened then
			return
		end
		opened = true
		for _, cell in cellOrder do
			if cell.known then
				buildViewport(cell)
			end
		end
	end)
	refresh()
	refreshSections()
end

function JournalPanel.start()
	if started then
		return
	end
	started = true
	trackSets(true)
	State.onChanged("glims", function()
		refresh()
		trackSets(false)
		queueRebuild()
	end)
	State.onChanged("sets", function()
		trackSets(false)
		queueRebuild()
	end)
	State.onChanged("mastery", queueRebuild)
	State.onChanged("decor", updateDetail) -- T116: statue line in the species detail
	State.onChanged("level", function()
		refreshSections()
		queueRebuild()
	end)
	queueRebuild()
end

return JournalPanel
