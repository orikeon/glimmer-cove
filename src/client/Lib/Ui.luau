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

function Ui.pop(inst: GuiObject)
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

-- Side menu (shared by RebirthUi, LogUi, DailyUi) ------------------------------------------

local SIDE = Config.SideMenu
local SIDE_SCREEN = "SideMenu"
local OPEN_ATTR = "OpenPanel"
local rowHookRegistered = false

local function sideButtonSize(): Vector2
	return if Responsive.isTouch() then Config.Responsive.SideButtonTouch else SIDE.ButtonSize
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

-- Lays the side row out for the current input mode. The ScreenGui applies the device safe area
-- (Responsive.attach), and sideRowLeft() keeps the stroke and pop overhang inside it too.
-- Re-applied on viewport changes so a desktop/touch switch never leaves a stale layout.
local function applySideRowLayout(frame: Frame, layout: UIListLayout)
	if Responsive.isTouch() then
		frame.AnchorPoint = Vector2.new(0, 0)
		frame.Position = UDim2.fromOffset(sideRowLeft(), Responsive.sideRowTop())
		frame.Size = UDim2.fromOffset(0, Config.Responsive.SideButtonTouch.Y)
		frame.AutomaticSize = Enum.AutomaticSize.X
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.VerticalAlignment = Enum.VerticalAlignment.Top
		layout.Padding = UDim.new(0, Config.Responsive.SideRowSpacingTouch)
	else
		frame.AnchorPoint = Vector2.new(0, 0.5)
		frame.Position = UDim2.new(0, sideRowLeft(), 0.5, 0)
		frame.Size = UDim2.fromOffset(sideButtonSize().X, 0)
		frame.AutomaticSize = Enum.AutomaticSize.Y
		layout.FillDirection = Enum.FillDirection.Vertical
		layout.Padding = UDim.new(0, SIDE.Gap)
	end
end

function Ui.sideButton(name: string, text: string, order: number): TextButton
	local screen = sideScreen()
	local buttons = screen:FindFirstChild("Buttons")
	if buttons == nil or not buttons:IsA("Frame") then
		local frame = Instance.new("Frame")
		frame.Name = "Buttons"
		frame.BackgroundTransparency = 1
		frame.BorderSizePixel = 0
		local layout = Instance.new("UIListLayout")
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = frame
		applySideRowLayout(frame, layout)
		frame.Parent = screen
		Responsive.track(frame)
		if not rowHookRegistered then
			rowHookRegistered = true
			Responsive.onChanged(function()
				local current = sideScreen():FindFirstChild("Buttons")
				if current ~= nil and current:IsA("Frame") then
					local currentLayout = current:FindFirstChildOfClass("UIListLayout")
					if currentLayout ~= nil then
						applySideRowLayout(current, currentLayout)
					end
				end
			end)
		end
		buttons = frame
	end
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
	button.Parent = buttons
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
	return badge
end

function Ui.setOpenPanel(name: string?)
	local screen = sideScreen()
	if type(name) == "string" and name ~= "" and name ~= screen:GetAttribute(OPEN_ATTR) then
		Sound.play("ui_panel_open")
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
