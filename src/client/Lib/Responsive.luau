--!strict
-- Responsive layout helper: per-ScreenGui UIScale driven by the viewport, safe-area insets,
-- and the shared "touch bottom stack" rules (keep thumbstick / jump corners free).
-- All numbers live in Config.Responsive.
--
-- Layout mode (T55): phoneLayout() depends on the viewport and TouchEnabled only, so the Studio device
-- emulator (touch + mouse) and a real phone of the same size get the same layout. isTouch() is kept for
-- compatibility and means "touch/phone LAYOUT" (every existing caller uses it for layout); touchInput()
-- is the raw "touch and no mouse" input check.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local R = Config.Responsive
local HUD = Config.Hud

export type Insets = { left: number, top: number, right: number, bottom: number }
export type Override = {
	Viewport: Vector2,
	Touch: boolean,
	Insets: Insets, -- device safe area, px
	Topbar: Vector2, -- Roblox top-left buttons area (width, height), px
}

local Responsive = {}

local scales: { [UIScale]: boolean } = {}
local attached: { [ScreenGui]: boolean } = {}
local listeners: { [number]: () -> () } = {}
local nextListenerId = 0
local cameraConn: RBXScriptConnection? = nil
local cameraChangedConn: RBXScriptConnection? = nil
local override: Override? = nil

-- Hidden, empty ScreenGuis used to measure the screen origin and the device safe area in the same
-- AbsolutePosition space as every other gui (no assumptions about the top-bar offset quirk).
local fullProbe: ScreenGui? = nil
local safeProbe: ScreenGui? = nil

local function probeGui(name: string, insets: Enum.ScreenInsets): ScreenGui?
	local player = Players.LocalPlayer
	local playerGui = player and player:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return nil
	end
	local existing = playerGui:FindFirstChild(name)
	if existing and existing:IsA("ScreenGui") then
		return existing
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = insets
	gui.Parent = playerGui
	return gui
end

local function probes(): (ScreenGui?, ScreenGui?)
	if fullProbe == nil or fullProbe.Parent == nil then
		fullProbe = probeGui("ResponsiveFullProbe", Enum.ScreenInsets.None)
	end
	if safeProbe == nil or safeProbe.Parent == nil then
		safeProbe = probeGui("ResponsiveSafeProbe", Enum.ScreenInsets.DeviceSafeInsets)
	end
	return fullProbe, safeProbe
end

-- Raw input check: touch screen and no mouse (a real phone/tablet).
function Responsive.touchInput(): boolean
	return UserInputService.TouchEnabled and not UserInputService.MouseEnabled
end

function Responsive.viewport(): Vector2
	local o = override
	if o then
		return o.Viewport
	end
	-- Never yields (callers run during UI setup): before a camera exists this returns RefViewport, and
	-- hookCamera() re-runs every onChanged listener once Workspace.CurrentCamera is set.
	local camera = Workspace.CurrentCamera
	if camera and camera.ViewportSize.X > 1 and camera.ViewportSize.Y > 1 then
		return camera.ViewportSize
	end
	return R.RefViewport
end

-- Touch/phone layout: a touch-capable device with a phone/tablet-sized viewport, mouse or not.
function Responsive.phoneLayout(): boolean
	local o = override
	local touch = if o then o.Touch else UserInputService.TouchEnabled
	if not touch then
		return false
	end
	local vp = Responsive.viewport()
	return math.min(vp.X, vp.Y) <= R.PhoneLayoutMaxShortPx
end

-- Kept for compatibility: means the touch/phone LAYOUT (see header). Use touchInput() for raw input.
function Responsive.isTouch(): boolean
	return Responsive.phoneLayout()
end

-- min(viewport / reference), clamped. Desktop is capped at 1 (MaxScaleDesktop), so windows of
-- 1280x720 or larger keep the original layout and smaller windows shrink the HUD.
function Responsive.scale(): number
	local vp = Responsive.viewport()
	local raw = math.min(vp.X / R.RefViewport.X, vp.Y / R.RefViewport.Y)
	local maxScale = if Responsive.isTouch() then R.MaxScaleTouch else R.MaxScaleDesktop
	return math.clamp(raw, R.MinScale, maxScale)
end

-- Device safe area (notch, home indicator) in viewport px.
function Responsive.safeInsets(): Insets
	local o = override
	if o then
		return o.Insets
	end
	local full, safe = probes()
	if full == nil or safe == nil or full.AbsoluteSize.X <= 0 then
		return { left = 0, top = 0, right = 0, bottom = 0 }
	end
	local fMin, fMax = full.AbsolutePosition, full.AbsolutePosition + full.AbsoluteSize
	local sMin, sMax = safe.AbsolutePosition, safe.AbsolutePosition + safe.AbsoluteSize
	return {
		left = math.max(0, sMin.X - fMin.X),
		top = math.max(0, sMin.Y - fMin.Y),
		right = math.max(0, fMax.X - sMax.X),
		bottom = math.max(0, fMax.Y - sMax.Y),
	}
end

-- Roblox top-left core buttons area (width, height) in viewport px; zero when unknown.
function Responsive.topbarArea(): Vector2
	local o = override
	if o then
		return o.Topbar
	end
	local ok, rect = pcall(function(): Rect
		return (GuiService :: any).TopbarInset
	end)
	if ok and typeof(rect) == "Rect" and rect.Height > 0 then
		return Vector2.new(rect.Min.X, rect.Height)
	end
	return Vector2.zero
end

-- Converts an AbsolutePosition to viewport px (top-left of the physical screen = 0,0).
function Responsive.absToViewport(p: Vector2): Vector2
	local full = probes()
	if full == nil then
		return p
	end
	return p - full.AbsolutePosition
end

-- Top-left of a ScreenGui's content area in viewport px (honours the gui's ScreenInsets).
function Responsive.guiOriginPx(gui: ScreenGui): Vector2
	local o = override
	if o then
		local insets = gui.ScreenInsets
		if insets == Enum.ScreenInsets.None then
			return Vector2.zero
		elseif insets == Enum.ScreenInsets.CoreUISafeInsets then
			return Vector2.new(o.Insets.left, math.max(o.Insets.top, o.Topbar.Y))
		end
		return Vector2.new(o.Insets.left, o.Insets.top)
	end
	return Responsive.absToViewport(gui.AbsolutePosition)
end

-- Size of a ScreenGui's content area in viewport px.
function Responsive.guiSizePx(gui: ScreenGui): Vector2
	local o = override
	if o then
		local insets = gui.ScreenInsets
		local vp = o.Viewport
		if insets == Enum.ScreenInsets.None then
			return vp
		end
		local top = if insets == Enum.ScreenInsets.CoreUISafeInsets then math.max(o.Insets.top, o.Topbar.Y) else o.Insets.top
		return Vector2.new(vp.X - o.Insets.left - o.Insets.right, vp.Y - top - o.Insets.bottom)
	end
	return gui.AbsoluteSize
end

-- Top edge (viewport px) of the bottom-left thumbstick zone (ThumbSidePx wide from the safe left edge).
function Responsive.thumbZoneTopPx(): number
	return Responsive.viewport().Y - Responsive.safeInsets().bottom - R.ThumbZoneHeightPx
end

-- T56: button scale on the phone layout (Config.Responsive.PhoneButtonScale), 1 on desktop. Applies to the
-- side-tab buttons, the drawer handle and the Level / Home chips.
function Responsive.buttonScale(): number
	return if Responsive.isTouch() then R.PhoneButtonScale else 1
end

function Responsive.levelChipSize(): Vector2
	return HUD.LevelChipSize * Responsive.buttonScale()
end

function Responsive.homeChipSize(): Vector2
	return HUD.HomeChipSize * Responsive.buttonScale()
end

-- Gap between the bar and a chip beside it (UI units).
function Responsive.chipGap(): number
	return HUD.ChipGap * Responsive.buttonScale()
end

local function widestChip(): number
	return math.max(Responsive.levelChipSize().X, Responsive.homeChipSize().X)
end

-- Half-width (px) free around the safe-area centre between the thumbstick and jump corners.
local function bottomRowRoomPx(): number
	local vp = Responsive.viewport()
	local insets = Responsive.safeInsets()
	local centre = insets.left + (vp.X - insets.left - insets.right) / 2
	local leftLimit = insets.left + R.ThumbSidePx + R.StackGapPx
	local rightLimit = vp.X - insets.right - R.ThumbSidePx - R.StackGapPx
	return math.min(centre - leftLimit, rightLimit - centre)
end

-- Bucket/XP bar size (UI units): narrower on the touch layout so the chips fit between the corners. T56: when
-- the larger phone chips would not fit beside a BarWidthTouch bar, the bar narrows to what fits (floored,
-- never below BarMinWidthTouch; below that narrow() lifts the stack as before).
function Responsive.barSize(): Vector2
	if Responsive.isTouch() then
		local halfPx = bottomRowRoomPx()
		local fit = math.floor(2 * (halfPx / Responsive.scale() - Responsive.chipGap() - widestChip()))
		local width = math.max(R.BarMinWidthTouch, math.min(R.BarWidthTouch, fit))
		return Vector2.new(width, HUD.BarSize.Y)
	end
	return HUD.BarSize
end

-- Half the width of the bottom row (bar + gap + widest chip on each side), UI units.
local function bottomRowHalf(): number
	return Responsive.barSize().X / 2 + Responsive.chipGap() + widestChip()
end

-- Touch screens where the bottom row (chips beside the bar) does not fit between the thumbstick and
-- jump corners (ThumbSidePx + StackGapPx each, outside the safe area); there the HUD stack is lifted
-- above the controls and the chips sit above the bar. Always false on the desktop layout.
function Responsive.narrow(): boolean
	if not Responsive.isTouch() then
		return false
	end
	return bottomRowHalf() * Responsive.scale() > bottomRowRoomPx()
end

function Responsive.toolButtonPx(): number
	return math.min(Config.ToolButton.Size * R.MinScale, R.ToolThumbMaxPx)
end

-- Touch top stack (UI units). Every helper returns the desktop Config value when not on touch.
function Responsive.pillSize(): Vector2
	return if Responsive.isTouch() then R.PillSizeTouch else HUD.PillSize
end

function Responsive.pillTop(): number
	return if Responsive.isTouch() then R.PillTopTouch else HUD.PillTopOffset
end

function Responsive.pillBottom(): number
	return Responsive.pillTop() + Responsive.pillSize().Y
end

function Responsive.bannerY(): number
	if Responsive.isTouch() then
		return Responsive.pillBottom() + R.BannerGapTouch
	end
	return HUD.PillTopOffset + HUD.PillSize.Y + HUD.BannerGap
end

-- Tide card position. Touch: top-left at GoalTopTouch (beside the centred pill), leaving the left edge
-- below it for the side-tab drawer handle.
function Responsive.goalPosition(): UDim2
	if Responsive.isTouch() then
		return UDim2.fromOffset(R.GoalXTouch, R.GoalTopTouch)
	end
	return Config.Goal.Position
end

-- T57: tide card TEXT scale. Desktop 1, phone Config.Hud.TideTextScalePhone. The card height, vertical
-- padding, bar height, row gap and corner follow it; the width does not (see tideWidthScale).
function Responsive.tideTextScale(): number
	return if Responsive.isTouch() then HUD.TideTextScalePhone else 1
end

-- T57: tide card WIDTH multiplier of the original width. Desktop 1. Phone: Config.Hud.TideWidthScalePhone,
-- capped so TideCardPillGap units stay free between the card and the centred pill.
function Responsive.tideWidthScale(): number
	if not Responsive.isTouch() then
		return 1
	end
	local vp = Responsive.viewport()
	local insets = Responsive.safeInsets()
	local guiWidth = (vp.X - insets.left - insets.right) / Responsive.scale()
	local room = guiWidth / 2 - Responsive.pillSize().X / 2 - HUD.TideCardPillGap - R.GoalXTouch
	return math.min(HUD.TideWidthScalePhone, room / R.GoalSizeTouch.X)
end

-- Kept for compatibility (T56 API): the factor the tide card's text and vertical sizes use.
function Responsive.tideCardScale(): number
	return Responsive.tideTextScale()
end

function Responsive.goalSize(): Vector2
	if Responsive.isTouch() then
		local base = R.GoalSizeTouch
		return Vector2.new(base.X * Responsive.tideWidthScale(), base.Y * Responsive.tideTextScale())
	end
	return Config.Goal.Size
end

function Responsive.sideRowTop(): number
	if Responsive.isTouch() then
		return Responsive.goalPosition().Y.Offset + Responsive.goalSize().Y + R.SideRowGapTouch
	end
	return HUD.SideRowTop
end

-- Bottom edge of the touch top stack (Config.Hud.TopStackBottomDesktop on desktop).
function Responsive.topStackBottom(): number
	if Responsive.isTouch() then
		return Responsive.sideRowTop() + R.SideButtonTouch.Y
	end
	return HUD.TopStackBottomDesktop
end

-- Right edge of the left side-menu column (desktop), in UI units. Touch uses a pull-out drawer instead,
-- so nothing at the left edge is reserved there.
function Responsive.leftColumnRight(): number
	if Responsive.isTouch() then
		return 0
	end
	local pop = math.ceil(Config.SideMenu.ButtonSize.X * (Config.Ui.PopScale - 1) / 2)
	return Config.SideMenu.X + Config.Ui.StrokeThickness + pop + Config.SideMenu.ButtonSize.X + Config.Ui.StrokeThickness
end

-- T105: rect (top-left, size; UI units in `gui`) a side-menu panel fills (Config.Panel Fill* rule). Desktop
-- leaves the side-menu column + FillGap free on the left so the side buttons stay clickable; the phone layout
-- reserves nothing on the left (the drawer closes when a tab is chosen). FillMargin(Touch) on every side, size
-- capped at FillMax per axis, centred in the free area.
function Responsive.panelFillRect(gui: ScreenGui): (Vector2, Vector2)
	local P = Config.Panel
	local touch = Responsive.isTouch()
	local margin = if touch then P.FillMarginTouch else P.FillMargin
	local left = if touch then 0 else Responsive.leftColumnRight() + P.FillGap
	local guiSize = Responsive.guiSize(gui)
	local freeMin = Vector2.new(left + margin, margin)
	local freeSize = Vector2.new(math.max(0, guiSize.X - left - margin * 2), math.max(0, guiSize.Y - margin * 2))
	local size = Vector2.new(math.floor(math.min(freeSize.X, P.FillMax.X)), math.floor(math.min(freeSize.Y, P.FillMax.Y)))
	local pos = freeMin + (freeSize - size) / 2
	return Vector2.new(math.floor(pos.X), math.floor(pos.Y)), size
end

-- Top (UI units, in the side-menu gui) of the drawer handle on the touch layout: under the tide card
-- (follows the card height, which grows with the T57 text scale). The two-column strip is wider than the
-- card, so the handle and strip stay below it.
function Responsive.drawerTop(): number
	return Responsive.goalPosition().Y.Offset + Responsive.goalSize().Y + R.Drawer.HandleGap
end

-- Lowest y (UI units, in `gui`) the drawer strip may reach: StackGapPx above the thumbstick zone.
function Responsive.drawerBottomLimit(gui: ScreenGui): number
	local limitPx = Responsive.thumbZoneTopPx() - R.StackGapPx
	return (limitPx - Responsive.guiOriginPx(gui).Y) / Responsive.scale()
end

-- Marks a HUD block for the layout audit (harmless on desktop).
function Responsive.track(obj: GuiObject)
	CollectionService:AddTag(obj, R.AuditTag)
end

-- Extra bottom offset (UI units) that keeps the HUD stack above the thumbstick / jump / siphon zone.
function Responsive.bottomLift(): number
	if not Responsive.narrow() then
		return 0
	end
	return (R.JumpZonePx + Responsive.toolButtonPx() + R.StackGapPx) / R.MinScale
end

-- Bottom offset of the tank bar (and everything stacked on it), in UI units.
function Responsive.barBottom(): number
	return HUD.BarBottomOffset + Responsive.bottomLift()
end

-- Position for a small chip beside the tank bar. Wide screens: left/right of the bar (side = -1/+1).
-- Narrow screens: no room beside the bar, so it sits above the bar's left end at `narrowAbove` units.
function Responsive.sideChipPosition(side: number, chipSize: Vector2, gap: number, narrowAbove: number): UDim2
	local bar = Responsive.barSize()
	if Responsive.narrow() then
		local above = narrowAbove
		if side > 0 then
			-- Right-hand chip: clear the centred storm-proof bar and its label.
			above = math.max(above, HUD.ImmunityAbove + HUD.ImmunityLabelHeight + R.StackGapPx)
		end
		local x = side * (bar.X / 2 - chipSize.X / 2)
		return UDim2.new(0.5, x, 1, -(Responsive.barBottom() + bar.Y + above))
	end
	return UDim2.new(0.5, side * (bar.X / 2 + gap + chipSize.X / 2), 1, -Responsive.barBottom())
end

-- Convert a screen/viewport pixel coordinate to the local space of a ScreenGui's children.
function Responsive.toGui(gui: ScreenGui, point: Vector2): Vector2
	return (point - gui.AbsolutePosition) / Responsive.scale()
end

-- Size of a ScreenGui in its children's units.
function Responsive.guiSize(gui: ScreenGui): Vector2
	return Responsive.guiSizePx(gui) / Responsive.scale()
end

local function screenInsetsFor(): Enum.ScreenInsets
	-- Touch: also clear the Roblox top bar (CoreUISafeInsets includes the device safe area).
	return if Responsive.isTouch() then Enum.ScreenInsets.CoreUISafeInsets else Enum.ScreenInsets.DeviceSafeInsets
end

local function refresh()
	local s = Responsive.scale()
	for scale in scales do
		scale.Scale = s
	end
	local insets = screenInsetsFor()
	for gui in attached do
		gui.ScreenInsets = insets
	end
	for _, fn in listeners do
		task.spawn(fn)
	end
end

local function hookCamera()
	if cameraConn then
		cameraConn:Disconnect()
		cameraConn = nil
	end
	local camera = Workspace.CurrentCamera
	if camera then
		cameraConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(refresh)
	end
	refresh()
end

local function ensureHooked()
	if cameraChangedConn then
		return
	end
	cameraChangedConn = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(hookCamera)
	-- The safe area is measured one frame after the probe exists (and changes on rotation): re-layout then.
	local _, safe = probes()
	if safe then
		safe:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)
	end
	hookCamera()
end

-- Calls fn whenever the scale / viewport changes. Returns a disconnect function.
function Responsive.onChanged(fn: () -> ()): () -> ()
	ensureHooked()
	nextListenerId += 1
	local id = nextListenerId
	listeners[id] = fn
	return function()
		listeners[id] = nil
	end
end

-- Studio-only (Dev/LayoutProbe): fake viewport, touch flag and insets; nil restores the real screen.
function Responsive.setOverride(o: Override?)
	override = o
	ensureHooked()
	refresh()
end

function Responsive.overrideActive(): boolean
	return override ~= nil
end

-- Insets + UIScale for a ScreenGui. `fullscreen` guis (vignettes, flashes) ignore insets.
function Responsive.attach(gui: ScreenGui, fullscreen: boolean?)
	ensureHooked()
	if fullscreen then
		-- Fullscreen effects must cover the whole screen, so they get no UIScale (it would shrink them).
		gui.ScreenInsets = Enum.ScreenInsets.None
		return
	end
	gui.ScreenInsets = screenInsetsFor()
	if not attached[gui] then
		attached[gui] = true
		gui.Destroying:Once(function()
			attached[gui] = nil
		end)
	end
	local existing = gui:FindFirstChild("ResponsiveScale")
	if existing and existing:IsA("UIScale") then
		return
	end
	local scale = Instance.new("UIScale")
	scale.Name = "ResponsiveScale"
	scale.Scale = Responsive.scale()
	scale.Parent = gui
	scales[scale] = true
	scale.Destroying:Once(function()
		scales[scale] = nil
	end)
end

return Responsive
