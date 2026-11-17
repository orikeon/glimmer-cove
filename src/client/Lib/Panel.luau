--!strict
-- Shared panel helper (GDD 9, 12.4): title, close button, optional tab row, one body per tab,
-- scrolling lists, rows and buttons. One panel open at a time via Ui.setOpenPanel.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Ui = require(script.Parent:WaitForChild("Ui"))
local Responsive = require(script.Parent:WaitForChild("Responsive"))
local Sound = require(script.Parent:WaitForChild("Sound"))

local P = Config.Panel
local SIDE = Config.SideMenu
local MAIN_TAB = "Main"
local GUI_SUFFIX = "Panel" -- ScreenGui name = opts.Name .. GUI_SUFFIX

export type PanelOpts = {
	Name: string,
	Title: string,
	Tabs: { string }?,
}

export type PanelObj = {
	Gui: ScreenGui,
	Frame: Frame,
	Tabs: { [string]: Frame },
	open: () -> (),
	close: () -> (),
	toggle: () -> (),
	isOpen: () -> boolean,
	setTab: (name: string) -> (),
	addTab: (name: string) -> Frame,
	onOpen: (fn: () -> ()) -> (),
	-- Returns a disconnect function (T106: the Inventory overlay unhooks itself when it closes).
	onTab: (fn: (name: string) -> ()) -> () -> (),
}

local Panel = {}

local panels: { PanelObj } = {}

-- One PanelEvent per open (the server validates and reports it). Detached: the remote lookup may yield.
local function reportOpen(panelName: string)
	task.spawn(function()
		local ok, err = pcall(function()
			Remotes.event("PanelEvent"):FireServer(panelName)
		end)
		if not ok then
			warn(`[Panel] PanelEvent failed: {tostring(err)}`)
		end
	end)
end

local function tabHeight(): number
	-- Tab buttons fill the row height, so the row is never shorter than ButtonMin.Y.
	local wanted = if Responsive.isTouch() then P.TabHeightTouch else P.TabHeight
	return math.max(wanted, P.ButtonMin.Y)
end

function Panel.rowHeight(): number
	return if Responsive.isTouch() then P.RowHeightTouch else P.RowHeight
end

function Panel.create(opts: PanelOpts): PanelObj
	local name = opts.Name

	local gui = Ui.screen(name .. GUI_SUFFIX)
	gui.DisplayOrder = SIDE.PanelDisplayOrder
	gui.Enabled = false

	local frame = Ui.frame({
		Name = "Frame",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Parent = gui,
	})
	-- T105: fill the free area of the gui (Config.Panel Fill* rule), in UI units. The anchor stays at the
	-- centre so the OpenScale tween grows from the middle of the panel. Both connections live as long as the
	-- panel (panels are created once per session).
	local function layoutFrame()
		local pos, size = Responsive.panelFillRect(gui)
		frame.Size = UDim2.fromOffset(size.X, size.Y)
		frame.Position = UDim2.fromOffset(pos.X + size.X / 2, pos.Y + size.Y / 2)
	end
	layoutFrame()
	Responsive.onChanged(layoutFrame)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutFrame)
	Ui.corner(frame)
	Ui.stroke(frame, Ui.colors.Accent)

	local openScale = Instance.new("UIScale")
	openScale.Name = "OpenScale"
	openScale.Parent = frame

	-- Header: title on the left, close button on the right.
	-- The close button is at least ButtonMin on each axis (touch/gamepad target size).
	local closeW = math.max(P.CloseSize, P.ButtonMin.X)
	local closeH = math.max(P.CloseSize, P.ButtonMin.Y)
	local headerHeight = math.max(SIDE.TitleHeight, closeH)
	Ui.label({
		Name = "Title",
		Text = opts.Title,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(P.Pad, P.Pad + (headerHeight - SIDE.TitleHeight) / 2),
		Size = UDim2.new(1, -(P.Pad * 2 + P.Pad + closeW), 0, SIDE.TitleHeight),
		Parent = frame,
	})

	local closeButton = Ui.button({
		Name = "Close",
		Text = "X",
		BackgroundColor3 = Ui.colors.Bad,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -P.Pad, 0, P.Pad + (headerHeight - closeH) / 2),
		Size = UDim2.fromOffset(closeW, closeH),
		Parent = frame,
	})
	Ui.corner(closeButton)

	local tabs: { [string]: Frame } = {}
	local tabOrder: { string } = {}
	local tabButtons: { [string]: TextButton } = {}
	local tabRow: ScrollingFrame? = nil
	local tabRowHeight = tabHeight() + P.ScrollBarThickness

	-- Zero-height probe of ButtonMin.X UI units: its AbsoluteSize gives the UI-unit -> pixel factor
	-- (screen/open UIScales), so tab widths can be computed in the same units as ButtonMin.
	local probe = Instance.new("Frame")
	probe.Name = "UnitProbe"
	probe.BackgroundTransparency = 1
	probe.BorderSizePixel = 0
	probe.Size = UDim2.fromOffset(P.ButtonMin.X, 0)
	probe.Parent = frame
	local activeTab: string? = nil
	local openCallbacks: { () -> () } = {}
	local tabCallbacks: { (name: string) -> () } = {}

	local function bodyTop(): number
		local top = P.Pad + headerHeight + P.Pad
		if tabRow ~= nil then
			top += tabRowHeight + P.Pad
		end
		return top
	end

	local function layoutBodies()
		local top = bodyTop()
		for _, body in tabs do
			body.Position = UDim2.fromOffset(P.Pad, top)
			body.Size = UDim2.new(1, -P.Pad * 2, 1, -(top + P.Pad))
		end
	end

	local function paintTabButtons()
		for tabName, button in tabButtons do
			local active = tabName == activeTab
			button.BackgroundColor3 = if active then Ui.colors.Accent else Ui.colors.Panel
			button.TextColor3 = if active then P.DarkText else Ui.colors.Text
		end
	end

	local function layoutTabButtons()
		local row = tabRow
		local count = #tabOrder
		if row == nil or count == 0 then
			return
		end
		-- Equal share of the row, never narrower than ButtonMin.X; extra tabs scroll horizontally.
		local probePx = probe.AbsoluteSize.X
		local rowUnits = if probePx > 0 then row.AbsoluteSize.X * P.ButtonMin.X / probePx else 0
		local share = math.floor((rowUnits - P.TabGap * (count - 1)) / count)
		local width = math.max(P.ButtonMin.X, share)
		for i, tabName in tabOrder do
			local button = tabButtons[tabName]
			if button then
				button.Size = UDim2.fromOffset(width, tabHeight())
				button.LayoutOrder = i
			end
		end
	end

	local obj: PanelObj

	local function makeTabButton(tabName: string)
		local row = tabRow
		if row == nil then
			return
		end
		local button = Ui.button({
			Name = tabName,
			Text = tabName,
			Parent = row,
		})
		Ui.corner(button)
		button.Activated:Connect(function()
			Sound.play("ui_click")
			obj.setTab(tabName)
		end)
		tabButtons[tabName] = button
	end

	local function ensureTabRow()
		if tabRow ~= nil then
			return
		end
		local row = Instance.new("ScrollingFrame")
		row.Name = "TabRow"
		row.BackgroundTransparency = 1
		row.BorderSizePixel = 0
		row.Position = UDim2.fromOffset(P.Pad, P.Pad + headerHeight + P.Pad)
		row.Size = UDim2.new(1, -P.Pad * 2, 0, tabRowHeight)
		row.CanvasSize = UDim2.new()
		row.AutomaticCanvasSize = Enum.AutomaticSize.X
		row.ScrollingDirection = Enum.ScrollingDirection.X
		row.ScrollBarThickness = P.ScrollBarThickness
		row.ScrollBarImageColor3 = Ui.colors.Accent
		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0, P.TabGap)
		layout.Parent = row
		row.Parent = frame
		tabRow = row
		row:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutTabButtons)
		probe:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutTabButtons)
		-- Bodies created before the row existed (the untabbed "Main") get a button too.
		for _, existing in tabOrder do
			makeTabButton(existing)
		end
	end

	local function newBody(tabName: string): Frame
		local body = Instance.new("Frame")
		body.Name = tabName
		body.BackgroundTransparency = 1
		body.BorderSizePixel = 0
		body.Visible = false
		body.Parent = frame
		tabs[tabName] = body
		table.insert(tabOrder, tabName)
		return body
	end

	local function setTab(tabName: string)
		if tabs[tabName] == nil or activeTab == tabName then
			return
		end
		activeTab = tabName
		for n, body in tabs do
			body.Visible = n == tabName
		end
		paintTabButtons()
		-- A copy: a callback may unhook itself (onTab's disconnect) while this loop runs.
		for _, fn in table.clone(tabCallbacks) do
			task.spawn(fn, tabName)
		end
	end

	local function addTab(tabName: string): Frame
		local existing = tabs[tabName]
		if existing then
			return existing
		end
		ensureTabRow()
		local body = newBody(tabName)
		makeTabButton(tabName)
		layoutTabButtons()
		layoutBodies()
		if activeTab == nil then
			setTab(tabName)
		else
			paintTabButtons()
		end
		return body
	end

	local function isOpen(): boolean
		return gui.Enabled
	end

	local function open()
		if gui.Enabled then
			return
		end
		gui.Enabled = true
		Ui.setOpenPanel(name)
		openScale.Scale = SIDE.ClosedScale
		Ui.tween(openScale, SIDE.TweenTime, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		for _, fn in openCallbacks do
			task.spawn(fn)
		end
		reportOpen(name)
	end

	local function close()
		if not gui.Enabled then
			return
		end
		gui.Enabled = false
		if Ui.openPanelName() == name then
			Ui.setOpenPanel(nil)
		end
	end

	local function toggle()
		if gui.Enabled then
			close()
		else
			open()
		end
	end

	obj = {
		Gui = gui,
		Frame = frame,
		Tabs = tabs,
		open = open,
		close = close,
		toggle = toggle,
		isOpen = isOpen,
		setTab = setTab,
		addTab = addTab,
		onOpen = function(fn: () -> ())
			table.insert(openCallbacks, fn)
		end,
		onTab = function(fn: (name: string) -> ()): () -> ()
			table.insert(tabCallbacks, fn)
			return function()
				local at = table.find(tabCallbacks, fn)
				if at ~= nil then
					table.remove(tabCallbacks, at)
				end
			end
		end,
	}

	if opts.Tabs ~= nil and #opts.Tabs > 0 then
		for _, tabName in opts.Tabs do
			addTab(tabName)
		end
	else
		newBody(MAIN_TAB)
		layoutBodies()
		setTab(MAIN_TAB)
	end

	closeButton.Activated:Connect(function()
		Sound.play("ui_click")
		close()
	end)
	Ui.onOtherPanelOpened(name, close)

	table.insert(panels, obj)
	return obj
end

function Panel.list(parent: GuiObject): ScrollingFrame
	local list = Instance.new("ScrollingFrame")
	list.Name = "List"
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.Size = UDim2.fromScale(1, 1)
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.ScrollBarThickness = P.ScrollBarThickness
	list.ScrollBarImageColor3 = Ui.colors.Accent
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, P.ListPadding)
	layout.Parent = list
	-- Keep rows clear of the scroll bar.
	local padding = Instance.new("UIPadding")
	padding.PaddingRight = UDim.new(0, P.ScrollBarThickness)
	padding.Parent = list
	list.Parent = parent
	return list
end

function Panel.row(parent: GuiObject, height: number?): Frame
	local row = Ui.frame({
		Name = "Row",
		Size = UDim2.new(1, 0, 0, height or Panel.rowHeight()),
		Parent = parent,
	})
	Ui.corner(row)
	return row
end

function Panel.button(parent: GuiObject, text: string, size: Vector2?): TextButton
	local wanted = size or P.ButtonMin
	local final = Vector2.new(math.max(wanted.X, P.ButtonMin.X), math.max(wanted.Y, P.ButtonMin.Y))
	local button = Ui.button({
		Name = "Button",
		Text = text,
		Size = UDim2.fromOffset(final.X, final.Y),
		Parent = parent,
	})
	Ui.corner(button)
	button.Activated:Connect(function()
		Sound.play("ui_click")
		Ui.pop(button)
	end)
	return button
end

-- Green "Claim" look shared by the Goals and Journal panels.
function Panel.styleClaim(button: TextButton)
	button.Name = "Claim"
	button.BackgroundColor3 = Ui.colors.Good
	button.TextColor3 = P.DarkText
end

-- Bar named "Bar" with a "Fill" (`frac` clamped to [0, 1]) and a centred "Count" label showing `text`.
function Panel.progressBar(parent: GuiObject, frac: number, text: string, fillColor: Color3, position: UDim2, size: UDim2)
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

function Panel.sideButton(name: string, text: string, order: number, panel: PanelObj): TextButton
	local button = Ui.sideButton(name, text, order)
	button.Activated:Connect(function()
		Sound.play("ui_click")
		Ui.pop(button)
		-- Choosing a tab closes the phone drawer (no-op on desktop), whether it opens or closes the panel.
		Ui.closeSideDrawer()
		panel.toggle()
	end)
	return button
end

-- The panel created with opts.Name == name, or nil (Studio dev helpers look panels up by name).
function Panel.find(name: string): PanelObj?
	for _, panel in panels do
		if panel.Gui.Name == name .. GUI_SUFFIX then
			return panel
		end
	end
	return nil
end

function Panel.closeAll()
	for _, panel in panels do
		panel.close()
	end
end

return Panel
