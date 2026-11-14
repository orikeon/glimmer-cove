--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Responsive = require(script.Parent:WaitForChild("Responsive"))
local Sound = require(script.Parent:WaitForChild("Sound"))

local POP_TIME = Config.Ui.PopTime
local POP_SCALE = Config.Ui.PopScale
local MAX_TEXT_SIZE = Config.Ui.MaxTextSize
local MIN_TEXT_SIZE = Config.Ui.MinTextSize

export type Props = { [string]: any }

local Ui = {}

Ui.colors = {
	Panel = Config.Ui.Panel,
	PanelTransparency = Config.Ui.PanelTransparency,
	Accent = Config.Ui.Accent,
	Good = Config.Ui.Good,
	Bad = Config.Ui.Bad,
	Text = Config.Ui.Text,
}

local function apply(inst: Instance, props: Props?)
	if props then
		for key, value in props do
			(inst :: any)[key] = value
		end
	end
end

-- fullscreen = true for edge-to-edge effects (vignettes, flashes) that must ignore safe-area insets.
function Ui.screen(name: string, fullscreen: boolean?): ScreenGui
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local existing = playerGui:FindFirstChild(name)
	if existing and existing:IsA("ScreenGui") then
		return existing
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	Responsive.attach(gui, fullscreen)
	gui.Parent = playerGui
	return gui
end

-- Caps a panel to its design size, keeps its aspect ratio, and never lets it exceed the viewport.
function Ui.fitPanel(panel: GuiObject, designSize: Vector2)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = designSize.X / designSize.Y
	aspect.DominantAxis = Enum.DominantAxis.Width
	aspect.Parent = panel
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = designSize
	limit.Parent = panel
end

-- Wrapping, readable hint text: TextScaled + wrap, never smaller than the configured minimum.
function Ui.hintText(label: TextLabel)
	label.TextScaled = true
	label.TextWrapped = true
	local constraint = label:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint == nil then
		constraint = Instance.new("UITextSizeConstraint")
		constraint.Parent = label
	end
	local c = constraint :: UITextSizeConstraint
	c.MaxTextSize = MAX_TEXT_SIZE
	c.MinTextSize = Config.Responsive.HintMinTextSize
end

function Ui.corner(parent: Instance, radius: number?): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius or Config.Ui.CornerRadius)
	corner.Parent = parent
	return corner
end

function Ui.stroke(parent: Instance, color: Color3?, thickness: number?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = color or Ui.colors.Accent
	stroke.Thickness = thickness or Config.Ui.StrokeThickness
	-- Border mode on a transparent text element draws a black rectangle around the whole label
	-- (arrow marker, STORM distance...); those need Contextual, i.e. an outline on the glyphs only.
	local transparentText = (parent:IsA("TextLabel") or parent:IsA("TextButton")) and parent.BackgroundTransparency >= 1
	stroke.ApplyStrokeMode = if transparentText then Enum.ApplyStrokeMode.Contextual else Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

-- Props: any Frame property, plus Parent.
function Ui.frame(props: Props?): Frame
	local frame = Instance.new("Frame")
	frame.BackgroundColor3 = Ui.colors.Panel
	frame.BackgroundTransparency = Ui.colors.PanelTransparency
	frame.BorderSizePixel = 0
	apply(frame, props)
	return frame
end

local function styleText(inst: TextLabel | TextButton)
	inst.Font = Config.Ui.Font
	inst.TextColor3 = Ui.colors.Text
	inst.TextScaled = true
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = MAX_TEXT_SIZE
	constraint.MinTextSize = MIN_TEXT_SIZE
	constraint.Parent = inst
end

function Ui.label(props: Props?): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	styleText(label)
	apply(label, props)
	return label
end

function Ui.button(props: Props?): TextButton
	local button = Instance.new("TextButton")
	button.BackgroundColor3 = Ui.colors.Accent
	button.BorderSizePixel = 0
	button.AutoButtonColor = true
	button.TextColor3 = Ui.colors.Text
	styleText(button)
	apply(button, props)
	return button
end

function Ui.tween(inst: Instance, time: number, props: { [string]: any }, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): Tween
	local info = TweenInfo.new(time, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out)
	local tween = TweenService:Create(inst, info, props)
	tween:Play()
	return tween
end

-- Set by the side-menu section below (a side tab hidden in the closed phone drawer redirects to the handle).
local attentionRedirect: ((GuiObject) -> GuiObject)? = nil

function Ui.pop(target: GuiObject)
	local redirect = attentionRedirect
	local inst = if redirect then redirect(target) else target
	local scale = inst:FindFirstChildOfClass("UIScale")
	if scale == nil then
		scale = Instance.new("UIScale")
		scale.Parent = inst
	end
	local uiScale = scale :: UIScale
	uiScale.Scale = 1
	local half = POP_TIME / 2
	local up = Ui.tween(uiScale, half, { Scale = POP_SCALE }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	up.Completed:Once(function()
		Ui.tween(uiScale, half, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end)
end

-- Side menu (side tabs) ----------------------------------------------------------------------
-- Desktop: a vertical column of buttons centred on the left edge (unchanged).
-- Touch/phone layout (Responsive.isTouch): a pull-out drawer. A small arrow handle sits on the left edge
-- under the tide card; pressing it slides out a vertical strip (ScrollingFrame) holding every tab in
-- SideOrder, in rows of Config.SideMenu.DrawerColumns (T57, UIGridLayout). The strip stops above the
-- thumbstick zone and scrolls when the tabs do not fit. Choosing a tab,
-- opening any panel or pressing the handle again closes it. The tab container is always
-- PlayerGui.SideMenu.Buttons (Frame on desktop, ScrollingFrame on touch), so lookups by path keep working.

local SIDE = Config.SideMenu
local DRAWER = Config.Responsive.Drawer
local SIDE_SCREEN = "SideMenu"
local BUTTONS = "Buttons"
local HANDLE = "DrawerHandle"
local SUMMARY = "SummaryBadge"
local OPEN_ATTR = "OpenPanel"
local PHONE_ATTR = "PhoneLayout"

local sideHookRegistered = false
local drawerOpen = false
local drawerGen = 0
local sideButtons: { [GuiObject]: boolean } = {}
local sideBadges: { [TextLabel]: boolean } = {}
local handleButton: TextButton? = nil
local summaryBadge: TextLabel? = nil

-- T56: on the phone layout every drawer size (buttons, gaps, padding, handle, corners, text) is multiplied by
-- Responsive.buttonScale() (Config.Responsive.PhoneButtonScale); it is 1 on desktop, so desktop is unchanged.
-- NOTE: the task lists Panel.luau for the drawer, but the T55 drawer is built here (Panel only calls
-- Ui.sideButton / Ui.closeSideDrawer), so the scaling lives here.
local function drawerScale(): number
	return Responsive.buttonScale()
end

local function sideButtonSize(): Vector2
	return if Responsive.isTouch() then DRAWER.ButtonSize * drawerScale() else SIDE.ButtonSize
end

local function sideCornerRadius(): number
	return Config.Ui.CornerRadius * drawerScale()
end

local function sideScreen(): ScreenGui
	local screen = Ui.screen(SIDE_SCREEN)
	screen.DisplayOrder = SIDE.DisplayOrder
	return screen
end

-- Left offset of the side row. Side buttons draw outside their own rect in two ways: the Border
-- UIStroke (Config.Ui.StrokeThickness px outside) and Ui.pop, which scales a button up to POP_SCALE
-- around its centre (half the extra width spills left). Without this both ate most of the SIDE.X
-- margin, so a popped button touched or crossed the left screen edge. Reserve both, then add SIDE.X.
local function sideRowLeft(): number
	local popOverhang = math.ceil(sideButtonSize().X * (POP_SCALE - 1) / 2)
	return SIDE.X + Config.Ui.StrokeThickness + popOverhang
end

-- T57: the phone drawer lists the tabs in rows of SIDE.DrawerColumns (UIGridLayout).
-- NOTE: the task lists Panel.luau, but the drawer is built here (see the T56 note above), so the grid lives here.
local function drawerColumns(): number
	return math.max(1, math.floor(SIDE.DrawerColumns))
end

local function stripWidth(): number
	local cols = drawerColumns()
	local inner = cols * DRAWER.ButtonSize.X + (cols - 1) * DRAWER.ButtonGap
	return (DRAWER.TrailPad * 2 + inner) * drawerScale() + Config.Panel.ScrollBarThickness
end

local function sideCount(container: Instance): number
	local n = 0
	for button in sideButtons do
		if button.Parent == container then
			n += 1
		end
	end
	return n
end

local function contentHeight(count: number): number
	local k = drawerScale()
	if count <= 0 then
		return DRAWER.TrailPad * 2 * k
	end
	local rows = math.ceil(count / drawerColumns())
	return (DRAWER.TrailPad * 2 + rows * DRAWER.ButtonSize.Y + (rows - 1) * DRAWER.ButtonGap) * k
end

-- Phone grid cell = the scaled drawer button, gaps both ways = the scaled ButtonGap.
local function styleGrid(grid: UIGridLayout)
	local k = drawerScale()
	local cell = DRAWER.ButtonSize * k
	local gap = DRAWER.ButtonGap * k
	grid.CellSize = UDim2.fromOffset(cell.X, cell.Y)
	grid.CellPadding = UDim2.fromOffset(gap, gap)
	grid.FillDirectionMaxCells = drawerColumns()
end

local function currentContainer(screen: ScreenGui): GuiObject?
	local existing = screen:FindFirstChild(BUTTONS)
	return if existing and existing:IsA("GuiObject") then existing else nil
end

local function makeContainer(phone: boolean): GuiObject
	local container: GuiObject
	local layout: UIGridStyleLayout
	if phone then
		-- T57: rows of DrawerColumns, filled left to right then top to bottom in LayoutOrder (SideOrder).
		local grid = Instance.new("UIGridLayout")
		grid.FillDirection = Enum.FillDirection.Horizontal
		grid.StartCorner = Enum.StartCorner.TopLeft
		grid.HorizontalAlignment = Enum.HorizontalAlignment.Left
		grid.VerticalAlignment = Enum.VerticalAlignment.Top
		styleGrid(grid)
		layout = grid
	else
		local list = Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Vertical
		layout = list
	end
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	if phone then
		local strip = Instance.new("ScrollingFrame")
		strip.BackgroundColor3 = Ui.colors.Panel
		strip.BackgroundTransparency = Ui.colors.PanelTransparency
		strip.ScrollingDirection = Enum.ScrollingDirection.Y
		strip.ScrollBarThickness = Config.Panel.ScrollBarThickness
		strip.ScrollBarImageColor3 = Ui.colors.Accent
		strip.CanvasSize = UDim2.new()
		strip.Visible = false
		-- The phone container only exists on the phone layout, so drawerScale() is the phone factor here.
		local k = drawerScale()
		local pad = DRAWER.TrailPad * k
		Ui.corner(strip, sideCornerRadius())
		local padding = Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, pad)
		padding.PaddingTop = UDim.new(0, pad)
		padding.PaddingBottom = UDim.new(0, pad)
		padding.PaddingRight = UDim.new(0, pad + Config.Panel.ScrollBarThickness)
		padding.Parent = strip
		container = strip
	else
		local frame = Instance.new("Frame")
		frame.BackgroundTransparency = 1
		container = frame
	end
	container.Name = BUTTONS
	container.BorderSizePixel = 0
	container:SetAttribute(PHONE_ATTR, phone)
	layout.Parent = container
	return container
end

-- Returns the tab container for the current layout, swapping Frame <-> ScrollingFrame on a mode change
-- (buttons and their badges move along).
local function ensureContainer(screen: ScreenGui): GuiObject
	local phone = Responsive.isTouch()
	local existing = currentContainer(screen)
	if existing and existing:GetAttribute(PHONE_ATTR) == phone then
		return existing
	end
	local container = makeContainer(phone)
	if existing then
		for button in sideButtons do
			if button.Parent == existing then
				button.Parent = container
			end
		end
		existing:Destroy()
	end
	container.Parent = screen
	Responsive.track(container)
	return container
end

local function summaryTotal(): number
	local total = 0
	for badge in sideBadges do
		local button = badge.Parent
		if badge.Visible and button ~= nil and button:IsA("GuiObject") and sideButtons[button] then
			total += tonumber(badge.Text) or 1
		end
	end
	return total
end

local function refreshSummary()
	local badge = summaryBadge
	if badge == nil then
		return
	end
	local total = summaryTotal()
	badge.Text = tostring(total)
	badge.Visible = Responsive.isTouch() and not drawerOpen and total > 0
end

local function styleSideButton(button: GuiObject, phone: boolean)
	local size = sideButtonSize()
	button.Size = UDim2.fromOffset(size.X, size.Y)
	local aspect = button:FindFirstChildOfClass("UIAspectRatioConstraint")
	if aspect then
		aspect.AspectRatio = size.X / size.Y
	end
	local corner = button:FindFirstChildOfClass("UICorner")
	if corner then
		corner.CornerRadius = UDim.new(0, sideCornerRadius())
	end
	if button:IsA("TextButton") then
		-- Phone drawer: fixed, readable text size from Config; desktop keeps the scaled text.
		button.TextScaled = not phone
		if phone then
			button.TextSize = DRAWER.TextSize * drawerScale()
		end
	end
end

-- Places the handle and strip for the current open state; `animate` tweens the slide.
local function placeDrawer(screen: ScreenGui, container: GuiObject, animate: boolean)
	local handle = handleButton
	if handle == nil then
		return
	end
	drawerGen += 1
	local gen = drawerGen
	local top = Responsive.drawerTop()
	local width = stripWidth()
	local count = sideCount(container)
	local content = contentHeight(count)
	local room = Responsive.drawerBottomLimit(screen) - top
	local k = drawerScale()
	local handleSize = DRAWER.HandleSize * k
	local height = math.max(handleSize.Y, math.min(room, content))
	local stroke = Config.Ui.StrokeThickness

	container.Size = UDim2.fromOffset(width, height)
	if container:IsA("ScrollingFrame") then
		container.CanvasSize = UDim2.fromOffset(0, content)
	end
	local grid = container:FindFirstChildOfClass("UIGridLayout")
	if grid then
		styleGrid(grid)
	end
	handle.Size = UDim2.fromOffset(handleSize.X, handleSize.Y)
	handle.TextSize = DRAWER.HandleTextSize * k
	local handleCorner = handle:FindFirstChildOfClass("UICorner")
	if handleCorner then
		handleCorner.CornerRadius = UDim.new(0, sideCornerRadius())
	end
	handle.Text = if drawerOpen then DRAWER.ArrowOpen else DRAWER.ArrowClosed

	local stripPos = if drawerOpen then UDim2.fromOffset(0, top) else UDim2.fromOffset(-(width + stroke), top)
	local handlePos = if drawerOpen then UDim2.fromOffset(width + stroke, top) else UDim2.fromOffset(stroke, top)
	if drawerOpen then
		container.Visible = true
	end
	if animate then
		Ui.tween(handle, DRAWER.TweenTime, { Position = handlePos })
		local slide = Ui.tween(container, DRAWER.TweenTime, { Position = stripPos })
		slide.Completed:Once(function()
			if gen == drawerGen and not drawerOpen then
				container.Visible = false
			end
		end)
	else
		handle.Position = handlePos
		container.Position = stripPos
		container.Visible = drawerOpen
	end
	refreshSummary()
end

local function setDrawer(open: boolean, animate: boolean)
	local screen = sideScreen()
	local container = currentContainer(screen)
	if not Responsive.isTouch() or container == nil or not container:IsA("ScrollingFrame") then
		drawerOpen = false
		refreshSummary()
		return
	end
	if open == drawerOpen then
		return
	end
	drawerOpen = open
	placeDrawer(screen, container, animate)
end

local function ensureHandle(screen: ScreenGui): TextButton
	local existing = handleButton
	if existing and existing.Parent == screen then
		return existing
	end
	local handle = Ui.button({
		Name = HANDLE,
		BackgroundColor3 = Ui.colors.Panel,
		BackgroundTransparency = Ui.colors.PanelTransparency,
		Text = DRAWER.ArrowClosed,
		TextScaled = false,
		TextSize = DRAWER.HandleTextSize,
	})
	Ui.corner(handle)
	Ui.stroke(handle, Ui.colors.Accent)
	local badge = Ui.label({
		Name = SUMMARY,
		Size = UDim2.fromOffset(SIDE.BadgeSize, SIDE.BadgeSize),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, DRAWER.SummaryBadgeOffset.X, 0, DRAWER.SummaryBadgeOffset.Y),
		BackgroundTransparency = 0,
		BackgroundColor3 = Ui.colors.Bad,
		Text = "",
		ZIndex = handle.ZIndex + SIDE.BadgeZIndexBoost,
		Visible = false,
	})
	Ui.corner(badge, SIDE.BadgeSize // 2)
	badge.Parent = handle
	handle.Activated:Connect(function()
		Sound.play("ui_click")
		setDrawer(not drawerOpen, true)
	end)
	handle.Parent = screen
	Responsive.track(handle)
	handleButton = handle
	summaryBadge = badge
	return handle
end

-- Lays the side tabs out for the current layout. Re-applied on viewport changes so a desktop/touch
-- switch never leaves a stale layout. The ScreenGui applies the safe area (Responsive.attach).
local function layoutSide()
	local screen = sideScreen()
	local container = ensureContainer(screen)
	local phone = Responsive.isTouch()
	for button in sideButtons do
		if button.Parent == container then
			styleSideButton(button, phone)
		end
	end
	local layout = container:FindFirstChildOfClass("UIListLayout")
	if phone then
		local handle = ensureHandle(screen)
		handle.Visible = true
		container.AnchorPoint = Vector2.new(0, 0)
		container.AutomaticSize = Enum.AutomaticSize.None
		placeDrawer(screen, container, false)
	else
		drawerOpen = false
		local handle = handleButton
		if handle then
			handle.Visible = false
		end
		-- Desktop column (unchanged): centred vertically, sideRowLeft() keeps stroke + pop inside the edge.
		container.AnchorPoint = Vector2.new(0, 0.5)
		container.Position = UDim2.new(0, sideRowLeft(), 0.5, 0)
		container.Size = UDim2.fromOffset(sideButtonSize().X, 0)
		container.AutomaticSize = Enum.AutomaticSize.Y
		if layout then
			layout.FillDirection = Enum.FillDirection.Vertical
			layout.Padding = UDim.new(0, SIDE.Gap)
		end
		refreshSummary()
	end
end

local function hookSide(screen: ScreenGui)
	if sideHookRegistered then
		return
	end
	sideHookRegistered = true
	Responsive.onChanged(layoutSide)
	-- The drawer height depends on where the gui starts (safe area / top bar), known a frame later.
	screen:GetPropertyChangedSignal("AbsolutePosition"):Connect(function()
		task.defer(layoutSide)
	end)
end

function Ui.sideButton(name: string, text: string, order: number): TextButton
	local screen = sideScreen()
	local container = ensureContainer(screen)
	hookSide(screen)
	local button = Ui.button({
		Name = name,
		Size = UDim2.fromOffset(sideButtonSize().X, sideButtonSize().Y),
		BackgroundColor3 = Ui.colors.Panel,
		BackgroundTransparency = Ui.colors.PanelTransparency,
		LayoutOrder = order,
		Text = text,
	})
	local limit = Instance.new("UISizeConstraint")
	-- Cap in UI units (before the screen's UIScale), so it scales with the rest of the panel.
	limit.MaxSize = Config.Responsive.SideButtonMaxUnits
	limit.MinSize = Config.Responsive.SideButtonMinUnits
	limit.Parent = button
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = sideButtonSize().X / sideButtonSize().Y
	aspect.DominantAxis = Enum.DominantAxis.Width
	aspect.Parent = button
	Ui.corner(button)
	Ui.stroke(button, Ui.colors.Accent)
	sideButtons[button] = true
	button.Destroying:Once(function()
		sideButtons[button] = nil
		refreshSummary()
	end)
	button.Parent = container
	layoutSide()
	return button
end

function Ui.badge(button: GuiObject): TextLabel
	local badge = Ui.label({
		Name = "Badge",
		Size = UDim2.fromOffset(SIDE.BadgeSize, SIDE.BadgeSize),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, SIDE.BadgeOffset.X, 0, SIDE.BadgeOffset.Y),
		BackgroundTransparency = 0,
		BackgroundColor3 = Ui.colors.Bad,
		Text = "!",
		ZIndex = button.ZIndex + SIDE.BadgeZIndexBoost,
		Visible = false,
	})
	Ui.corner(badge, SIDE.BadgeSize // 2)
	badge.Parent = button
	if sideButtons[button] then
		-- Feeds the drawer handle's summary badge live from the same badge the tab shows.
		sideBadges[badge] = true
		badge:GetPropertyChangedSignal("Visible"):Connect(refreshSummary)
		badge:GetPropertyChangedSignal("Text"):Connect(refreshSummary)
		badge.Destroying:Once(function()
			sideBadges[badge] = nil
			refreshSummary()
		end)
		refreshSummary()
	end
	return badge
end

-- Drawer API (no-ops on the desktop layout).
function Ui.openSideDrawer()
	setDrawer(true, true)
end

function Ui.closeSideDrawer()
	setDrawer(false, true)
end

function Ui.sideDrawerOpen(): boolean
	return drawerOpen
end

-- Total shown on the drawer handle's summary badge (sum of visible tab badges; "!" counts 1).
function Ui.sideBadgeTotal(): number
	return summaryTotal()
end

-- Where attention effects (Ui.pop) on `inst` should play: a side tab hidden in the closed drawer
-- redirects to the drawer handle; everything else plays on itself.
function Ui.attentionTarget(inst: GuiObject): GuiObject
	local handle = handleButton
	if sideButtons[inst] and handle and handle.Visible and not drawerOpen and Responsive.isTouch() then
		return handle
	end
	return inst
end
attentionRedirect = Ui.attentionTarget

function Ui.setOpenPanel(name: string?)
	local screen = sideScreen()
	if type(name) == "string" and name ~= "" then
		if name ~= screen:GetAttribute(OPEN_ATTR) then
			Sound.play("ui_panel_open")
		end
		-- Opening any panel closes the phone drawer.
		setDrawer(false, true)
	end
	screen:SetAttribute(OPEN_ATTR, name or "")
end

function Ui.onOtherPanelOpened(name: string, callback: () -> ()): RBXScriptConnection
	local screen = sideScreen()
	return screen:GetAttributeChangedSignal(OPEN_ATTR):Connect(function()
		local v = screen:GetAttribute(OPEN_ATTR)
		if type(v) == "string" and v ~= "" and v ~= name then
			callback()
		end
	end)
end

function Ui.openPanelName(): string
	local v = sideScreen():GetAttribute(OPEN_ATTR)
	return if type(v) == "string" then v else ""
end

return Ui
