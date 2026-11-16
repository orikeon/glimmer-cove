--!strict
-- Inventory window (T106): an overlay over a whole Panel with a Back header, an item GRID (rows and columns of icon
-- cells with name + badge) and a SIDE PANEL (big icon, name, info lines, action buttons) for the selected item.
--   local inv = Inventory.open(panel, { Title, SortText?, EmptyText, SelectedId? })
--   inv.setItems(items)  -- diffs by Id: kept cells are reused (icon redrawn only when IconKey changes), scroll
--                        -- position and selection are kept; call it on every state change
--   inv.close() / inv.isOpen()
-- The overlay closes itself (once, every connection released) on Back, when the panel closes (panel.close or
-- another panel opening) and on a tab change. One Inventory per panel: opening a new one closes the old.
-- Below Config.Panel.InvStackBelow units of width the side panel moves under the grid.
-- An item's optional Extra(holder) draws custom side content under its lines (T118 dye swatches).
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Ui = require(script.Parent:WaitForChild("Ui"))
local Responsive = require(script.Parent:WaitForChild("Responsive"))
local Sound = require(script.Parent:WaitForChild("Sound"))
local Panel = require(script.Parent:WaitForChild("Panel"))
local SlotGrid = require(script.Parent:WaitForChild("SlotGrid"))
local ItemIcon = require(script.Parent:WaitForChild("ItemIcon"))

local P = Config.Panel

local KIND_GOOD = "good"
local KIND_BAD = "bad"
local KIND_DISABLED = "disabled"
local ICON_KEY_SEP = "\0" -- side icon identity = Id .. ICON_KEY_SEP .. IconKey

export type Line = { Text: string, Color: Color3? }
export type Action = { Text: string, Kind: string, OnPress: (() -> ())? }
export type Item = {
	Id: string,
	Name: string,
	NameColor: Color3?,
	IconKey: string,
	DrawIcon: (holder: Frame) -> (),
	Badge: string?,
	BadgeColor: Color3?,
	Dim: boolean?,
	Lines: { Line },
	Actions: { Action },
	-- Optional custom side content (T118) drawn into a frame under the lines (auto height, full width). Redrawn
	-- (frame cleared first) only when the selected Id or ExtraKey changes.
	Extra: ((holder: Frame) -> ())?,
	ExtraKey: string?,
}
export type Opts = { Title: string, SortText: string?, EmptyText: string, SelectedId: string? }
export type Handle = {
	Frame: Frame,
	setItems: (items: { Item }) -> (),
	close: () -> (),
	isOpen: () -> boolean,
}

type ItemCell = {
	conn: RBXScriptConnection, -- the cell's Activated connection, released when the cell is removed
	button: TextButton,
	stroke: UIStroke,
	icon: Frame,
	shade: Frame,
	name: TextLabel,
	badge: TextLabel,
	iconKey: string?,
}

local Inventory = {}

local openByPanel: { [Panel.PanelObj]: Handle } = {}

local function cellBase(): Vector2
	local wanted = if Responsive.isTouch() then P.InvCellTouch else P.InvCell
	return Vector2.new(math.max(wanted.X, P.ButtonMin.X), math.max(wanted.Y, P.ButtonMin.Y))
end

local function buttonHeight(): number
	local wanted = if Responsive.isTouch() then P.InvButtonHeightTouch else P.InvButtonHeight
	return math.max(wanted, P.ButtonMin.Y)
end

local function plainFrame(name: string, parent: Instance): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Parent = parent
	return f
end

local function paintAction(button: TextButton, kind: string)
	if kind == KIND_GOOD then
		button.BackgroundColor3 = Ui.colors.Good
		button.TextColor3 = P.DarkText
	elseif kind == KIND_BAD then
		button.BackgroundColor3 = Ui.colors.Bad
		button.TextColor3 = Ui.colors.Text
	elseif kind == KIND_DISABLED then
		button.BackgroundColor3 = P.Disabled
		button.TextColor3 = Ui.colors.Text
	else
		button.BackgroundColor3 = Ui.colors.Accent
		button.TextColor3 = P.DarkText
	end
	button.AutoButtonColor = kind ~= KIND_DISABLED
end

function Inventory.open(panel: Panel.PanelObj, opts: Opts): Handle
	local previous = openByPanel[panel]
	if previous then
		previous.close()
	end

	local closed = false
	local conns: { RBXScriptConnection } = {}
	local unhooks: { () -> () } = {}

	local overlay = Ui.frame({
		Name = "Inventory",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = P.InvDim,
		BackgroundTransparency = P.InvDimAlpha,
		Active = true,
		ZIndex = P.InvZIndex,
	})
	Ui.corner(overlay)

	-- Zero-height probe of InvCell.X UI units: AbsoluteSize.X / InvCell.X = pixels per UI unit (screen and
	-- open-tween UIScales included), so the overlay can be measured in the same units as Config.
	local probe = plainFrame("UnitProbe", overlay)
	probe.Size = UDim2.fromOffset(P.InvCell.X, 0)

	-- Header: Back on the left, title, sort text on the right.
	local header = plainFrame("Header", overlay)
	local back = Panel.button(header, P.InvBackText, Vector2.new(P.InvBackWidth, P.InvHeaderHeight))
	back.Name = "Back"
	back.Selectable = true
	local title = Ui.label({
		Name = "Title",
		Text = opts.Title,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = header,
	})
	local sort = Ui.label({
		Name = "Sort",
		Text = opts.SortText or "",
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromScale(P.InvSortFrac, 1),
		Visible = opts.SortText ~= nil,
		Parent = header,
	})
	Ui.hintText(sort)

	-- Item grid.
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Items"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.CanvasSize = UDim2.new()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = P.ScrollBarThickness
	scroll.ScrollBarImageColor3 = Ui.colors.Accent
	scroll.Parent = overlay
	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.FillDirection = Enum.FillDirection.Horizontal
	gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	gridLayout.CellPadding = UDim2.fromOffset(P.InvCellGap, P.InvCellGap)
	gridLayout.Parent = scroll
	-- Room for the selection stroke on every side and for the scroll bar on the right.
	local gridPad = Instance.new("UIPadding")
	gridPad.PaddingTop = UDim.new(0, P.JournalSelectedStroke)
	gridPad.PaddingBottom = UDim.new(0, P.JournalSelectedStroke)
	gridPad.PaddingLeft = UDim.new(0, P.JournalSelectedStroke)
	gridPad.PaddingRight = UDim.new(0, P.JournalSelectedStroke + P.ScrollBarThickness)
	gridPad.Parent = scroll

	local empty = Ui.label({
		Name = "Empty",
		Text = opts.EmptyText,
		TextColor3 = P.SubText,
		Visible = false,
		Parent = overlay,
	})
	Ui.hintText(empty)

	-- Side panel.
	local side = Ui.frame({ Name = "Side", Parent = overlay })
	Ui.corner(side)
	Ui.stroke(side, P.SubText, P.SlotStroke)
	local sideIcon = plainFrame("Icon", side)
	local sideName = Ui.label({
		Name = "Name",
		Text = "",
		Parent = side,
	})
	local linesList = Instance.new("ScrollingFrame")
	linesList.Name = "Lines"
	linesList.BackgroundTransparency = 1
	linesList.BorderSizePixel = 0
	linesList.CanvasSize = UDim2.new()
	linesList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	linesList.ScrollingDirection = Enum.ScrollingDirection.Y
	linesList.ScrollBarThickness = P.ScrollBarThickness
	linesList.ScrollBarImageColor3 = Ui.colors.Accent
	linesList.Parent = side
	local linesLayout = Instance.new("UIListLayout")
	linesLayout.SortOrder = Enum.SortOrder.LayoutOrder
	linesLayout.Padding = UDim.new(0, P.ListPadding)
	linesLayout.Parent = linesList
	local linesPad = Instance.new("UIPadding")
	linesPad.PaddingRight = UDim.new(0, P.ScrollBarThickness)
	linesPad.Parent = linesList
	local extraFrame = plainFrame("Extra", linesList)
	extraFrame.Size = UDim2.fromScale(1, 0)
	extraFrame.AutomaticSize = Enum.AutomaticSize.Y
	extraFrame.Visible = false
	local extraDrawn: string? = nil
	local actionsFrame = plainFrame("Actions", side)
	local actionsLayout = Instance.new("UIListLayout")
	actionsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	actionsLayout.Padding = UDim.new(0, P.ListPadding)
	actionsLayout.Parent = actionsFrame

	local cells: { [string]: ItemCell } = {}
	local items: { Item } = {}
	local byId: { [string]: Item } = {}
	local selectedId: string? = opts.SelectedId
	local sideIconId: string? = nil
	local lineLabels: { TextLabel } = {}
	local actionButtons: { TextButton } = {}
	local actionData: { Action } = {}
	local actionConns: { RBXScriptConnection } = {}

	-- Disconnects a per-widget connection and drops it from `conns`, so widgets
	-- removed while the overlay stays open do not leave connections behind.
	local function release(conn: RBXScriptConnection?)
		if conn == nil then
			return
		end
		conn:Disconnect()
		local at = table.find(conns, conn)
		if at ~= nil then
			table.remove(conns, at)
		end
	end

	-- Last measured side-panel box (UI units), set by relayout(); layoutSide() reuses it after a re-render.
	local sideW, sideH, stacked = 0, 0, false

	local function layoutSide()
		local pad = P.Pad
		local gap = P.ListPadding
		local iw = math.max(0, sideW - pad * 2)
		local ih = math.max(0, sideH - pad * 2)
		local bh = buttonHeight()
		local count = 0
		for _, button in actionButtons do
			button.Size = UDim2.new(1, 0, 0, bh)
			if button.Visible then
				count += 1
			end
		end
		local actH = if count > 0 then count * bh + (count - 1) * gap else 0
		if not stacked then
			local iconS = math.min(iw, ih * P.InvSideIconFrac)
			sideIcon.Position = UDim2.fromOffset(pad + (iw - iconS) / 2, pad)
			sideIcon.Size = UDim2.fromOffset(iconS, iconS)
			local nameY = pad + iconS + gap
			sideName.Position = UDim2.fromOffset(pad, nameY)
			sideName.Size = UDim2.fromOffset(iw, P.InvNameHeight)
			local actY = sideH - pad - actH
			actionsFrame.Position = UDim2.fromOffset(pad, actY)
			actionsFrame.Size = UDim2.fromOffset(iw, actH)
			local linesY = nameY + P.InvNameHeight + gap
			linesList.Position = UDim2.fromOffset(pad, linesY)
			linesList.Size = UDim2.fromOffset(iw, math.max(0, actY - gap - linesY))
		else
			local iconS = math.min(ih, iw * P.InvStackIconFrac)
			sideIcon.Position = UDim2.fromOffset(pad, pad)
			sideIcon.Size = UDim2.fromOffset(iconS, iconS)
			local actW = if count > 0 then math.max(P.InvActionWidth, P.ButtonMin.X) else 0
			actionsFrame.Position = UDim2.fromOffset(sideW - pad - actW, pad)
			actionsFrame.Size = UDim2.fromOffset(actW, actH)
			local midX = pad + iconS + gap
			local midW = math.max(0, iw - iconS - gap - (if actW > 0 then actW + gap else 0))
			sideName.Position = UDim2.fromOffset(midX, pad)
			sideName.Size = UDim2.fromOffset(midW, P.InvNameHeight)
			linesList.Position = UDim2.fromOffset(midX, pad + P.InvNameHeight + gap)
			linesList.Size = UDim2.fromOffset(midW, math.max(0, ih - P.InvNameHeight - gap))
		end
	end

	local function relayout()
		if closed then
			return
		end
		local pxPerUnit = probe.AbsoluteSize.X / P.InvCell.X
		if pxPerUnit <= 0 then
			return
		end
		local w = overlay.AbsoluteSize.X / pxPerUnit
		local h = overlay.AbsoluteSize.Y / pxPerUnit
		local pad = P.Pad
		local headerH = math.max(P.InvHeaderHeight, buttonHeight())
		header.Position = UDim2.fromOffset(pad, pad)
		header.Size = UDim2.new(1, -pad * 2, 0, headerH)
		local backW = math.max(P.InvBackWidth, P.ButtonMin.X)
		back.Size = UDim2.fromOffset(backW, headerH)
		title.Position = UDim2.fromOffset(backW + pad, 0)
		title.Size = UDim2.new(1 - P.InvSortFrac, -(backW + pad * 2), 1, 0)

		local top = pad + headerH + pad
		local cw = math.max(0, w - pad * 2)
		local ch = math.max(0, h - top - pad)
		stacked = w < P.InvStackBelow
		local gridX: number, gridY: number, gridW: number, gridH: number
		if not stacked then
			sideW = math.clamp(P.InvSideFrac * w, P.InvSideMin, P.InvSideMax)
			sideH = ch
			gridX, gridY, gridW, gridH = pad, top, math.max(0, cw - sideW - pad), ch
			side.Position = UDim2.fromOffset(gridX + gridW + pad, top)
		else
			sideW = cw
			sideH = ch * P.InvSideHeightFrac
			gridX, gridY, gridW, gridH = pad, top, cw, math.max(0, ch - sideH - pad)
			side.Position = UDim2.fromOffset(pad, top + gridH + pad)
		end
		side.Size = UDim2.fromOffset(sideW, sideH)
		scroll.Position = UDim2.fromOffset(gridX, gridY)
		scroll.Size = UDim2.fromOffset(gridW, gridH)
		empty.Position = scroll.Position
		empty.Size = scroll.Size

		-- Columns that fill the width: as many base cells as fit, then widen them to share the rest.
		local base = cellBase()
		local gap = P.InvCellGap
		local avail = gridW - P.JournalSelectedStroke * 2 - P.ScrollBarThickness
		local cols = math.max(1, math.floor((avail + gap) / (base.X + gap)))
		local cellW = math.max(1, math.floor((avail - gap * (cols - 1)) / cols))
		local cellH = math.floor(base.Y * cellW / base.X)
		gridLayout.CellSize = UDim2.fromOffset(cellW, cellH)

		layoutSide()
	end

	local function paintSelection()
		for id, cell in cells do
			local selected = id == selectedId
			cell.stroke.Color = if selected then Ui.colors.Accent else P.SubText
			cell.stroke.Thickness = if selected then P.JournalSelectedStroke else P.SlotStroke
		end
	end

	local function renderSide()
		local item = if selectedId ~= nil then byId[selectedId] else nil
		if item == nil then
			sideIconId = nil
			ItemIcon.clear(sideIcon)
			sideName.Text = ""
		else
			local iconId = item.Id .. ICON_KEY_SEP .. item.IconKey
			if sideIconId ~= iconId then
				sideIconId = iconId
				ItemIcon.clear(sideIcon)
				item.DrawIcon(sideIcon)
			end
			sideName.Text = item.Name
			sideName.TextColor3 = item.NameColor or Ui.colors.Text
		end

		local lines: { Line } = if item then item.Lines else {}
		for i, line in lines do
			local label = lineLabels[i]
			if label == nil then
				label = Ui.label({
					Name = "Line",
					Size = UDim2.new(1, 0, 0, P.InvLineHeight),
					TextXAlignment = Enum.TextXAlignment.Left,
					LayoutOrder = i,
					Parent = linesList,
				})
				Ui.hintText(label)
				lineLabels[i] = label
			end
			label.Text = line.Text
			label.TextColor3 = line.Color or P.SubText
		end
		for i = #lineLabels, #lines + 1, -1 do
			lineLabels[i]:Destroy()
			lineLabels[i] = nil
		end

		local extra = if item then item.Extra else nil
		local extraId = if item and extra then item.Id .. ICON_KEY_SEP .. (item.ExtraKey or "") else nil
		extraFrame.LayoutOrder = #lines + 1
		extraFrame.Visible = extra ~= nil
		if extraId ~= extraDrawn then
			extraDrawn = extraId
			extraFrame:ClearAllChildren()
			if extra then
				extra(extraFrame)
			end
		end

		local actions: { Action } = if item then item.Actions else {}
		for i, action in actions do
			local button = actionButtons[i]
			if button == nil then
				local index = i
				local made = Ui.button({
					Name = "Action",
					Text = "",
					Selectable = true,
					LayoutOrder = i,
					Parent = actionsFrame,
				})
				Ui.corner(made)
				local actionConn = made.Activated:Connect(function()
					local data = actionData[index]
					if data == nil then
						return
					end
					if data.Kind == KIND_DISABLED then
						Sound.play("ui_error")
						return
					end
					Sound.play("ui_click")
					Ui.pop(made)
					local fn = data.OnPress
					if fn then
						fn()
					end
				end)
				table.insert(conns, actionConn)
				actionConns[i] = actionConn
				actionButtons[i] = made
				button = made
			end
			local b = button :: TextButton
			b.Text = action.Text
			b.Visible = true
			paintAction(b, action.Kind)
			actionData[i] = action
		end
		for i = #actionButtons, #actions + 1, -1 do
			release(actionConns[i])
			actionConns[i] = nil
			actionButtons[i]:Destroy()
			actionButtons[i] = nil
			actionData[i] = nil
		end
		layoutSide()
	end

	local function selectItem(id: string)
		if selectedId == id then
			return
		end
		selectedId = id
		paintSelection()
		renderSide()
	end

	local function makeCell(id: string): ItemCell
		local button = Ui.button({
			Name = id,
			Text = "",
			BackgroundColor3 = Ui.colors.Panel,
			BackgroundTransparency = 0,
			Selectable = true,
			Parent = scroll,
		})
		Ui.corner(button)
		local stroke = Ui.stroke(button, P.SubText, P.SlotStroke)
		local inset = Instance.new("UIPadding")
		inset.PaddingTop = UDim.new(0, P.JournalCellInset)
		inset.PaddingBottom = UDim.new(0, P.JournalCellInset)
		inset.PaddingLeft = UDim.new(0, P.JournalCellInset)
		inset.PaddingRight = UDim.new(0, P.JournalCellInset)
		inset.Parent = button

		local iconArea = plainFrame("IconArea", button)
		iconArea.Size = UDim2.fromScale(1, P.InvIconFrac)
		local icon = plainFrame("Icon", iconArea)
		icon.Size = UDim2.fromScale(1, 1)
		local top = button.ZIndex + P.SlotZIndexBoost
		local shade = Ui.frame({
			Name = "Shade",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = P.InvDim,
			BackgroundTransparency = P.InvDimCellAlpha,
			ZIndex = top,
			Visible = false,
			Parent = iconArea,
		})
		Ui.corner(shade)
		-- Same square as the ItemIcon tile (ItemIcon makeTile), so the dim covers exactly the icon.
		local shadeAspect = Instance.new("UIAspectRatioConstraint")
		shadeAspect.AspectRatio = 1
		shadeAspect.AspectType = Enum.AspectType.FitWithinMaxSize
		shadeAspect.Parent = shade
		local name = Ui.label({
			Name = "Name",
			Text = "",
			Position = UDim2.fromScale(0, P.InvIconFrac),
			Size = UDim2.fromScale(1, 1 - P.InvIconFrac),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = button,
		})
		local badge = SlotGrid.badge(button, top)

		local conn = button.Activated:Connect(function()
			Sound.play("ui_click")
			Ui.pop(button)
			selectItem(id)
		end)
		table.insert(conns, conn)
		return {
			conn = conn,
			button = button,
			stroke = stroke,
			icon = icon,
			shade = shade,
			name = name,
			badge = badge,
			iconKey = nil,
		}
	end

	local function setItems(newItems: { Item })
		if closed then
			return
		end
		local kept: { Item } = {}
		local seen: { [string]: Item } = {}
		for _, item in newItems do
			if seen[item.Id] ~= nil then
				warn(`[Inventory] duplicate item Id {item.Id} ignored`)
			else
				seen[item.Id] = item
				table.insert(kept, item)
			end
		end
		items = kept
		byId = seen

		for id, cell in cells do
			if seen[id] == nil then
				release(cell.conn)
				cell.button:Destroy()
				cells[id] = nil
			end
		end
		for order, item in items do
			local cell = cells[item.Id]
			if cell == nil then
				cell = makeCell(item.Id)
				cells[item.Id] = cell
			end
			local c = cell :: ItemCell
			c.button.LayoutOrder = order
			local dim = item.Dim == true
			c.name.Text = item.Name
			c.name.TextColor3 = if dim then P.Disabled else (item.NameColor or Ui.colors.Text)
			c.shade.Visible = dim
			local badgeText = item.Badge
			c.badge.Text = badgeText or ""
			c.badge.TextColor3 = item.BadgeColor or Ui.colors.Text
			c.badge.Visible = badgeText ~= nil and badgeText ~= ""
			if c.iconKey ~= item.IconKey then
				c.iconKey = item.IconKey
				ItemIcon.clear(c.icon)
				item.DrawIcon(c.icon)
			end
		end

		local current = selectedId
		if current == nil or seen[current] == nil then
			local first = items[1]
			selectedId = if first then first.Id else nil
		end
		empty.Visible = #items == 0
		side.Visible = #items > 0
		paintSelection()
		renderSide()
	end

	local handle: Handle

	local function close()
		if closed then
			return
		end
		closed = true
		for _, conn in conns do
			conn:Disconnect()
		end
		table.clear(conns)
		for _, unhook in unhooks do
			unhook()
		end
		table.clear(unhooks)
		if openByPanel[panel] == handle then
			openByPanel[panel] = nil
		end
		local focused = GuiService.SelectedObject
		if focused ~= nil and focused:IsDescendantOf(overlay) then
			GuiService.SelectedObject = nil
		end
		if overlay.Parent ~= nil then
			overlay:Destroy()
		end
	end

	handle = {
		Frame = overlay,
		setItems = setItems,
		close = close,
		isOpen = function(): boolean
			return not closed
		end,
	}
	openByPanel[panel] = handle

	table.insert(conns, back.Activated:Connect(close))
	table.insert(
		conns,
		panel.Gui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not panel.Gui.Enabled then
				close()
			end
		end)
	)
	table.insert(conns, overlay.Destroying:Connect(close))
	table.insert(conns, overlay:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout))
	table.insert(conns, probe:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout))
	table.insert(unhooks, panel.onTab(function()
		close()
	end))
	table.insert(unhooks, Responsive.onChanged(relayout))

	overlay.Parent = panel.Frame
	relayout()
	-- Nothing to show until the caller's first setItems (which also applies opts.SelectedId).
	empty.Visible = true
	side.Visible = false
	-- A gamepad user keeps a selection inside the window (the panel's own buttons are covered).
	if GuiService.SelectedObject ~= nil then
		GuiService.SelectedObject = back
	end
	return handle
end

return Inventory
