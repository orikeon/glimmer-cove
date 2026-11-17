--!strict
-- Responsive grid of square-ish slot cells (T106), e.g. pool residents, decor slots, tool / charm / style slots.
-- SlotGrid.new(parent, { Count, LayoutOrder? }) -> grid; grid.set(i, state) updates cell i IN PLACE: texts,
-- badge, lock, action and highlight are plain property writes; the icon is redrawn only when state.IconKey changes
-- (glim viewports are expensive). Works inside Panel.list (width = parent, height = rows, AutomaticSize Y).
-- Cell: caption on top, icon in the middle, label at the bottom, badge chip top-right, optional Action strip over
-- the bottom of the icon area (an overlay: the icon always fills the whole icon area, so no room is reserved for it;
-- a state without Action hides any strip left by an earlier state). Cells are Selectable TextButtons (GamepadNav). Pressing the cell or its Action
-- calls state.OnPress (ui_click + Ui.pop); Locked cells show the Lock glyph + text and ignore presses.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Ui = require(script.Parent:WaitForChild("Ui"))
local Responsive = require(script.Parent:WaitForChild("Responsive"))
local Sound = require(script.Parent:WaitForChild("Sound"))
local ItemIcon = require(script.Parent:WaitForChild("ItemIcon"))

local P = Config.Panel

export type SlotState = {
	Caption: string?,
	Label: string?,
	LabelColor: Color3?,
	Badge: string?,
	IconKey: string,
	DrawIcon: (holder: Frame) -> (),
	Locked: string?,
	Action: string?,
	OnPress: (() -> ())?,
	Highlight: boolean?,
}

export type SlotGridOpts = { Count: number, LayoutOrder: number? }

export type Grid = {
	Frame: Frame,
	set: (i: number, state: SlotState) -> (),
}

type Cell = {
	button: TextButton,
	stroke: UIStroke,
	caption: TextLabel,
	icon: Frame,
	label: TextLabel,
	badge: TextLabel,
	lock: Frame,
	lockText: TextLabel,
	action: TextButton,
	iconKey: string?,
	state: SlotState?,
}

local SlotGrid = {}

-- Cells are always square: the side is the larger configured axis, floored at both ButtonMin axes.
local function cellSize(): Vector2
	local wanted = if Responsive.isTouch() then P.SlotCellTouch else P.SlotCell
	local side = math.max(wanted.X, wanted.Y, P.ButtonMin.X, P.ButtonMin.Y)
	return Vector2.new(side, side)
end

local function actionHeight(): number
	return if Responsive.isTouch() then P.SlotActionHeightTouch else P.SlotActionHeight
end

-- Small chip (top-right corner) whose width follows its text. Also used by Inventory cells.
function SlotGrid.badge(parent: GuiObject, zIndex: number): TextLabel
	local badge = Ui.label({
		Name = "Badge",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(0, P.SlotBadgeHeight),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 0,
		BackgroundColor3 = P.SlotBadgeBg,
		TextScaled = false,
		TextSize = P.SlotBadgeTextSize,
		ZIndex = zIndex,
		Visible = false,
		Parent = parent,
	})
	Ui.corner(badge)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, P.SlotBadgePad)
	pad.PaddingRight = UDim.new(0, P.SlotBadgePad)
	pad.Parent = badge
	return badge
end

-- Selectable cell button shared with Inventory cells: opaque panel colour, corner, SubText stroke and `inset`
-- padding on every side. Returns the button and its stroke (repainted by paintStroke).
function SlotGrid.cellButton(parent: Instance, name: string, inset: number): (TextButton, UIStroke)
	local button = Ui.button({
		Name = name,
		Text = "",
		BackgroundColor3 = Ui.colors.Panel,
		BackgroundTransparency = 0,
		Selectable = true,
		Parent = parent,
	})
	Ui.corner(button)
	local stroke = Ui.stroke(button, P.SubText, P.SlotStroke)
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, inset)
	pad.PaddingBottom = UDim.new(0, inset)
	pad.PaddingLeft = UDim.new(0, inset)
	pad.PaddingRight = UDim.new(0, inset)
	pad.Parent = button
	return button, stroke
end

-- Highlighted (selected) cells get the thick accent stroke, the rest the thin SubText one.
function SlotGrid.paintStroke(stroke: UIStroke, lit: boolean)
	stroke.Color = if lit then Ui.colors.Accent else P.SubText
	stroke.Thickness = if lit then P.JournalSelectedStroke else P.SlotStroke
end

local function press(cell: Cell, target: GuiObject)
	local state = cell.state
	if state == nil or state.Locked ~= nil then
		return
	end
	Sound.play("ui_click")
	Ui.pop(target)
	local fn = state.OnPress
	if fn then
		fn()
	end
end

local function makeCell(parent: Frame, index: number): Cell
	local button, stroke = SlotGrid.cellButton(parent, `Slot{index}`, P.SlotInset)
	button.LayoutOrder = index

	local caption = Ui.label({
		Name = "Caption",
		Text = "",
		TextColor3 = P.SubText,
		Size = UDim2.fromScale(1, P.SlotCaptionFrac),
		Parent = button,
	})

	local iconFrac = 1 - P.SlotCaptionFrac - P.SlotLabelFrac
	local iconArea = Instance.new("Frame")
	iconArea.Name = "IconArea"
	iconArea.BackgroundTransparency = 1
	iconArea.BorderSizePixel = 0
	iconArea.Position = UDim2.fromScale(0, P.SlotCaptionFrac)
	iconArea.Size = UDim2.fromScale(1, iconFrac)
	iconArea.Parent = button

	local icon = Instance.new("Frame")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Size = UDim2.fromScale(1, 1)
	icon.Parent = iconArea

	local label = Ui.label({
		Name = "Label",
		Text = "",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, P.SlotLabelFrac),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = button,
	})

	local top = button.ZIndex + P.SlotZIndexBoost
	local badge = SlotGrid.badge(button, top)

	-- Lock overlay over the icon area: glyph on top, the lock text (e.g. 'Lv 8') below.
	local lock = Ui.frame({
		Name = "Lock",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = P.DecorLockedBg,
		BackgroundTransparency = 0,
		ZIndex = top,
		Visible = false,
		Parent = iconArea,
	})
	Ui.corner(lock)
	local lockGlyph = Ui.label({
		Name = "Glyph",
		Text = Config.Icons.Lock.Glyph,
		Size = UDim2.fromScale(1, P.SlotLockGlyphFrac),
		ZIndex = top,
		Parent = lock,
	})
	lockGlyph.TextColor3 = Config.Icons.Lock.Color
	local lockText = Ui.label({
		Name = "Text",
		Text = "",
		Position = UDim2.fromScale(0, P.SlotLockGlyphFrac),
		Size = UDim2.fromScale(1, 1 - P.SlotLockGlyphFrac),
		ZIndex = top,
		Parent = lock,
	})

	local action = Ui.button({
		Name = "Action",
		Text = "",
		TextColor3 = P.DarkText,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.new(1, 0, 0, actionHeight()),
		Selectable = true,
		ZIndex = top,
		Visible = false,
		Parent = iconArea,
	})
	Ui.corner(action)

	local cell: Cell = {
		button = button,
		stroke = stroke,
		caption = caption,
		icon = icon,
		label = label,
		badge = badge,
		lock = lock,
		lockText = lockText,
		action = action,
		iconKey = nil,
		state = nil,
	}
	button.Activated:Connect(function()
		press(cell, button)
	end)
	action.Activated:Connect(function()
		press(cell, action)
	end)
	return cell
end

local function apply(cell: Cell, state: SlotState)
	cell.state = state
	local caption = state.Caption
	cell.caption.Text = caption or ""
	cell.caption.Visible = caption ~= nil

	cell.label.Text = state.Label or ""
	cell.label.TextColor3 = state.LabelColor or Ui.colors.Text

	local badgeText = state.Badge
	cell.badge.Text = badgeText or ""
	cell.badge.Visible = badgeText ~= nil and badgeText ~= ""

	if cell.iconKey ~= state.IconKey then
		cell.iconKey = state.IconKey
		ItemIcon.clear(cell.icon)
		state.DrawIcon(cell.icon)
	end

	local locked = state.Locked
	cell.lock.Visible = locked ~= nil
	cell.lockText.Text = locked or ""
	cell.button.AutoButtonColor = locked == nil

	local actionText = state.Action
	cell.action.Text = actionText or ""
	cell.action.Visible = actionText ~= nil and locked == nil

	SlotGrid.paintStroke(cell.stroke, state.Highlight == true)
end

function SlotGrid.new(parent: GuiObject, opts: SlotGridOpts): Grid
	local frame = Instance.new("Frame")
	frame.Name = "SlotGrid"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.LayoutOrder = opts.LayoutOrder or 0

	local layout = Instance.new("UIGridLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	layout.CellPadding = UDim2.fromOffset(P.SlotGap, P.SlotGap)
	layout.Parent = frame
	-- Room for the highlight stroke so the outer cells are not clipped by a scrolling parent.
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, P.JournalSelectedStroke)
	padding.PaddingBottom = UDim.new(0, P.JournalSelectedStroke)
	padding.PaddingLeft = UDim.new(0, P.JournalSelectedStroke)
	padding.Parent = frame

	local cells: { Cell } = {}
	for i = 1, math.max(0, math.floor(opts.Count)) do
		table.insert(cells, makeCell(frame, i))
	end

	local function restyle()
		local size = cellSize()
		layout.CellSize = UDim2.fromOffset(size.X, size.Y)
		for _, cell in cells do
			cell.action.Size = UDim2.new(1, 0, 0, actionHeight())
		end
	end
	restyle()
	local unhook = Responsive.onChanged(restyle)
	frame.Destroying:Once(unhook)
	frame.Parent = parent

	local grid: Grid = {
		Frame = frame,
		set = function(i: number, state: SlotState)
			local cell = cells[i]
			if cell == nil then
				warn(`[SlotGrid] no cell {i} (Count {#cells})`)
				return
			end
			apply(cell, state)
		end,
	}
	return grid
end

return SlotGrid
