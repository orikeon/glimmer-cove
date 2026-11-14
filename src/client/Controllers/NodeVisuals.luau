--!strict
-- Client visuals for catch nodes (GDD 3.4, 9, 12.7). Anchors tagged GlimNode are invisible server Parts;
-- this controller builds a local look for each one near the camera and pops it when the node goes away.
-- One Heartbeat connection drives every moving visual and every per-node timer (no per-node connections or
-- delayed tasks); the shell wiggle is two short tweens, both started from that Heartbeat step.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Fx = require(Lib:WaitForChild("Fx"))
local GlimBuilder = require(Lib:WaitForChild("GlimBuilder"))

local State = require(script.Parent:WaitForChild("State"))

local V = Config.Visuals
local TAG = "GlimNode"
local FOLDER_NAME = "NodeVisuals"

-- Look tuning lives in Config.Visuals.Look (GDD 3.4 node looks).
local L = V.Look
local SHELL_SIZE: Vector3 = L.ShellSize
local SHELL_HALF: Vector3 = L.ShellHalf
local SHELL_GAP: number = L.ShellGap
local SHELL_BOTTOM: Color3 = L.ShellBottom
local SHELL_TOP: Color3 = L.ShellTop
local WIGGLE_MIN: number, WIGGLE_MAX: number = L.WiggleMin, L.WiggleMax
local WIGGLE_TIME: number = L.WiggleTime
local WIGGLE_YAW: number = L.WiggleYaw
local GLOW_COLOR: Color3 = L.GlowColor
local GLOW_DISC: Vector3 = L.GlowDisc
local GLOW_TRANSPARENCY: number = L.GlowTransparency
local GLOW_LIGHT_RANGE: number = L.GlowLightRange
local GLOW_FX_INTERVAL: number = L.GlowFxInterval
local GLOW_FX_COUNT: number = L.GlowFxCount
local CHARM_COLOR: Color3 = L.CharmColor
local CHARM_FILL_TRANSPARENCY: number = L.CharmFillTransparency
local CHARM_OUTLINE_TRANSPARENCY: number = L.CharmOutlineTransparency
local CHARM_DEPTH_MODE: Enum.HighlightDepthMode = L.CharmDepthMode
local BUBBLE_DIAMETER: number = L.BubbleDiameter
local BUBBLE_COLOR: Color3 = L.BubbleColor
local BUBBLE_TRANSPARENCY: number = L.BubbleTransparency
local BUBBLE_GLIM_SCALE: number = L.BubbleGlimScale
local POP_COUNT: number = L.PopCount
local BOB_RATE: number = L.BobRate
local FACE_EPSILON: number = L.FaceEpsilon
local BOB_PHASE_MAX: number = L.BobPhaseMax
local WHITE = Color3.new(1, 1, 1)
local SHELL_KIND = "Shell"
local GLIM_KIND = "Glim"
local BUBBLE_KIND = "Bubble"

type Mover = {
	glim: Model,
	bubble: BasePart?,
	pos: Vector3,
	facing: Vector3,
	phase: number,
	-- half: ZoneUtil.nodeHalfHeight of the kind; while the visual travels in X/Z its Y never drops below
	-- ZoneUtil.nodeRestY(groundY) at its current X/Z, the server's rest rule (T71).
	half: number,
}

type Entry = {
	anchor: BasePart,
	gen: number,
	building: boolean,
	-- failed: the build errored or the Kind is unknown; never retried for this entry (a re-tracked node gets a new one).
	failed: boolean,
	visual: Instance?,
	mover: Mover?,
	shellParts: { BasePart }?,
	shellBase: { CFrame }?,
	center: Vector3,
	glow: boolean,
	nextWiggle: number,
	-- wiggleBack: os.clock() time at which step() tweens the shell back to rest; 0 = no wiggle in progress.
	wiggleBack: number,
	nextFx: number,
	-- charm: outline shown while the anchor's Charmed attribute is true; parented to mover.glim, so it is
	-- destroyed with the visual (unbuild clears the reference).
	charm: Highlight?,
}

local NodeVisuals = {}

local tracked: { [BasePart]: Entry } = {}
local active: { [Entry]: boolean } = {}
local folder: Folder? = nil
local heartbeat: RBXScriptConnection? = nil
local started = false
local rng = Random.new()

local function getFolder(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = FOLDER_NAME
	created.Parent = Workspace
	folder = created
	return created
end

local function str(v: any): string
	return if type(v) == "string" then v else ""
end

local function decor(p: BasePart)
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
end

local function ball(name: string, size: Vector3, color: Color3, cf: CFrame, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = Enum.PartType.Ball
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.CFrame = cf
	decor(p)
	p.Parent = parent
	return p
end

local function rarityColor(anchor: BasePart): Color3
	local row = GlimInfo.rarityRow(str(anchor:GetAttribute("SpeciesId")))
	return if row then row.Color else WHITE
end

-- Hold time --------------------------------------------------------------------------------

local function applyHold(e: Entry)
	local prompt = e.anchor:FindFirstChildOfClass("ProximityPrompt")
	if prompt == nil then
		return
	end
	local zone = ZoneUtil.byId(str(e.anchor:GetAttribute("ZoneId")))
	local stats = State.get("stats")
	if zone == nil or type(stats) ~= "table" or type(stats.HoldTimes) ~= "table" then
		return
	end
	local hold = stats.HoldTimes[zone.Family]
	if type(hold) == "number" and hold == hold and hold >= 0 then
		prompt.HoldDuration = hold
	end
end

-- Builders (may yield: MeshFactory / GlimBuilder) --------------------------------------------

type Built = { visual: Instance, mover: Mover?, shellParts: { BasePart }?, center: Vector3, glow: boolean }

local function buildShell(anchor: BasePart): Built
	local model = Instance.new("Model")
	model.Name = "Shell"
	-- Base = the anchor's bottom (the server rests it LiftMargin above the downward map ray under its centre,
	-- T71), never below ZoneUtil.groundY at the same X/Z, which that ray matches on every map piece. T70 used
	-- the footprint maximum here, which lifted shells on ramps above the server's rest height.
	local ap = anchor.Position
	local surface = ZoneUtil.groundY(ap.X, ap.Z) + Config.Spawn.LiftMargin
	local groundY = math.max(ap.Y - ZoneUtil.nodeHalfHeight(SHELL_KIND), surface)
	local base = Vector3.new(ap.X, groundY, ap.Z)
	local yaw = CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0)
	local center = base + Vector3.new(0, SHELL_SIZE.Y / 2, 0)
	local parts: { BasePart } = {}

	local mesh = MeshFactory.buildPart("shell_node", SHELL_SIZE, { Anchored = true, CanCollide = false })
	if mesh then
		mesh.Name = "Body"
		decor(mesh)
		mesh.CFrame = CFrame.new(base + Vector3.new(0, mesh.Size.Y / 2, 0)) * yaw
		mesh.Parent = model
		table.insert(parts, mesh)
	else
		local h = SHELL_HALF.Y / 2
		table.insert(parts, ball("Bottom", SHELL_HALF, SHELL_BOTTOM, CFrame.new(base + Vector3.new(0, h, 0)) * yaw, model))
		table.insert(parts, ball("Top", SHELL_HALF, SHELL_TOP, CFrame.new(base + Vector3.new(0, h + SHELL_GAP, 0)) * yaw, model))
	end

	local glow = anchor:GetAttribute("Tier") == "Glow"
	if glow then
		local disc = ball("Glow", GLOW_DISC, GLOW_COLOR, CFrame.new(base + Vector3.new(0, GLOW_DISC.Y / 2, 0)), model)
		disc.Material = Enum.Material.Neon
		disc.Transparency = GLOW_TRANSPARENCY
		local light = Instance.new("PointLight")
		light.Range = GLOW_LIGHT_RANGE
		light.Color = GLOW_COLOR
		light.Parent = disc
	end
	return { visual = model, mover = nil, shellParts = parts, center = center, glow = glow }
end

local function buildGlim(anchor: BasePart): Built
	local model = GlimBuilder.build(str(anchor:GetAttribute("SpeciesId")), str(anchor:GetAttribute("VariantId")), 1)
	local pos = anchor.Position
	model:PivotTo(CFrame.new(pos))
	local mover: Mover = {
		glim = model,
		bubble = nil,
		pos = pos,
		facing = Vector3.new(0, 0, -1),
		phase = rng:NextNumber(0, BOB_PHASE_MAX),
		half = ZoneUtil.nodeHalfHeight(GLIM_KIND),
	}
	return { visual = model, mover = mover, shellParts = nil, center = pos, glow = false }
end

local function buildBubble(anchor: BasePart): Built
	local model = Instance.new("Model")
	model.Name = "Bubble"
	local pos = anchor.Position
	local d = BUBBLE_DIAMETER
	local bubble = ball("Bubble", Vector3.new(d, d, d), BUBBLE_COLOR, CFrame.new(pos), model)
	bubble.Transparency = BUBBLE_TRANSPARENCY
	bubble.Material = Enum.Material.Glass
	local glim = GlimBuilder.build(str(anchor:GetAttribute("SpeciesId")), str(anchor:GetAttribute("VariantId")), BUBBLE_GLIM_SCALE)
	glim:PivotTo(CFrame.new(pos))
	glim.Parent = model
	model.PrimaryPart = bubble
	local mover: Mover = {
		glim = glim,
		bubble = bubble,
		pos = pos,
		facing = Vector3.new(0, 0, -1),
		phase = rng:NextNumber(0, BOB_PHASE_MAX),
		half = ZoneUtil.nodeHalfHeight(BUBBLE_KIND),
	}
	return { visual = model, mover = mover, shellParts = nil, center = pos, glow = false }
end

local function buildFor(anchor: BasePart): Built?
	local kind = anchor:GetAttribute("Kind")
	if kind == SHELL_KIND then
		return buildShell(anchor)
	elseif kind == GLIM_KIND then
		return buildGlim(anchor)
	elseif kind == BUBBLE_KIND then
		return buildBubble(anchor)
	end
	return nil
end

-- Lifecycle per entry ----------------------------------------------------------------------

local function unbuild(e: Entry)
	e.gen += 1
	e.building = false
	active[e] = nil
	local visual = e.visual
	e.visual = nil
	e.mover = nil
	e.shellParts = nil
	e.shellBase = nil
	e.wiggleBack = 0
	e.charm = nil
	if visual then
		visual:Destroy()
	end
end

local function build(e: Entry)
	if e.building or e.failed or e.visual ~= nil then
		return
	end
	e.building = true
	e.gen += 1
	local gen = e.gen
	task.spawn(function()
		local ok, result = pcall(buildFor, e.anchor)
		if e.gen ~= gen or tracked[e.anchor] ~= e then
			-- Removed or culled while building: drop the result.
			if ok and result then
				result.visual:Destroy()
			end
			return
		end
		e.building = false
		if not ok or result == nil then
			-- Record the failure so cull() does not re-run the builder (and warn) every CullInterval.
			e.failed = true
			if not ok then
				warn(`[NodeVisuals] build failed for {e.anchor:GetFullName()}: {tostring(result)}`)
			end
			return
		end
		e.visual = result.visual
		e.mover = result.mover
		e.shellParts = result.shellParts
		e.center = result.center
		e.glow = result.glow
		if result.shellParts then
			local bases: { CFrame } = {}
			for i, p in result.shellParts do
				bases[i] = p.CFrame
			end
			e.shellBase = bases
		end
		local now = os.clock()
		e.nextWiggle = now + rng:NextNumber(WIGGLE_MIN, WIGGLE_MAX)
		e.wiggleBack = 0
		e.nextFx = now + rng:NextNumber(0, GLOW_FX_INTERVAL)
		result.visual.Parent = getFolder()
		active[e] = true
		applyHold(e)
	end)
end

local WIGGLE_INFO = TweenInfo.new(WIGGLE_TIME, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

-- First wiggle tween (yaw out). step() starts the second one (settle) once e.wiggleBack is reached.
local function wiggle(e: Entry, now: number)
	local parts = e.shellParts
	local bases = e.shellBase
	if parts == nil or bases == nil then
		return
	end
	local c = e.center
	local sign = if rng:NextNumber() < 0.5 then -1 else 1
	local turn = CFrame.new(c) * CFrame.Angles(0, sign * WIGGLE_YAW, 0) * CFrame.new(-c)
	for i, p in parts do
		TweenService:Create(p, WIGGLE_INFO, { CFrame = turn * bases[i] }):Play()
	end
	e.wiggleBack = now + WIGGLE_TIME
end

-- Second wiggle tween (yaw back to the rest pose).
local function settle(e: Entry)
	local parts = e.shellParts
	local bases = e.shellBase
	if parts == nil or bases == nil then
		return
	end
	for i, p in parts do
		TweenService:Create(p, WIGGLE_INFO, { CFrame = bases[i] }):Play()
	end
end

local function step(dt: number)
	local now = os.clock()
	local alpha = 1 - math.exp(-V.FollowSpeed * dt)
	for e in active do
		local anchor = e.anchor
		local mover = e.mover
		if mover then
			if anchor.Parent then
				local newPos = mover.pos:Lerp(anchor.Position, alpha)
				local delta = newPos - mover.pos
				local flat = Vector3.new(delta.X, 0, delta.Z)
				if flat.Magnitude > FACE_EPSILON then
					mover.facing = flat.Unit
					-- Travelling across the ground (Lure dart): keep the visual above the surface under it.
					-- Sampled only while moving in X/Z, so resting nodes cost nothing. Same height rule as the
					-- server (surface under the centre, T71), not the footprint maximum that floated on ramps.
					local rest = ZoneUtil.nodeRestY((ZoneUtil.groundY(newPos.X, newPos.Z)), mover.half)
					if newPos.Y < rest then
						newPos = Vector3.new(newPos.X, rest, newPos.Z)
					end
				end
				mover.pos = newPos
				e.center = newPos
			end
			local p = mover.pos + Vector3.new(0, math.sin((now + mover.phase) * BOB_RATE) * V.BobHeight, 0)
			mover.glim:PivotTo(CFrame.lookAt(p, p + mover.facing))
			local bubble = mover.bubble
			if bubble then
				bubble.CFrame = CFrame.new(p)
			end
			local charmed = anchor:GetAttribute("Charmed") == true
			local charm = e.charm
			if charm == nil and charmed then
				local h = Instance.new("Highlight")
				h.Name = "Charm"
				h.FillColor = CHARM_COLOR
				h.OutlineColor = CHARM_COLOR
				h.FillTransparency = CHARM_FILL_TRANSPARENCY
				h.OutlineTransparency = CHARM_OUTLINE_TRANSPARENCY
				h.DepthMode = CHARM_DEPTH_MODE
				h.Adornee = mover.glim
				h.Parent = mover.glim
				e.charm = h
				charm = h
			end
			if charm then
				charm.Enabled = charmed
			end
		elseif e.shellParts then
			if e.wiggleBack > 0 then
				if now >= e.wiggleBack then
					e.wiggleBack = 0
					settle(e)
				end
			elseif now >= e.nextWiggle then
				e.nextWiggle = now + rng:NextNumber(WIGGLE_MIN, WIGGLE_MAX)
				wiggle(e, now)
			end
			if e.glow and now >= e.nextFx then
				e.nextFx = now + GLOW_FX_INTERVAL
				Fx.burst(e.center, GLOW_COLOR, GLOW_FX_COUNT)
			end
		end
	end
end

-- Tracking ---------------------------------------------------------------------------------

local function track(inst: Instance)
	if not inst:IsA("BasePart") or tracked[inst] ~= nil then
		return
	end
	local e: Entry = {
		anchor = inst,
		gen = 0,
		building = false,
		failed = false,
		visual = nil,
		mover = nil,
		shellParts = nil,
		shellBase = nil,
		center = inst.Position,
		glow = false,
		nextWiggle = 0,
		wiggleBack = 0,
		nextFx = 0,
		charm = nil,
	}
	tracked[inst] = e
	applyHold(e)
end

local function untrack(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	local e = tracked[inst]
	if e == nil then
		return
	end
	tracked[inst] = nil
	if e.visual ~= nil then
		-- NOTE: no catch_pop here. The spec asks for it on removal, but CatchFx already plays catch_pop on
		-- CatchResult, and removals also happen on despawn/timeouts; playing it here would double-pop catches.
		Fx.burst(e.center, rarityColor(inst), POP_COUNT)
	end
	unbuild(e)
end

local function cull()
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	local origin = camera.CFrame.Position
	-- Collect in-range nodes, then keep visuals only for the nearest MaxNodeVisuals of them.
	local near: { { e: Entry, d: number } } = {}
	for anchor, e in tracked do
		local d = if anchor.Parent ~= nil then (anchor.Position - origin).Magnitude else math.huge
		if d <= V.NodeRadius then
			table.insert(near, { e = e, d = d })
		elseif e.visual ~= nil or e.building then
			unbuild(e)
		end
	end
	table.sort(near, function(a, b)
		return a.d < b.d
	end)
	for i, item in near do
		if i <= V.MaxNodeVisuals then
			build(item.e)
		elseif item.e.visual ~= nil or item.e.building then
			unbuild(item.e)
		end
	end
end

function NodeVisuals.start()
	if started then
		return
	end
	started = true
	getFolder()

	CollectionService:GetInstanceAddedSignal(TAG):Connect(track)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(untrack)
	for _, inst in CollectionService:GetTagged(TAG) do
		track(inst)
	end

	State.onChanged("stats", function()
		for _, e in tracked do
			applyHold(e)
		end
	end)

	heartbeat = RunService.Heartbeat:Connect(step)

	task.spawn(function()
		while heartbeat ~= nil do
			cull()
			task.wait(V.CullInterval)
		end
	end)
end

return NodeVisuals
