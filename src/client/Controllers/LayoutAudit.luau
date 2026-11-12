--!strict
-- Studio-only layout audit: warns when tagged HUD blocks overlap each other or cover the
-- thumbstick / jump zones on touch (use Studio device emulation). All numbers live in Config.Responsive.
local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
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

-- Returns the rect of a visible, tagged object inside an enabled ScreenGui, or nil.
local function rectOf(obj: GuiObject): Rect?
	if not obj.Visible then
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
	local pos = obj.AbsolutePosition
	local size = obj.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then
		return nil
	end
	-- NOTE: AbsolutePosition is compared as-is; only guis that ignore the inset are shifted by it
	-- so that all rects share the viewport's pixel space.
	if screenGui.IgnoreGuiInset then
		local topLeft = GuiService:GetGuiInset()
		pos += Vector2.new(topLeft.X, topLeft.Y)
	end
	return { min = pos, max = pos + size }
end

local function intersects(a: Rect, b: Rect, tolerance: number): boolean
	local ox = math.min(a.max.X, b.max.X) - math.max(a.min.X, b.min.X)
	local oy = math.min(a.max.Y, b.max.Y) - math.max(a.min.Y, b.min.Y)
	return ox > tolerance and oy > tolerance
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

	local entries: { Entry } = {}
	for _, inst in CollectionService:GetTagged(R.AuditTag) do
		if inst:IsA("GuiObject") then
			local rect = rectOf(inst)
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
				warnOnce(string.format("[LayoutAudit] %s overlaps %s", a.obj:GetFullName(), b.obj:GetFullName()))
			end
		end
	end

	local zones: { { name: string, rect: Rect } } = if not Responsive.isTouch() then {} else {
		{
			name = "thumbstick",
			rect = { min = Vector2.new(0, R.ThumbZoneTopFrac * vp.Y), max = Vector2.new(R.ThumbZoneWidthPx, vp.Y) },
		},
		{
			name = "jump",
			rect = { min = Vector2.new(vp.X - R.ThumbSidePx, vp.Y - R.JumpZonePx), max = vp },
		},
	}
	for _, entry in entries do
		for _, zone in zones do
			if intersects(entry.rect, zone.rect, 0) then
				warnOnce(string.format("[LayoutAudit] %s covers the %s zone", entry.obj:GetFullName(), zone.name))
			end
		end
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
		LayoutAudit.audit()
	end)
end

function LayoutAudit.init()
	-- Nothing to prepare; hooks are made in start().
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
