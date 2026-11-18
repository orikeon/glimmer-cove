--!strict
-- Studio-only layout audit: warns when tagged HUD blocks overlap each other or, on the touch/phone layout,
-- cover the thumbstick zone (ThumbSidePx x ThumbZoneHeightPx, bottom-left), the jump zone
-- (ThumbSidePx x JumpZonePx, bottom-right) or the Roblox top-left buttons. Zones are measured from the
-- device safe-area edges. All numbers live in Config.Responsive.
-- collect() returns the findings as lines (used by Dev/LayoutProbe); with a Responsive override active
-- (fake viewport) rects are computed in that fake viewport instead of the real window.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Responsive = require(script.Parent.Parent:WaitForChild("Lib"):WaitForChild("Responsive"))

local R = Config.Responsive

type Rect = { min: Vector2, max: Vector2 }
type Entry = { obj: GuiObject, rect: Rect }

local LayoutAudit = {}

local started = false
local seen: { [string]: boolean } = {}
local seenViewport: Vector2? = nil
local pending = false
local tagConn: RBXScriptConnection? = nil
local unhook: (() -> ())? = nil

local function enabled(): boolean
	return RunService:IsStudio() and R.AuditEnabled
end

local function warnOnce(message: string)
	if seen[message] then
		return
	end
	seen[message] = true
	warn(message)
end

local function hasSizeConstraints(obj: GuiObject): boolean
	return obj:FindFirstChildOfClass("UISizeConstraint") ~= nil
		or obj:FindFirstChildOfClass("UIAspectRatioConstraint") ~= nil
		or obj.AutomaticSize ~= Enum.AutomaticSize.None
end

-- Viewport-px rect of `obj`. Real screen: AbsolutePosition shifted into viewport space. Override (fake
-- viewport): direct children of a ScreenGui are placed analytically from Position/AnchorPoint/Size in the
-- fake gui area (offsets scale with the UIScale, scale terms with the gui size); nested objects keep their
-- real offset from their parent, which only depends on UI units and the (shared) UIScale.
local function viewportRect(obj: GuiObject, screenGui: ScreenGui): Rect
	local size = obj.AbsoluteSize
	if not Responsive.overrideActive() then
		local pos = Responsive.absToViewport(obj.AbsolutePosition)
		return { min = pos, max = pos + size }
	end
	local parent = obj.Parent
	if parent == screenGui then
		local s = Responsive.scale()
		local origin = Responsive.guiOriginPx(screenGui)
		local area = Responsive.guiSizePx(screenGui)
		if not hasSizeConstraints(obj) then
			local sz = obj.Size
			size = Vector2.new(sz.X.Scale * area.X + sz.X.Offset * s, sz.Y.Scale * area.Y + sz.Y.Offset * s)
		end
		local p = obj.Position
		local pos = origin
			+ Vector2.new(p.X.Scale * area.X + p.X.Offset * s, p.Y.Scale * area.Y + p.Y.Offset * s)
			- obj.AnchorPoint * size
		return { min = pos, max = pos + size }
	end
	if parent and parent:IsA("GuiObject") then
		local base = viewportRect(parent, screenGui)
		local pos = base.min + (obj.AbsolutePosition - parent.AbsolutePosition)
		return { min = pos, max = pos + size }
	end
	local pos = Responsive.absToViewport(obj.AbsolutePosition)
	return { min = pos, max = pos + size }
end

-- Returns the rect of a visible, tagged object inside an enabled ScreenGui, or nil.
-- `force`: audit the object even while it is hidden itself (its ancestors must still be visible).
local function rectOf(obj: GuiObject, force: boolean?): Rect?
	if not obj.Visible and not force then
		return nil
	end
	local screenGui = obj:FindFirstAncestorWhichIsA("ScreenGui")
	if not screenGui or not screenGui.Enabled then
		return nil
	end
	-- Every ancestor GuiObject must be visible too.
	local parent = obj.Parent
	while parent and parent ~= screenGui do
		if parent:IsA("GuiObject") and not parent.Visible then
			return nil
		end
		parent = parent.Parent
	end
	local size = obj.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then
		return nil
	end
	return viewportRect(obj, screenGui)
end

local function intersects(a: Rect, b: Rect, tolerance: number): boolean
	local ox = math.min(a.max.X, b.max.X) - math.max(a.min.X, b.min.X)
	local oy = math.min(a.max.Y, b.max.Y) - math.max(a.min.Y, b.min.Y)
	return ox > tolerance and oy > tolerance
end

-- Touch/phone-layout control zones in viewport px (empty on the desktop layout).
function LayoutAudit.zones(): { { name: string, rect: Rect } }
	if not Responsive.phoneLayout() then
		return {}
	end
	local vp = Responsive.viewport()
	local insets = Responsive.safeInsets()
	local zones = {
		{
			name = "thumbstick",
			rect = {
				min = Vector2.new(0, Responsive.thumbZoneTopPx()),
				max = Vector2.new(insets.left + R.ThumbSidePx, vp.Y),
			},
		},
		{
			name = "jump",
			rect = {
				min = Vector2.new(vp.X - insets.right - R.ThumbSidePx, vp.Y - insets.bottom - R.JumpZonePx),
				max = vp,
			},
		},
	}
	local topbar = Responsive.topbarArea()
	if topbar.X > 0 and topbar.Y > 0 then
		table.insert(zones, { name = "Roblox top-left buttons", rect = { min = Vector2.zero, max = topbar } })
	end
	return zones
end

-- All findings for the current layout, one line each (no de-duplication, no warn).
-- `forceVisible`: tagged objects to audit even while hidden (e.g. a locked ability button in the probe).
function LayoutAudit.collect(forceVisible: { GuiObject }?): { string }
	local lines: { string } = {}
	local entries: { Entry } = {}
	local forced: { [Instance]: boolean } = {}
	if forceVisible then
		for _, obj in forceVisible do
			forced[obj] = true
		end
	end
	-- Reserved slots (AuditForceAttr) only exist on the phone layout.
	local phone = Responsive.phoneLayout()
	for _, inst in CollectionService:GetTagged(R.AuditTag) do
		if inst:IsA("GuiObject") then
			local force = forced[inst] or (phone and inst:GetAttribute(R.AuditForceAttr) == true)
			local rect = rectOf(inst, force)
			if rect then
				table.insert(entries, { obj = inst, rect = rect })
			end
		end
	end

	for i = 1, #entries do
		local a = entries[i]
		for j = i + 1, #entries do
			local b = entries[j]
			if
				intersects(a.rect, b.rect, R.OverlapTolerancePx)
				and not a.obj:IsAncestorOf(b.obj)
				and not b.obj:IsAncestorOf(a.obj)
			then
				table.insert(lines, string.format("[LayoutAudit] %s overlaps %s", a.obj:GetFullName(), b.obj:GetFullName()))
			end
		end
	end

	local zones = LayoutAudit.zones()
	for _, entry in entries do
		for _, zone in zones do
			if intersects(entry.rect, zone.rect, 0) then
				table.insert(
					lines,
					string.format("[LayoutAudit] %s covers the %s zone", entry.obj:GetFullName(), zone.name)
				)
			end
		end
	end
	return lines
end

function LayoutAudit.audit()
	if not enabled() then
		return
	end
	local vp = Responsive.viewport()
	if seenViewport ~= vp then
		seenViewport = vp
		table.clear(seen)
	end
	for _, line in LayoutAudit.collect() do
		warnOnce(line)
	end
end

-- Debounced: many triggers within AuditDelay collapse into a single audit.
local function schedule()
	if pending then
		return
	end
	pending = true
	task.delay(R.AuditDelay, function()
		pending = false
		-- The probe prints its own results while it fakes viewports.
		if not Responsive.overrideActive() then
			LayoutAudit.audit()
		end
	end)
end

function LayoutAudit.start()
	if started or not enabled() then
		return
	end
	started = true
	unhook = Responsive.onChanged(schedule)
	tagConn = CollectionService:GetInstanceAddedSignal(R.AuditTag):Connect(schedule)
	schedule()
end

-- Releases the listeners made in start().
function LayoutAudit.stop()
	if unhook then
		unhook()
		unhook = nil
	end
	if tagConn then
		tagConn:Disconnect()
		tagConn = nil
	end
	started = false
end

return LayoutAudit
