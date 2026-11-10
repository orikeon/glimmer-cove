--!strict
-- Responsive layout helper: per-ScreenGui UIScale driven by the viewport, safe-area insets,
-- and the shared "touch bottom stack" rules (keep thumbstick / jump corners free).
-- All numbers live in Config.Responsive.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local R = Config.Responsive
local HUD = Config.Hud

local Responsive = {}

local scales: { [UIScale]: boolean } = {}
local listeners: { [number]: () -> () } = {}
local nextListenerId = 0
local cameraConn: RBXScriptConnection? = nil
local cameraChangedConn: RBXScriptConnection? = nil

function Responsive.isTouch(): boolean
	return UserInputService.TouchEnabled and not UserInputService.MouseEnabled
end

function Responsive.viewport(): Vector2
	local camera = Workspace.CurrentCamera or Workspace:WaitForChild("Camera", 3)
	if camera and camera:IsA("Camera") and camera.ViewportSize.X > 1 and camera.ViewportSize.Y > 1 then
		return camera.ViewportSize
	end
	return R.RefViewport
end

-- min(viewport / reference), clamped. Desktop is capped at 1 (MaxScaleDesktop), so windows of
-- 1280x720 or larger keep the original layout and smaller windows shrink the HUD.
function Responsive.scale(): number
	local vp = Responsive.viewport()
	local raw = math.min(vp.X / R.RefViewport.X, vp.Y / R.RefViewport.Y)
	local maxScale = if Responsive.isTouch() then R.MaxScaleTouch else R.MaxScaleDesktop
	return math.clamp(raw, R.MinScale, maxScale)
end

-- Phone-width screens (shortest side too small to fit the bar between thumbstick and jump zones).
-- Uses the shortest viewport side, so it does not change when the device rotates.
function Responsive.narrow(): boolean
	if not Responsive.isTouch() then
		return false
	end
	local vp = Responsive.viewport()
	local minDim = math.min(vp.X, vp.Y)
	return minDim < HUD.BarSize.X * R.MinScale + 2 * R.ThumbSidePx
end

function Responsive.siphonButtonPx(): number
	return math.min(Config.Siphon.ButtonSize * R.MinScale, R.SiphonThumbMaxPx)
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

function Responsive.goalPosition(): UDim2
	if Responsive.isTouch() then
		return UDim2.fromOffset(R.GoalXTouch, Responsive.pillBottom() + R.GoalGapTouch)
	end
	return Config.Goal.Position
end

function Responsive.goalSize(): Vector2
	return if Responsive.isTouch() then R.GoalSizeTouch else Config.Goal.Size
end

function Responsive.sideRowTop(): number
	if Responsive.isTouch() then
		return Responsive.goalPosition().Y.Offset + Responsive.goalSize().Y + R.SideRowGapTouch
	end
	return HUD.SideRowTop
end

-- Bottom edge of the touch side-button row (Config.Hud.TopStackBottomDesktop on desktop).
function Responsive.topStackBottom(): number
	if Responsive.isTouch() then
		return Responsive.sideRowTop() + R.SideButtonTouch.Y
	end
	return HUD.TopStackBottomDesktop
end

-- Right edge of the left side-menu column (desktop), in UI units. Touch lays the menu out as a top
-- row instead, so nothing at the left edge is reserved there.
function Responsive.leftColumnRight(): number
	if Responsive.isTouch() then
		return 0
	end
	local pop = math.ceil(Config.SideMenu.ButtonSize.X * (Config.Ui.PopScale - 1) / 2)
	return Config.SideMenu.X + Config.Ui.StrokeThickness + pop + Config.SideMenu.ButtonSize.X + Config.Ui.StrokeThickness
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
	return (R.JumpZonePx + Responsive.siphonButtonPx() + R.StackGapPx) / R.MinScale
end

-- Bottom offset of the tank bar (and everything stacked on it), in UI units.
function Responsive.barBottom(): number
	return HUD.BarBottomOffset + Responsive.bottomLift()
end

-- Position for a small chip beside the tank bar. Wide screens: left/right of the bar (side = -1/+1).
-- Narrow screens: no room beside the bar, so it sits above the bar's left end at `narrowAbove` units.
function Responsive.sideChipPosition(side: number, chipSize: Vector2, gap: number, narrowAbove: number): UDim2
	if Responsive.narrow() then
		local above = narrowAbove
		if side > 0 then
			-- Right-hand chip: clear the centred storm-proof bar and its label.
			above = math.max(above, HUD.ImmunityAbove + HUD.ImmunityLabelHeight + R.StackGapPx)
		end
		local x = side * (HUD.BarSize.X / 2 - chipSize.X / 2)
		return UDim2.new(0.5, x, 1, -(Responsive.barBottom() + HUD.BarSize.Y + above))
	end
	return UDim2.new(0.5, side * (HUD.BarSize.X / 2 + gap + chipSize.X / 2), 1, -HUD.BarBottomOffset)
end

-- Convert a screen/viewport pixel coordinate to the local space of a ScreenGui's children.
function Responsive.toGui(gui: ScreenGui, point: Vector2): Vector2
	return (point - gui.AbsolutePosition) / Responsive.scale()
end

-- Size of a ScreenGui in its children's units.
function Responsive.guiSize(gui: ScreenGui): Vector2
	return gui.AbsoluteSize / Responsive.scale()
end

local function refresh()
	local s = Responsive.scale()
	for scale in scales do
		scale.Scale = s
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

-- Insets + UIScale for a ScreenGui. `fullscreen` guis (vignettes, flashes) ignore insets.
function Responsive.attach(gui: ScreenGui, fullscreen: boolean?)
	ensureHooked()
	if fullscreen then
		-- Fullscreen effects must cover the whole screen, so they get no UIScale (it would shrink them).
		gui.ScreenInsets = Enum.ScreenInsets.None
		return
	elseif Responsive.isTouch() then
		-- Touch: also clear the Roblox top bar (CoreUISafeInsets includes the device safe area).
		gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	else
		gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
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
