--!strict
-- Journal panel (GDD 5.1, 7.1, 9): Glims tab with one grid per zone, viewport icons for known species,
-- placeholders for unknown ones and a detail strip. Later tasks add the Sets and Mastery tabs via
-- JournalPanel.panel. Display only: the `glims` state key (key -> count) is owned by the server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Format = require(Shared:WaitForChild("Format"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Sound = require(Lib:WaitForChild("Sound"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local GlimBuilder = require(Lib:WaitForChild("GlimBuilder"))

local State = require(script.Parent:WaitForChild("State"))

local P = Config.Panel
local GLIMS_TAB = "Glims"
local NORMAL = "normal"
local SEP = " - "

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
	building: boolean,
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
	end
	line2.Text = table.concat(second, SEP)
end

local function buildViewport(cell: Cell)
	if cell.viewport ~= nil or cell.building then
		return
	end
	cell.building = true
	task.spawn(function()
		local viewport = Instance.new("ViewportFrame")
		viewport.Name = "Viewport"
		viewport.BackgroundTransparency = 1
		viewport.BorderSizePixel = 0
		viewport.Size = UDim2.fromScale(1, 1)

		local model = GlimBuilder.build(cell.id, NORMAL, P.JournalGlimScale)
		local center = model:GetBoundingBox().Position
		local yaw = math.rad(P.JournalCamYaw)
		local pitch = math.rad(P.JournalCamPitch)
		local d = P.JournalCamDistance
		-- Front is -Z; yaw swings the camera towards +X (front-right), pitch lifts it.
		local offset = Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch)) * d
		local camera = Instance.new("Camera")
		camera.CFrame = CFrame.lookAt(center + offset, center)
		camera.Parent = viewport
		viewport.CurrentCamera = camera
		model.Parent = viewport

		cell.viewport = viewport
		cell.building = false
		viewport.Visible = cell.known == true
		viewport.Parent = cell.icon
	end)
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
		building = false,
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

function JournalPanel.init()
	local panel = Panel.create({ Name = "Journal", Title = "Glim Journal", Tabs = { GLIMS_TAB } })
	JournalPanel.panel = panel
	Panel.sideButton("Journal", "Journal", P.SideOrder.Journal, panel)

	buildGlimsTab(panel.Tabs[GLIMS_TAB])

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
	State.onChanged("glims", function()
		refresh()
	end)
	State.onChanged("level", function()
		refreshSections()
	end)
end

return JournalPanel
