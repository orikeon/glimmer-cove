--!strict
-- Client visuals for catch nodes (GDD 3.4, 9, 12.7). Anchors tagged GlimNode are invisible server Parts;
-- this controller builds a local look for each one near the camera and pops it when the node goes away.
-- One Heartbeat connection drives every moving visual and every per-node timer (no per-node connections or
-- delayed tasks); the shell wiggle is two short tweens, both started from that Heartbeat step.
-- T78: a freshly spawned shell drills up out of the sand (spin + rise) and a shell removed by the tide drills back
-- down; both are per-frame CFrame writes from the same step(), over the small `emerging` / `sinking` sets only.
-- T104: shells are drawn only within E.Radius (+E.Hysteresis to hide). A shell that cannot drill up fades in, and a
-- shell leaving the radius (or removed by the tide when it cannot sink) fades out: LocalTransparencyModifier writes
-- from the same step(), over the small `fading` / `fadingOut` sets only. The anchor prompt is enabled on this client
-- only while the shell is shown (setPrompt owns every write).
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Fx = require(Lib:WaitForChild("Fx"))
local GlimBuilder = require(Lib:WaitForChild("GlimBuilder"))
local Quality = require(Lib:WaitForChild("Quality"))
local Sound = require(Lib:WaitForChild("Sound"))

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
-- T84: charmed Lure Glims turn to the ringer and walk their short approach slower.
local CHARM_TURN_SPEED: number = L.CharmTurnSpeed
local CHARM_FOLLOW_SPEED: number = L.CharmFollowSpeed
local CHARM_FACE_MIN: number = math.max(L.CharmFaceMinDistance, FACE_EPSILON)
local CHARMED_ATTR = "Charmed"
local CHARM_FROM_ATTR = "CharmFrom"
local CHARM_BY_ATTR = "CharmBy"
local ROOT_NAME = "HumanoidRootPart"
local WHITE = Color3.new(1, 1, 1)
local SHELL_KIND = "Shell"
local GLIM_KIND = "Glim"
local BUBBLE_KIND = "Bubble"

-- Shell drill-up / sink tuning (T78).
local E = Config.Fx.ShellNodeEmerge
local SPAWN_TIME_ATTR: string = Config.Spawn.SpawnTimeAttribute
local TWO_PI = 2 * math.pi

-- One running drill-up. start in os.clock() seconds; surface = rest surface point under the shell.
type Emerge = {
	start: number,
	surface: Vector3,
	fxDone: boolean,
	glowDisc: BasePart?,
	glowLight: PointLight?,
}

-- One running fade-in (T104). start in os.clock() seconds.
type Fade = {
	start: number,
	glowDisc: BasePart?,
	glowLight: PointLight?,
}

-- A detached shell visual drilling back down after a tide removal; destroyed at the end.
type Sinker = {
	model: Instance,
	parts: { BasePart },
	bases: { CFrame },
	center: Vector3,
	start: number,
}

-- A detached shell visual fading out (T104): LocalTransparencyModifier from -> 1 over E.FadeOut, then destroyed.
type Fader = {
	model: Instance,
	parts: { BasePart },
	from: number,
	start: number,
}

type AppearMode = "drill" | "fade" | "instant"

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
	-- tweens: the running wiggle/settle tweens on shellParts; cancelled before a drill-up/sink writes the CFrames.
	tweens: { Tween },
	nextFx: number,
	-- charm: outline shown while the anchor's Charmed attribute is true; parented to mover.glim, so it is
	-- destroyed with the visual (unbuild clears the reference).
	charm: Highlight?,
	-- emerge: drill-up in progress (T78); while set, step() skips the wiggle and glow sparkle of this entry.
	emerge: Emerge?,
	-- buildStarted: set by the first build() of this entry. Only that first build may start an emerge (T78);
	-- later rebuilds (cull re-rank, dropped-while-building retries) fade in (T104).
	buildStarted: boolean,
	-- fade: fade-in in progress (T104); while set, step() skips the wiggle and glow sparkle of this entry.
	fade: Fade?,
	-- shell: the anchor's Kind is "Shell" (read once in track()).
	shell: boolean,
	-- prompt / promptOn: the anchor prompt and the Enabled state setPrompt last asked for (T104, client-only).
	prompt: ProximityPrompt?,
	promptOn: boolean,
}

local NodeVisuals = {}

local tracked: { [BasePart]: Entry } = {}
local active: { [Entry]: boolean } = {}
local emerging: { [Entry]: boolean } = {}
local emergingCount = 0
local sinking: { Sinker } = {}
local fading: { [Entry]: boolean } = {}
local fadingOut: { Fader } = {}
local lastSound = -math.huge
local lastGroup: string? = nil
local lastSpring: boolean? = nil
local lastTideChange = -math.huge
local folder: Folder? = nil
local heartbeat: RBXScriptConnection? = nil
local connections: { RBXScriptConnection } = {}
-- State.onChanged returns an unsubscribe function, not a connection: kept separately and called in stop().
local unsubStats: (() -> ())? = nil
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
	-- Base = the anchor's bottom, as is (T72): the server rests it LiftMargin above the highest hit of the
	-- shell's footprint ring, which already clears the ground under the centre. No client height rule of its own
	-- (the old groundY clamp could only disagree with the server's ring).
	local ap = anchor.Position
	local base = Vector3.new(ap.X, ap.Y - ZoneUtil.nodeHalfHeight(SHELL_KIND), ap.Z)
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

-- Shell drill-up / sink (T78) --------------------------------------------------------------

-- Player graphics level 1..10: Lib/Quality.level (moved there unchanged in T82, shared with KelpDetail).
local qualityLevel = Quality.level

local function cameraDistance(pos: Vector3): number
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return math.huge
	end
	return (camera.CFrame.Position - pos).Magnitude
end

local function busyCount(): number
	return emergingCount + #sinking
end

local function easeOutCubic(u: number): number
	local v = 1 - u
	return 1 - v * v * v
end

local function easeInOutSine(u: number): number
	return (1 - math.cos(math.pi * u)) / 2
end

-- Height offset of the drill-up at progress t: -Depth -> +Overshoot by RiseFrac, then back to 0.
local function riseDy(t: number): number
	local r = E.RiseFrac
	if t < r then
		return -E.Depth + (E.Depth + E.Overshoot) * easeOutCubic(t / r)
	end
	return E.Overshoot * (1 - easeInOutSine((t - r) / (1 - r)))
end

-- Lift by dy and turn by yaw about the vertical axis through center; X/Z never travel.
local function pose(parts: { BasePart }, bases: { CFrame }, center: Vector3, dy: number, yaw: number)
	local m = CFrame.new(0, dy, 0) * CFrame.new(center) * CFrame.Angles(0, yaw, 0) * CFrame.new(-center)
	for i, p in parts do
		p.CFrame = m * bases[i]
	end
	if E.Clip then
		local mod = if dy + SHELL_SIZE.Y < 0 then 1 else 0
		for _, p in parts do
			p.LocalTransparencyModifier = mod
		end
	end
end

local function surfacePoint(center: Vector3): Vector3
	return Vector3.new(center.X, center.Y - SHELL_SIZE.Y / 2, center.Z)
end

local function surfaceColor(surface: Vector3): Color3
	return if WorldClock.tide().Level > surface.Y then E.WetColor else E.SandColor
end

-- Sand puff (pooled Fx), ring and sound when the shell top breaks the surface. The drill-up only plays at
-- graphics level >= E.MinQuality (T104), so there is no reduced variant any more.
local function surfaceFx(surface: Vector3)
	local color = surfaceColor(surface)
	Fx.burst(surface, color, E.BurstCount)
	Fx.ring(surface, E.RingRadius, color, E.RingTime)
	if E.Sound ~= "" then
		local now = os.clock()
		if now - lastSound >= 1 / E.MaxSoundsPerSecond and cameraDistance(surface) <= E.SoundRadius then
			lastSound = now
			Sound.play(E.Sound, { position = surface, volume = E.SoundVolume })
		end
	end
end

-- T104: the only writer of a shell anchor's ProximityPrompt.Enabled on this client (the server's prompt is
-- untouched). No-op unless E.Enabled and E.LockPrompt and the entry is a shell. Remembers the wanted state so
-- cull() can apply it to a prompt that replicates after the anchor.
local function setPrompt(e: Entry, on: boolean)
	if not (E.Enabled and E.LockPrompt and e.shell) then
		return
	end
	e.promptOn = on
	local prompt = e.prompt
	if prompt == nil or prompt.Parent ~= e.anchor then
		prompt = e.anchor:FindFirstChildOfClass("ProximityPrompt")
		e.prompt = prompt
	end
	if prompt and prompt.Enabled ~= on then
		prompt.Enabled = on
	end
end

local function glowOf(e: Entry, visual: Instance): (BasePart?, PointLight?)
	if not e.glow then
		return nil, nil
	end
	local disc = visual:FindFirstChild("Glow")
	if disc and disc:IsA("BasePart") then
		return disc, disc:FindFirstChildOfClass("PointLight")
	end
	return nil, nil
end

-- Stops a wiggle/settle in progress so nothing else writes the shell CFrames (emerge/sink own them, T78).
local function cancelWiggle(e: Entry)
	for _, tw in e.tweens do
		tw:Cancel()
	end
	table.clear(e.tweens)
	e.wiggleBack = 0
end

-- Ends a drill-up: prompt back on, glow on, parts exactly at their rest CFrames. Safe to call without one.
local function finishEmerge(e: Entry)
	local em = e.emerge
	if em == nil then
		return
	end
	e.emerge = nil
	emerging[e] = nil
	emergingCount -= 1
	setPrompt(e, true)
	local disc = em.glowDisc
	if disc then
		disc.Transparency = GLOW_TRANSPARENCY
	end
	local light = em.glowLight
	if light then
		light.Enabled = true
	end
	local parts = e.shellParts
	local bases = e.shellBase
	if parts and bases then
		for i, p in parts do
			p.CFrame = bases[i]
			if E.Clip then
				p.LocalTransparencyModifier = 0
			end
		end
	end
end

local function advanceEmerge(e: Entry, em: Emerge, now: number)
	local parts = e.shellParts
	local bases = e.shellBase
	local t = math.max((now - em.start) / E.Duration, 0)
	if t >= 1 or parts == nil or bases == nil then
		finishEmerge(e)
		return
	end
	local dy = riseDy(t)
	local yaw = -E.SpinTurns * TWO_PI * (1 - t) ^ 2
	pose(parts, bases, e.center, dy, yaw)
	if not em.fxDone and dy + SHELL_SIZE.Y >= 0 then
		em.fxDone = true
		surfaceFx(em.surface)
	end
	if not e.promptOn and t >= E.PromptAt then
		setPrompt(e, true)
	end
	if t >= E.RiseFrac then
		local light = em.glowLight
		if light then
			light.Enabled = true
		end
		local disc = em.glowDisc
		if disc then
			local u = (t - E.RiseFrac) / (1 - E.RiseFrac)
			disc.Transparency = 1 + (GLOW_TRANSPARENCY - 1) * u
		end
	end
end

-- T104: the single appear decision of a shell build. "drill" only for the entry's first build of a node spawned
-- within E.Window, under the E.MaxActive cap, at graphics level >= E.MinQuality; "fade" for every other shell
-- (old shell entering the radius, rebuild, over the cap, low quality, missing spawn time); "instant" (pre-T78
-- behaviour) when E.Enabled is false.
local function appearMode(e: Entry, firstBuild: boolean): AppearMode
	if not E.Enabled then
		return "instant"
	end
	if not firstBuild or busyCount() >= E.MaxActive or qualityLevel() < E.MinQuality then
		return "fade"
	end
	local spawnT = e.anchor:GetAttribute(SPAWN_TIME_ATTR)
	if type(spawnT) ~= "number" or WorldClock.now() - spawnT >= E.Window then
		return "fade"
	end
	return "drill"
end

-- Starts the drill-up of a freshly built shell visual (before it is parented). appearMode chose "drill".
-- A late build joins at progress age / Duration, capped at E.JoinMax.
local function startEmerge(e: Entry)
	local visual = e.visual
	local spawnT = e.anchor:GetAttribute(SPAWN_TIME_ATTR)
	if visual == nil or e.shellParts == nil or e.shellBase == nil or type(spawnT) ~= "number" then
		return
	end
	local age = math.max(WorldClock.now() - spawnT, 0)
	local t0 = math.clamp(age / E.Duration, 0, E.JoinMax)
	local now = os.clock()
	local glowDisc, glowLight = glowOf(e, visual)
	local em: Emerge = {
		start = now - t0 * E.Duration,
		surface = surfacePoint(e.center),
		fxDone = false,
		glowDisc = glowDisc,
		glowLight = glowLight,
	}
	e.emerge = em
	emerging[e] = true
	emergingCount += 1
	-- Wiggle and glow sparkle wait until the drill-up is over.
	local endAt = em.start + E.Duration
	e.nextWiggle = endAt + rng:NextNumber(WIGGLE_MIN, WIGGLE_MAX)
	cancelWiggle(e)
	e.nextFx = endAt + rng:NextNumber(0, GLOW_FX_INTERVAL)
	if glowDisc then
		glowDisc.Transparency = 1
	end
	if glowLight then
		glowLight.Enabled = false
	end
	-- The prompt stays off (since track()) until advanceEmerge reaches E.PromptAt.
	advanceEmerge(e, em, now)
end

-- Fade-in (T104) -----------------------------------------------------------------------------

local function easeOutQuad(u: number): number
	return 1 - (1 - u) * (1 - u)
end

local function setFadeAlpha(e: Entry, fade: Fade, alpha: number)
	local parts = e.shellParts
	if parts then
		for _, p in parts do
			p.LocalTransparencyModifier = 1 - alpha
		end
	end
	local disc = fade.glowDisc
	if disc then
		disc.Transparency = 1 + (GLOW_TRANSPARENCY - 1) * alpha
	end
end

-- Removes the entry from the fading set without touching the visual (the caller decides what it looks like).
local function stopFade(e: Entry): Fade?
	local fade = e.fade
	if fade then
		e.fade = nil
		fading[e] = nil
	end
	return fade
end

-- Ends a fade-in: fully opaque, glow on, prompt on. Safe to call without one.
local function finishFade(e: Entry)
	local fade = stopFade(e)
	if fade == nil then
		return
	end
	setFadeAlpha(e, fade, 1)
	local light = fade.glowLight
	if light then
		light.Enabled = true
	end
	setPrompt(e, true)
end

local function advanceFade(e: Entry, fade: Fade, now: number)
	local u = (now - fade.start) / E.FadeIn
	if u >= 1 or e.shellParts == nil then
		finishFade(e)
		return
	end
	local alpha = easeOutQuad(math.max(u, 0))
	setFadeAlpha(e, fade, alpha)
	if not e.promptOn and alpha >= E.FadePromptAt then
		setPrompt(e, true)
	end
end

-- Starts the fade-in of a freshly built shell visual. Must run before the visual is parented, so it is never
-- seen at full opacity for a frame.
local function startFade(e: Entry)
	local visual = e.visual
	if visual == nil or e.shellParts == nil then
		return
	end
	local now = os.clock()
	local glowDisc, glowLight = glowOf(e, visual)
	local fade: Fade = { start = now, glowDisc = glowDisc, glowLight = glowLight }
	e.fade = fade
	fading[e] = true
	-- No motion, burst or wiggle while fading; wiggle and glow sparkle start after it.
	local endAt = now + E.FadeIn
	e.nextWiggle = endAt + rng:NextNumber(WIGGLE_MIN, WIGGLE_MAX)
	cancelWiggle(e)
	e.nextFx = endAt + rng:NextNumber(0, GLOW_FX_INTERVAL)
	if glowLight then
		glowLight.Enabled = false
	end
	setFadeAlpha(e, fade, 0)
end

-- Tracks when the tide group or Spring flag last changed (sampled in cull() and on every removal).
local function sampleTide()
	local tide = WorldClock.tide()
	if lastGroup ~= nil and (tide.Group ~= lastGroup or tide.Spring ~= lastSpring) then
		lastTideChange = os.clock()
	end
	lastGroup = tide.Group
	lastSpring = tide.Spring
end

-- True when a node removed now counts as removed by the tide (within E.SinkWindow of a group / Spring change).
local function tideRemoval(): boolean
	if not E.Enabled then
		return false
	end
	sampleTide()
	return os.clock() - lastTideChange <= E.SinkWindow
end

-- On removal by the tide: detach the shell visual from the entry and let step() drill it back down, under the
-- drill-up conditions (cap, MinQuality, radius). Returns false when the shell should fade out instead (T104).
local function trySink(e: Entry): boolean
	if not (E.Enabled and E.Sink) or e.fade ~= nil then
		return false
	end
	local visual = e.visual
	local parts = e.shellParts
	local bases = e.shellBase
	if visual == nil or parts == nil or bases == nil then
		return false
	end
	local own = if e.emerge then 1 else 0
	if busyCount() - own >= E.MaxActive or qualityLevel() < E.MinQuality or cameraDistance(e.center) > E.Radius then
		return false
	end
	finishEmerge(e)
	-- A wiggle/settle tween would fight stepSinking's per-frame CFrame writes until it ends.
	cancelWiggle(e)
	local disc = visual:FindFirstChild("Glow")
	if disc and disc:IsA("BasePart") then
		disc.Transparency = 1
		local light = disc:FindFirstChildOfClass("PointLight")
		if light then
			light.Enabled = false
		end
	end
	-- Detach: unbuild() must not destroy it; step() destroys it at the end of the sink.
	e.visual = nil
	table.insert(sinking, {
		model = visual,
		parts = parts,
		bases = bases,
		center = e.center,
		start = os.clock(),
	})
	local surface = surfacePoint(e.center)
	Fx.burst(surface, surfaceColor(surface), E.BurstCount)
	return true
end

local function stepSinking(now: number)
	for i = #sinking, 1, -1 do
		local s = sinking[i]
		local t = (now - s.start) / E.SinkDuration
		if t >= 1 then
			s.model:Destroy()
			sinking[i] = sinking[#sinking]
			sinking[#sinking] = nil
		else
			pose(s.parts, s.bases, s.center, -E.Depth * t * t * t, E.SinkTurns * TWO_PI * t * t)
		end
	end
end

-- T104: detach the shell visual from the entry and let step() fade it out (from its current fade-in alpha), then
-- destroy it. Over E.MaxFading running fade-outs the visual is destroyed at once. Returns false (nothing detached)
-- when fades are off or the entry has no shell visual.
local function fadeOut(e: Entry): boolean
	local visual = e.visual
	local parts = e.shellParts
	if not E.Enabled or visual == nil or parts == nil then
		return false
	end
	local from = if e.fade ~= nil and parts[1] then parts[1].LocalTransparencyModifier else 0
	stopFade(e)
	finishEmerge(e)
	cancelWiggle(e)
	-- Detach: unbuild() must not destroy it; step() destroys it at the end of the fade.
	e.visual = nil
	if #fadingOut >= E.MaxFading then
		visual:Destroy()
		return true
	end
	local all: { BasePart } = {}
	for _, d in visual:GetDescendants() do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = from
			table.insert(all, d)
		elseif d:IsA("PointLight") then
			d.Enabled = false
		end
	end
	table.insert(fadingOut, { model = visual, parts = all, from = from, start = os.clock() })
	return true
end

local function stepFadingOut(now: number)
	for i = #fadingOut, 1, -1 do
		local f = fadingOut[i]
		local u = (now - f.start) / E.FadeOut
		if u >= 1 then
			f.model:Destroy()
			fadingOut[i] = fadingOut[#fadingOut]
			fadingOut[#fadingOut] = nil
		else
			local mod = f.from + (1 - f.from) * u
			for _, p in f.parts do
				p.LocalTransparencyModifier = mod
			end
		end
	end
end

-- Lifecycle per entry ----------------------------------------------------------------------

local function unbuild(e: Entry)
	finishEmerge(e)
	stopFade(e)
	-- Not shown any more: no usable prompt on an invisible shell (T104).
	setPrompt(e, false)
	e.gen += 1
	e.building = false
	active[e] = nil
	local visual = e.visual
	e.visual = nil
	e.mover = nil
	e.shellParts = nil
	e.shellBase = nil
	cancelWiggle(e)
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
	local firstBuild = not e.buildStarted
	e.buildStarted = true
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
			-- Never strand a node the server lets you catch (T104).
			setPrompt(e, true)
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
		if result.shellParts then
			-- Before parenting, so a shell is never seen at its rest pose / full opacity first (T78, T104).
			local mode = appearMode(e, firstBuild)
			if mode == "drill" then
				local emerged, err = pcall(startEmerge, e)
				if not emerged then
					finishEmerge(e)
					warn(`[NodeVisuals] shell emerge failed for {e.anchor:GetFullName()}: {tostring(err)}`)
				end
				if e.emerge == nil then
					-- The drill could not start (no base pose, bad SpawnT, error): fade in instead of popping,
					-- and never leave the prompt off on a shown shell. finishEmerge may have re-enabled the prompt:
					-- lock it again so the fade's FadePromptAt rule applies.
					setPrompt(e, false)
					startFade(e)
					if e.fade == nil then
						setPrompt(e, true)
					end
				end
			elseif mode == "fade" then
				startFade(e)
				if e.fade == nil then
					setPrompt(e, true)
				end
			end
		end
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
	table.clear(e.tweens)
	for i, p in parts do
		local tw = TweenService:Create(p, WIGGLE_INFO, { CFrame = turn * bases[i] })
		table.insert(e.tweens, tw)
		tw:Play()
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
	table.clear(e.tweens)
	for i, p in parts do
		local tw = TweenService:Create(p, WIGGLE_INFO, { CFrame = bases[i] })
		table.insert(e.tweens, tw)
		tw:Play()
	end
end

-- T84: where a charmed Glim looks: the ringer's root when that character is here, else where the Chime rang.
local function charmTarget(anchor: BasePart): Vector3?
	local by = anchor:GetAttribute(CHARM_BY_ATTR)
	if type(by) == "number" and by ~= 0 then
		local player = Players:GetPlayerByUserId(by)
		local character = if player then player.Character else nil
		local root = if character then character:FindFirstChild(ROOT_NAME) else nil
		if root and root:IsA("BasePart") then
			return root.Position
		end
	end
	local from = anchor:GetAttribute(CHARM_FROM_ATTR)
	return if typeof(from) == "Vector3" then from else nil
end

-- Turns the flat unit `facing` towards the flat direction to `target` by at most maxAngle radians (yaw slerp).
local function turnTowards(facing: Vector3, from: Vector3, target: Vector3, maxAngle: number): Vector3
	local dx, dz = target.X - from.X, target.Z - from.Z
	local length = math.sqrt(dx * dx + dz * dz)
	if length <= CHARM_FACE_MIN then
		return facing
	end
	local tx, tz = dx / length, dz / length
	local fx, fz = facing.X, facing.Z
	-- Signed yaw from facing to target (CFrame.Angles(0, a, 0) convention: positive turns -Z towards -X).
	local angle = math.atan2(fz * tx - fx * tz, fx * tx + fz * tz)
	if math.abs(angle) <= maxAngle then
		return Vector3.new(tx, 0, tz)
	end
	local a = if angle > 0 then maxAngle else -maxAngle
	local c, s = math.cos(a), math.sin(a)
	return Vector3.new(fx * c + fz * s, 0, -fx * s + fz * c)
end

local function step(dt: number)
	local now = os.clock()
	local alpha = 1 - math.exp(-V.FollowSpeed * dt)
	local charmAlpha = 1 - math.exp(-CHARM_FOLLOW_SPEED * dt)
	local maxTurn = CHARM_TURN_SPEED * dt
	for e in active do
		local anchor = e.anchor
		local mover = e.mover
		if mover then
			local charmed = anchor:GetAttribute(CHARMED_ATTR) == true
			if anchor.Parent then
				-- Charm reactions only for Lure Glims (Bubbles never get Charmed, the Kind check keeps it that way).
				local curious = charmed and anchor:GetAttribute("Kind") == GLIM_KIND
				local newPos = mover.pos:Lerp(anchor.Position, if curious then charmAlpha else alpha)
				local delta = newPos - mover.pos
				local flat = Vector3.new(delta.X, 0, delta.Z)
				if flat.Magnitude <= FACE_EPSILON then
					if curious then
						local target = charmTarget(anchor)
						if target then
							mover.facing = turnTowards(mover.facing, newPos, target, maxTurn)
						end
					end
				else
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
		elseif e.shellParts and e.emerge == nil and e.fade == nil then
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
	-- Drill-ups, sinks (T78) and fades (T104): only the small in-flight sets, resting shells are not visited here.
	for e in emerging do
		local em = e.emerge
		if em then
			advanceEmerge(e, em, now)
		end
	end
	if next(fading) ~= nil then
		for e in fading do
			local fade = e.fade
			if fade then
				advanceFade(e, fade, now)
			end
		end
	end
	if #sinking > 0 then
		stepSinking(now)
	end
	if #fadingOut > 0 then
		stepFadingOut(now)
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
		tweens = {},
		nextFx = 0,
		charm = nil,
		emerge = nil,
		buildStarted = false,
		fade = nil,
		shell = inst:GetAttribute("Kind") == SHELL_KIND,
		prompt = nil,
		promptOn = false,
	}
	tracked[inst] = e
	-- T104: a shell's prompt stays off on this client until its visual is shown.
	setPrompt(e, false)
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
	-- A shell removed right after a tide change drills back down (T78) or, when it cannot, fades out (T104);
	-- everything else (catches, despawns) pops as before.
	if e.visual ~= nil then
		local removed = e.shell and tideRemoval() and (trySink(e) or fadeOut(e))
		if not removed then
			-- NOTE: no catch_pop here. The spec asks for it on removal, but CatchFx already plays catch_pop on
			-- CatchResult, and removals also happen on despawn/timeouts; playing it here would double-pop catches.
			Fx.burst(e.center, rarityColor(inst), POP_COUNT)
		end
	end
	unbuild(e)
end

-- Unbuild by cull (out of range or out of the nearest MaxNodeVisuals): a shown shell fades out (T104).
local function drop(e: Entry)
	if e.shell then
		fadeOut(e)
	end
	unbuild(e)
end

local function cull()
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	if E.Enabled then
		sampleTide()
	end
	local origin = camera.CFrame.Position
	-- Collect in-range nodes, then keep visuals only for the nearest MaxNodeVisuals of them.
	-- T104: shells are drawn only within E.Radius (the drill-up radius) and hidden only beyond E.Radius +
	-- E.Hysteresis, so a camera at the edge does not flicker them; Glim / Bubble nodes keep V.NodeRadius.
	local near: { { e: Entry, d: number } } = {}
	for anchor, e in tracked do
		local d = if anchor.Parent ~= nil then (anchor.Position - origin).Magnitude else math.huge
		local limit = V.NodeRadius
		if E.Enabled and e.shell then
			limit = if e.visual ~= nil or e.building then E.Radius + E.Hysteresis else E.Radius
			if e.prompt == nil then
				-- The prompt replicated after the anchor: apply the state setPrompt last asked for.
				setPrompt(e, e.promptOn)
			end
		end
		if d <= limit then
			table.insert(near, { e = e, d = d })
		elseif e.visual ~= nil or e.building then
			drop(e)
		end
	end
	table.sort(near, function(a, b)
		return a.d < b.d
	end)
	for i, item in near do
		if i <= V.MaxNodeVisuals then
			build(item.e)
		elseif item.e.visual ~= nil or item.e.building then
			drop(item.e)
		end
	end
end

function NodeVisuals.start()
	if started then
		return
	end
	started = true
	getFolder()
	if E.Enabled then
		sampleTide()
	end

	table.insert(connections, CollectionService:GetInstanceAddedSignal(TAG):Connect(track))
	table.insert(connections, CollectionService:GetInstanceRemovedSignal(TAG):Connect(untrack))
	for _, inst in CollectionService:GetTagged(TAG) do
		track(inst)
	end

	unsubStats = State.onChanged("stats", function()
		for _, e in tracked do
			applyHold(e)
		end
	end)

	local hb = RunService.Heartbeat:Connect(step)
	heartbeat = hb

	task.spawn(function()
		-- Ends on stop(); a later start() runs its own loop.
		while heartbeat == hb do
			cull()
			task.wait(V.CullInterval)
		end
	end)
end

-- Cleanup: stops the step / cull loop and tag tracking, destroys every visual, including detached sinking and
-- fading-out ones (T104: nothing leaks), and leaves shell prompts enabled (the server's default).
function NodeVisuals.stop()
	if not started then
		return
	end
	started = false
	local hb = heartbeat
	heartbeat = nil
	if hb then
		hb:Disconnect()
	end
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	local unsub = unsubStats
	unsubStats = nil
	if unsub then
		unsub()
	end
	for anchor, e in tracked do
		tracked[anchor] = nil
		unbuild(e)
		setPrompt(e, true)
	end
	for _, s in sinking do
		s.model:Destroy()
	end
	table.clear(sinking)
	for _, f in fadingOut do
		f.model:Destroy()
	end
	table.clear(fadingOut)
end

return NodeVisuals
