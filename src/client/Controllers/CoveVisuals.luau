--!strict
-- Client-only cove visuals (GDD 3.5, 3.6, 8, 12.7):
--  * residents floating around each CovePlot pool (from the plot attribute Residents), built only near the camera;
--  * a pending-pearls billboard on every clam, and the clam prompt enabled locally for the plot owner only;
--    the owner's own press of that prompt plays pearl_collect when pearls are pending (T54; AutoCollect and
--    shell nodes on the flats never come through here, so they stay silent);
--  * the pool SplashPrompt enabled locally only on other players' owned plots (GDD 3.9);
--  * carried Glims following every player in bubbles (from the Player attribute Bucket);
--  * decor motion (T114, client only): Models tagged DecorShapes.Motion.SpinTag (the Wonder carousel top) turn round
--    their pivot at graphics level >= SpinMinQuality when near the camera; parts tagged BlinkTag (the Wonder
--    lighthouse lamp) blink. These are local CFrame / light writes on server-built decor; the server never animates.
--  * Glim statues (T116): a statue-painted GlimBuilder model on every pedestal Top tagged Config.Statues.Tag.
--  * cove upgrades (T120): annex detail cull on other players' plots, night lamps, cascade water shimmer.
-- One Heartbeat connection animates residents, followers and decor. Every visual lives in Workspace.CoveVisuals.
local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Format = require(Shared:WaitForChild("Format"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local StatueInfo = require(Shared:WaitForChild("StatueInfo"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Fx = require(Lib:WaitForChild("Fx"))
local GlimBuilder = require(Lib:WaitForChild("GlimBuilder"))
local GlimFx = require(Lib:WaitForChild("GlimFx"))
local Sound = require(Lib:WaitForChild("Sound"))
local Quality = require(Lib:WaitForChild("Quality"))

local MOTION = Config.DecorShapes.Motion

local function material(name: string): Enum.Material
	local ok, value = pcall(function(): any
		return (Enum.Material :: any)[name]
	end)
	return if ok and typeof(value) == "EnumItem" then value :: any else Enum.Material.SmoothPlastic
end

local LIT_MATERIAL = material(Config.DecorShapes.GlowMaterial)
local DARK_MATERIAL = material(MOTION.BlinkOffMaterial)

local V = Config.Visuals
local L = V.Look
local P = V.Plot
local FL = V.Follower

local TAG = "CovePlot"
local FOLDER_NAME = "CoveVisuals"
local SEPARATOR = ","
local SPLASH_PROMPT = "SplashPrompt"
local CLAM_PROMPT = "CollectPrompt" -- PROMPT_NAME in server/Services/CoveService

local localPlayer = Players.LocalPlayer

type Slot = {
	key: string,
	model: Model?,
	pos: Vector3,
	facing: Vector3,
	phase: number,
	fx: (() -> ())?, -- GlimFx aura cleanup (T156), nil for residents without an aura
}

type PlotEntry = {
	model: Model,
	pool: BasePart?,
	clam: BasePart?,
	gui: BillboardGui?,
	label: TextLabel?,
	conns: { RBXScriptConnection },
	hooked: { [ProximityPrompt]: boolean }, -- clam prompts whose Triggered is connected (once each)
	slots: { [number]: Slot },
	built: boolean,
	alive: boolean,
}

type Follower = {
	key: string,
	holder: Model,
	bubble: Part,
	glim: Model?,
	pos: Vector3,
	facing: Vector3,
	phase: number,
	alive: boolean,
	ground: number?, -- last ground Y under this follower (T73)
	rayAt: number, -- os.clock() of the last ground ray (throttles remote players' followers)
	rayStep: number, -- Heartbeat step id of the last ground ray (local player: at most one ray per frame)
}

type PlayerEntry = {
	player: Player,
	conns: { RBXScriptConnection },
	root: BasePart?,
	humanoid: Humanoid?,
	list: { Follower },
	charGen: number,
	alive: boolean,
}

-- Spinning decor (T114): parts with their offsets from the server pivot (captured as they replicate, unspun).
type Spinner = {
	pivot: CFrame,
	parts: { BasePart },
	offsets: { CFrame },
	conn: RBXScriptConnection,
}

local CoveVisuals = {}

local spinners: { [Instance]: Spinner } = {}
local blinkers: { [BasePart]: boolean } = {}
local spinOn = false -- graphics level >= MOTION.SpinMinQuality
local blinkLit = true
local spinParts: { BasePart } = {} -- reused BulkMoveTo buffers
local spinFrames: { CFrame } = {}

local plots: { [Model]: PlotEntry } = {}
local people: { [Player]: PlayerEntry } = {}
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

local function trim(s: string): string
	return (string.match(s, "^%s*(.-)%s*$")) or ""
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function bob(now: number, phase: number): Vector3
	return Vector3.new(0, math.sin((now + phase) * L.BobRate) * V.BobHeight, 0)
end

local function accentOf(key: string): Color3
	local speciesId, variantId = GlimInfo.split(key)
	local _, accent = GlimBuilder.colors(speciesId, variantId)
	return accent
end

-- Runs add / remove for every instance tagged `tag` as it comes and goes (session-long, like start()).
local function watchTag(tag: string, add: (Instance) -> (), remove: (Instance) -> ())
	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(remove)
	for _, inst in CollectionService:GetTagged(tag) do
		add(inst)
	end
end

-- Logs (once, at start) when graphics level changes cannot be watched; `what` names the feature in the warning.
local function watchQuality(fn: () -> (), what: string)
	local _, err = Quality.onChanged(fn)
	if err then
		warn(`[CoveVisuals] {what}graphics level changes not watched: {err}`)
	end
end

-- World Y of the top face of a (possibly rotated) part.
local function topY(part: BasePart): number
	local cf = part.CFrame
	local s = part.Size / 2
	local half = math.abs(cf.RightVector.Y) * s.X + math.abs(cf.UpVector.Y) * s.Y + math.abs(cf.LookVector.Y) * s.Z
	return part.Position.Y + half
end

-- Residents ---------------------------------------------------------------------------------

-- Slot keys 1..P.Slots; empty entries stay "" so slot positions are preserved.
local function residentKeys(model: Model): { string }
	local out: { string } = {}
	local raw = model:GetAttribute("Residents")
	if type(raw) ~= "string" then
		return out
	end
	local parts = string.split(raw, SEPARATOR)
	for i = 1, math.min(#parts, P.Slots) do
		out[i] = trim(parts[i])
	end
	return out
end

local function removeSlot(e: PlotEntry, i: number)
	local slot = e.slots[i]
	if slot == nil then
		return
	end
	e.slots[i] = nil
	local fx = slot.fx
	slot.fx = nil
	if fx then
		fx()
	end
	local m = slot.model
	slot.model = nil
	if m then
		m:Destroy()
	end
end

local function addSlot(e: PlotEntry, i: number, key: string, pool: BasePart, burst: boolean)
	local a = math.rad((i - 1) * P.SlotAngle)
	local out = Vector3.new(math.cos(a), 0, math.sin(a))
	local c = pool.Position
	local pos = Vector3.new(c.X, topY(pool) + P.Lift, c.Z) + out * Config.Cove.ResidentRadius
	local slot: Slot =
		{ key = key, model = nil, pos = pos, facing = out, phase = rng:NextNumber(0, L.BobPhaseMax), fx = nil }
	e.slots[i] = slot
	if burst then
		Fx.burst(pos, accentOf(key), P.BurstCount)
	end
	local speciesId, variantId = GlimInfo.split(key)
	task.spawn(function()
		local ok, result = pcall(GlimBuilder.build, speciesId, variantId, V.ResidentScale)
		if not ok then
			warn(`[CoveVisuals] resident build failed for {key}: {tostring(result)}`)
			return
		end
		if e.slots[i] ~= slot or not e.built or not e.alive then
			result:Destroy()
			return
		end
		result:PivotTo(CFrame.lookAt(pos, pos + out))
		result.Parent = getFolder()
		slot.model = result
		slot.fx = GlimFx.attach(result, key, V.ResidentScale)
	end)
end

-- Brings the built slots in line with the Residents attribute; only changed slots are rebuilt.
local function syncResidents(e: PlotEntry, burst: boolean)
	local pool = e.pool
	if not e.built or pool == nil then
		return
	end
	local keys = residentKeys(e.model)
	for i = 1, P.Slots do
		local key = keys[i] or ""
		local slot = e.slots[i]
		if slot and slot.key == key then
			continue
		end
		removeSlot(e, i)
		if key ~= "" then
			addSlot(e, i, key, pool, burst)
		end
	end
end

local function buildResidents(e: PlotEntry)
	if e.built then
		return
	end
	e.built = true
	syncResidents(e, false)
end

local function unbuildResidents(e: PlotEntry)
	if not e.built then
		return
	end
	e.built = false
	for i = 1, P.Slots do
		removeSlot(e, i)
	end
end

-- Clam billboard and owner-only prompt ---------------------------------------------------

local function ownerId(e: PlotEntry): number
	local owner = e.model:GetAttribute("OwnerUserId")
	return if type(owner) == "number" then owner else 0
end

-- Splash prompt (GDD 3.9): only on another player's owned pool.
local function applySplash(e: PlotEntry)
	local pool = e.pool
	if pool == nil then
		return
	end
	local prompt = pool:FindFirstChild(SPLASH_PROMPT)
	if prompt and prompt:IsA("ProximityPrompt") then
		local owner = ownerId(e)
		prompt.Enabled = owner ~= 0 and owner ~= localPlayer.UserId
	end
end

local function isMine(e: PlotEntry): boolean
	local owner = ownerId(e)
	return owner ~= 0 and owner == localPlayer.UserId
end

-- The value the clam billboard shows (plot attribute Pending, set by the server).
local function pendingOf(e: PlotEntry): number
	local pending = e.model:GetAttribute("Pending")
	return if type(pending) == "number" then pending else 0
end

-- The owner's own clam press: pearl_collect once per press (HoldDuration 0, so each Triggered is one press),
-- nothing when empty. Triggered fires here before the server collects, so Pending still holds the amount.
-- Positional at the clam: SoundLib's position path is one invisible anchored part + AudioEmitter per play
-- (the same path ability sounds use), cheap for a sound that plays at most once per press.
local function onClamTriggered(e: PlotEntry, who: Player)
	if who ~= localPlayer or not e.alive or not isMine(e) then
		return
	end
	if pendingOf(e) < 1 then
		return
	end
	local clam = e.clam
	Sound.play(P.ClamSound, if clam then { position = clam.Position } else nil)
end

local function hookClamPrompt(e: PlotEntry, prompt: ProximityPrompt)
	if prompt.Name ~= CLAM_PROMPT or e.hooked[prompt] then
		return
	end
	e.hooked[prompt] = true
	table.insert(e.conns, prompt.Triggered:Connect(function(who: Player)
		onClamTriggered(e, who)
	end))
end

local function applyPrompt(e: PlotEntry)
	applySplash(e)
	local clam = e.clam
	if clam == nil then
		return
	end
	local mine = isMine(e)
	for _, child in clam:GetChildren() do
		if child:IsA("ProximityPrompt") then
			child.Enabled = mine
			hookClamPrompt(e, child)
		end
	end
end

local function applyClam(e: PlotEntry)
	local gui = e.gui
	local label = e.label
	if gui == nil or label == nil then
		return
	end
	label.Text = Format.number(pendingOf(e)) .. P.PendingSuffix
	gui.Enabled = ownerId(e) ~= 0
end

local function makeClamGui(clam: BasePart): (BillboardGui, TextLabel)
	local gui = Instance.new("BillboardGui")
	gui.Name = "ClamCounter"
	gui.Size = UDim2.fromOffset(P.ClamGuiSize.X, P.ClamGuiSize.Y)
	gui.StudsOffset = P.ClamGuiOffset
	gui.MaxDistance = P.ClamGuiMaxDistance
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.Adornee = clam
	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Config.Ui.Font
	label.TextScaled = true
	label.TextColor3 = P.ClamText
	label.Text = ""
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = P.ClamStroke
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Parent = label
	label.Parent = gui
	gui.Parent = getFolder()
	return gui, label
end

-- Plot tracking ----------------------------------------------------------------------------

local function attachPlot(e: PlotEntry)
	local model = e.model
	local poolInst = model:WaitForChild("Pool", P.ChildWait)
	local clamInst = model:WaitForChild("Clam", P.ChildWait)
	if not e.alive then
		return
	end
	if poolInst and poolInst:IsA("BasePart") then
		e.pool = poolInst
		table.insert(e.conns, poolInst.ChildAdded:Connect(function(child: Instance)
			if child.Name == SPLASH_PROMPT and child:IsA("ProximityPrompt") then
				applySplash(e)
			end
		end))
	else
		warn(`[CoveVisuals] {model:GetFullName()} has no Pool part`)
	end
	if clamInst and clamInst:IsA("BasePart") then
		e.clam = clamInst
		local gui, label = makeClamGui(clamInst)
		e.gui = gui
		e.label = label
		table.insert(e.conns, clamInst.ChildAdded:Connect(function(child: Instance)
			if child:IsA("ProximityPrompt") then
				applyPrompt(e)
			end
		end))
	else
		warn(`[CoveVisuals] {model:GetFullName()} has no Clam part`)
	end

	table.insert(e.conns, model:GetAttributeChangedSignal("Residents"):Connect(function()
		syncResidents(e, true)
	end))
	table.insert(e.conns, model:GetAttributeChangedSignal("Pending"):Connect(function()
		applyClam(e)
	end))
	table.insert(e.conns, model:GetAttributeChangedSignal("OwnerUserId"):Connect(function()
		applyClam(e)
		applyPrompt(e)
	end))
	applyClam(e)
	applyPrompt(e)
end

local function trackPlot(inst: Instance)
	if not inst:IsA("Model") or plots[inst] ~= nil then
		return
	end
	local e: PlotEntry = {
		model = inst,
		pool = nil,
		clam = nil,
		gui = nil,
		label = nil,
		conns = {},
		hooked = {},
		slots = {},
		built = false,
		alive = true,
	}
	plots[inst] = e
	task.spawn(attachPlot, e)
end

local function untrackPlot(inst: Instance)
	if not inst:IsA("Model") then
		return
	end
	local e = plots[inst]
	if e == nil then
		return
	end
	plots[inst] = nil
	e.alive = false
	for _, c in e.conns do
		c:Disconnect()
	end
	table.clear(e.conns)
	table.clear(e.hooked)
	unbuildResidents(e)
	local gui = e.gui
	e.gui = nil
	e.label = nil
	if gui then
		gui:Destroy()
	end
end

local function cullPlots()
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	local origin = camera.CFrame.Position
	for _, e in plots do
		local pool = e.pool
		local near = pool ~= nil and pool.Parent ~= nil and (pool.Position - origin).Magnitude <= V.PlotRadius
		if near then
			buildResidents(e)
		else
			unbuildResidents(e)
		end
	end
end

-- Followers --------------------------------------------------------------------------------

local function bucketKeys(player: Player): { string }
	local out: { string } = {}
	local raw = player:GetAttribute("Bucket")
	if type(raw) ~= "string" then
		return out
	end
	for _, part in string.split(raw, SEPARATOR) do
		if #out >= V.MaxFollowers then
			break
		end
		local key = trim(part)
		if key ~= "" then
			table.insert(out, key)
		end
	end
	return out
end

-- Colour of the player's Bubble cosmetic row (GDD 5.6); FL.BubbleColor when Cosmetics or the id is unknown.
local function bubbleColor(player: Player): Color3
	local id = player:GetAttribute("Bubble")
	local rows = (Config :: any).Cosmetics
	if type(id) == "string" and id ~= "" and type(rows) == "table" then
		for _, row in rows do
			if type(row) == "table" and row.Id == id and typeof(row.Color) == "Color3" then
				return row.Color
			end
		end
	end
	return FL.BubbleColor
end

local function destroyFollower(f: Follower)
	f.alive = false
	f.glim = nil
	f.holder:Destroy()
end

local function clearFollowers(pe: PlayerEntry)
	for _, f in pe.list do
		destroyFollower(f)
	end
	table.clear(pe.list)
end

-- Height of the character's feet (bottom of the root minus HipHeight).
local function feetY(root: BasePart, humanoid: Humanoid?): number
	local hip = if humanoid then humanoid.HipHeight else 0
	return root.Position.Y - root.Size.Y / 2 - hip
end

-- Ground rays only hit the map folder (Geometry.root: island, zones, plots). RespectCanCollide skips kelp, client
-- water, nodes and characters. One RaycastParams, refreshed only when the folder instance changes.
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Include
rayParams.RespectCanCollide = true
local rayWorld: Instance? = nil
-- T122: the ray casts in Config.CoveUpgrades.RayGroup, which the server sets not to collide with the invisible cove
-- upgrade colliders (ColliderGroup), so followers never land on top of them. Applied once the group has replicated.
local rayGroupSet = false

local function applyRayGroup()
	if rayGroupSet then
		return
	end
	local group = Config.CoveUpgrades.RayGroup
	local ok, registered = pcall(function()
		return PhysicsService:IsCollisionGroupRegistered(group)
	end)
	if ok and registered then
		rayParams.CollisionGroup = group
		rayGroupSet = true
	end
end
-- Id of the upcoming Heartbeat step. Signal handlers (spawns) run before that frame's Heartbeat, so a ray stamped
-- with this id at spawn and the ray of the following step share one frame.
local stepId = 0

local function groundAt(x: number, z: number, fromY: number): number
	local world = Workspace:FindFirstChild("World")
	if world ~= rayWorld then
		rayWorld = world
		rayParams.FilterDescendantsInstances = if world then { world } else {}
	end
	if world then
		applyRayGroup()
		local hit = Workspace:Raycast(Vector3.new(x, fromY + FL.RayUp, z), Vector3.new(0, -FL.RayDepth, 0), rayParams)
		if hit then
			return hit.Position.Y
		end
	end
	-- NOTE: folder missing or nothing streamed in under this X/Z: use the designed ground height instead.
	return ZoneUtil.groundY(x, z)
end

-- True while the humanoid is jumping, falling or swimming (followers may then rise with the player).
local function airborne(humanoid: Humanoid?): boolean
	if humanoid == nil then
		return false
	end
	if humanoid.FloorMaterial == Enum.Material.Air then
		return true
	end
	local state = humanoid:GetState()
	return state == Enum.HumanoidStateType.Swimming
		or state == Enum.HumanoidStateType.Jumping
		or state == Enum.HumanoidStateType.Freefall
end

-- Follower height at X/Z: own ground + Lift; while airborne/swimming, never below the player's feet + Lift.
local function followY(ground: number, feet: number, air: boolean): number
	local y = ground + FL.Lift
	if air then
		y = math.max(feet + FL.Lift, y)
	end
	return y
end

local function makeFollower(pe: PlayerEntry, key: string, pos: Vector3): Follower
	local holder = Instance.new("Model")
	holder.Name = "Follower"
	local d = FL.BubbleDiameter
	local bubble = Instance.new("Part")
	bubble.Name = "Bubble"
	bubble.Shape = Enum.PartType.Ball
	bubble.Size = Vector3.new(d, d, d)
	bubble.Color = bubbleColor(pe.player)
	bubble.Material = Enum.Material.Glass
	bubble.Transparency = FL.BubbleTransparency
	bubble.Anchored = true
	bubble.CanCollide = false
	bubble.CanTouch = false
	bubble.CanQuery = false
	bubble.CastShadow = false
	bubble.CFrame = CFrame.new(pos)
	bubble.Parent = holder
	holder.PrimaryPart = bubble
	holder.Parent = getFolder()

	local f: Follower = {
		key = key,
		holder = holder,
		bubble = bubble,
		glim = nil,
		pos = pos,
		facing = Vector3.new(0, 0, -1),
		phase = rng:NextNumber(0, L.BobPhaseMax),
		alive = true,
		ground = nil,
		rayAt = -math.huge,
		rayStep = -1,
	}
	Fx.burst(pos, accentOf(key), FL.BurstCount)

	local speciesId, variantId = GlimInfo.split(key)
	task.spawn(function()
		local ok, result = pcall(GlimBuilder.build, speciesId, variantId, V.FollowerScale)
		if not ok then
			warn(`[CoveVisuals] follower build failed for {key}: {tostring(result)}`)
			return
		end
		if not f.alive then
			result:Destroy()
			return
		end
		result:PivotTo(CFrame.lookAt(f.pos, f.pos + f.facing))
		result.Parent = holder
		f.glim = result
	end)
	return f
end

-- Rebuilds the follower list from the Bucket attribute; unchanged leading/same-index entries are kept.
local function syncFollowers(pe: PlayerEntry)
	local root = pe.root
	if root == nil or not pe.alive then
		clearFollowers(pe)
		return
	end
	local keys = bucketKeys(pe.player)
	local old = pe.list
	local list: { Follower } = {}
	local kept: { [Follower]: boolean } = {}
	local rootPos = root.Position
	local feet = feetY(root, pe.humanoid)
	local air = airborne(pe.humanoid)
	for i, key in keys do
		local f = old[i]
		if f and f.key == key then
			list[i] = f
			kept[f] = true
		else
			local prev = list[i - 1]
			-- Spawn at the previous follower's X/Z (or the root's), but at the height of the ground under
			-- that X/Z + Lift (T73), never at a height inherited from another follower.
			local base = if prev then prev.pos else rootPos
			local ground = groundAt(base.X, base.Z, feet)
			local spawnAt = Vector3.new(base.X, followY(ground, feet, air), base.Z)
			local nf = makeFollower(pe, key, spawnAt)
			-- Keep the spawn ray so the next step reuses it (one ray per frame / per RayInterval).
			nf.ground = ground
			nf.rayAt = os.clock()
			nf.rayStep = stepId
			list[i] = nf
		end
	end
	for _, f in old do
		if not kept[f] then
			destroyFollower(f)
		end
	end
	pe.list = list
end

local function recolor(pe: PlayerEntry)
	local color = bubbleColor(pe.player)
	for _, f in pe.list do
		f.bubble.Color = color
	end
end

local function onCharacter(pe: PlayerEntry, character: Model)
	pe.charGen += 1
	local gen = pe.charGen
	pe.root = nil
	pe.humanoid = nil
	clearFollowers(pe)
	task.spawn(function()
		local root = character:WaitForChild("HumanoidRootPart", FL.RootWait)
		local humanoid = character:WaitForChild("Humanoid", FL.RootWait)
		if pe.charGen ~= gen or not pe.alive then
			return
		end
		if root == nil or not root:IsA("BasePart") then
			return
		end
		pe.root = root
		pe.humanoid = if humanoid and humanoid:IsA("Humanoid") then humanoid else nil
		syncFollowers(pe)
	end)
end

local function trackPlayer(player: Player)
	if people[player] ~= nil then
		return
	end
	local pe: PlayerEntry = {
		player = player,
		conns = {},
		root = nil,
		humanoid = nil,
		list = {},
		charGen = 0,
		alive = true,
	}
	people[player] = pe
	table.insert(pe.conns, player:GetAttributeChangedSignal("Bucket"):Connect(function()
		syncFollowers(pe)
	end))
	table.insert(pe.conns, player:GetAttributeChangedSignal("Bubble"):Connect(function()
		recolor(pe)
	end))
	table.insert(pe.conns, player.CharacterAdded:Connect(function(character: Model)
		onCharacter(pe, character)
	end))
	table.insert(pe.conns, player.CharacterRemoving:Connect(function()
		pe.charGen += 1
		pe.root = nil
		pe.humanoid = nil
		clearFollowers(pe)
	end))
	local character = player.Character
	if character then
		onCharacter(pe, character)
	end
end

local function untrackPlayer(player: Player)
	local pe = people[player]
	if pe == nil then
		return
	end
	people[player] = nil
	pe.alive = false
	pe.charGen += 1
	for _, c in pe.conns do
		c:Disconnect()
	end
	table.clear(pe.conns)
	pe.root = nil
	pe.humanoid = nil
	clearFollowers(pe)
end

-- Decor motion (T114) ------------------------------------------------------------------------

local function addSpinPart(s: Spinner, d: Instance)
	if d:IsA("BasePart") and table.find(s.parts, d) == nil then
		table.insert(s.parts, d)
		table.insert(s.offsets, s.pivot:ToObjectSpace(d.CFrame))
	end
end

-- Puts every part of `s` back at its unspun server CFrame.
local function restSpinner(s: Spinner)
	for i, p in s.parts do
		if p.Parent ~= nil then
			p.CFrame = s.pivot * s.offsets[i]
		end
	end
end

local function trackSpinner(inst: Instance)
	if spinners[inst] ~= nil or not inst:IsA("Model") then
		return
	end
	local s: Spinner = {
		pivot = inst.WorldPivot,
		parts = {},
		offsets = {},
		conn = inst.DescendantAdded:Connect(function(d: Instance)
			local entry = spinners[inst]
			if entry then
				addSpinPart(entry, d)
			end
		end),
	}
	spinners[inst] = s
	for _, d in inst:GetDescendants() do
		addSpinPart(s, d)
	end
end

local function untrackSpinner(inst: Instance)
	local s = spinners[inst]
	if s then
		s.conn:Disconnect()
		spinners[inst] = nil
	end
end

local function applyBlink(part: BasePart)
	part.Material = if blinkLit then LIT_MATERIAL else DARK_MATERIAL
	local light = part:FindFirstChildOfClass("PointLight")
	if light then
		light.Enabled = blinkLit
	end
end

local function trackBlinker(inst: Instance)
	if inst:IsA("BasePart") then
		blinkers[inst] = true
		applyBlink(inst)
	end
end

local function untrackBlinker(inst: Instance)
	if inst:IsA("BasePart") then
		blinkers[inst] = nil
	end
end

local function refreshSpinQuality()
	local on = Quality.level() >= MOTION.SpinMinQuality
	if on == spinOn then
		return
	end
	spinOn = on
	if not on then
		for _, s in spinners do
			restSpinner(s)
		end
	end
end

local function stepDecor(now: number)
	local lit = now % (MOTION.BlinkOn + MOTION.BlinkOff) < MOTION.BlinkOn
	if lit ~= blinkLit then
		blinkLit = lit
		for part in blinkers do
			applyBlink(part)
		end
	end
	if not spinOn or next(spinners) == nil then
		return
	end
	local camera = Workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else nil
	local turn = CFrame.Angles(0, math.rad(MOTION.SpinSpeed) * now, 0)
	table.clear(spinParts)
	table.clear(spinFrames)
	for _, s in spinners do
		if eye ~= nil and (s.pivot.Position - eye).Magnitude > MOTION.SpinMaxDistance then
			continue
		end
		local frame = s.pivot * turn
		for i, p in s.parts do
			if p.Parent ~= nil then
				table.insert(spinParts, p)
				table.insert(spinFrames, frame * s.offsets[i])
			end
		end
	end
	if #spinParts > 0 then
		Workspace:BulkMoveTo(spinParts, spinFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local function startDecorMotion()
	watchTag(MOTION.SpinTag, trackSpinner, untrackSpinner)
	watchTag(MOTION.BlinkTag, trackBlinker, untrackBlinker)
	spinOn = Quality.level() >= MOTION.SpinMinQuality
	watchQuality(refreshSpinQuality, "")
end

-- Glim statues (T116) ------------------------------------------------------------------------
-- The server builds a pedestal whose Top part is tagged Statues.Tag with the species / variant attributes. Here the
-- Glim is built on it with GlimBuilder at Statues.Scale (graphics >= FullQuality; a Placeholder ball below), every
-- part painted in the variant's statue Look so it reads as a statue. Static: nothing animates.

local ST = Config.Statues

type Statue = { model: Model?, full: boolean, token: number }

local statues: { [BasePart]: Statue } = {}

local function paintStatue(model: Model, look: StatueInfo.Look)
	local mat = material(look.Material)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = false
			d.Material = mat
			d.Color = look.Color
			d.Reflectance = 0
			if d:IsA("MeshPart") then
				d.TextureID = ""
			end
		end
	end
end

local function placeholder(): Model
	local model = Instance.new("Model")
	local ball = Instance.new("Part")
	ball.Name = "Body"
	ball.Shape = Enum.PartType.Ball
	ball.Size = Vector3.new(ST.Placeholder, ST.Placeholder, ST.Placeholder)
	ball.TopSurface = Enum.SurfaceType.Smooth
	ball.BottomSurface = Enum.SurfaceType.Smooth
	ball.CastShadow = false
	ball.Parent = model
	model.PrimaryPart = ball
	return model
end

local function buildStatue(top: BasePart, s: Statue)
	local old = s.model
	if old then
		old:Destroy()
		s.model = nil
	end
	local speciesId = top:GetAttribute(ST.SpeciesAttribute)
	local variantId = top:GetAttribute(ST.VariantAttribute)
	if type(speciesId) ~= "string" or type(variantId) ~= "string" then
		return
	end
	s.full = Quality.level() >= ST.FullQuality
	s.token += 1
	local token = s.token
	-- GlimBuilder may yield while a mesh loads: drop the result if the pedestal left or a newer build started.
	local model = if s.full then GlimBuilder.build(speciesId, variantId, ST.Scale) else placeholder()
	if statues[top] ~= s or s.token ~= token or top.Parent == nil then
		model:Destroy()
		return
	end
	model.Name = "Statue"
	paintStatue(model, StatueInfo.look(variantId))
	-- Stand the model's bounding-box bottom on the Top surface, facing the pedestal's front (-Z).
	local pivot = model:GetPivot()
	local box, size = model:GetBoundingBox()
	local bottom = pivot:PointToObjectSpace(box.Position).Y - size.Y / 2
	model:PivotTo(top.CFrame * CFrame.new(0, top.Size.Y / 2 - bottom, 0))
	model.Parent = getFolder()
	s.model = model
end

local function trackStatue(inst: Instance)
	if not inst:IsA("BasePart") or statues[inst] ~= nil then
		return
	end
	local s: Statue = { model = nil, full = false, token = 0 }
	statues[inst] = s
	task.spawn(function()
		local ok, err = pcall(buildStatue, inst, s)
		if not ok then
			warn(`[CoveVisuals] statue build failed: {tostring(err)}`)
		end
	end)
end

local function untrackStatue(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	local s = statues[inst]
	if s then
		statues[inst] = nil
		local model = s.model
		if model then
			model:Destroy()
		end
	end
end

-- Graphics level changed: rebuild the statues whose detail level (full Glim / placeholder) no longer matches.
local function refreshStatueQuality()
	local full = Quality.level() >= ST.FullQuality
	for top, s in statues do
		if s.full ~= full then
			task.spawn(function()
				local ok, err = pcall(buildStatue, top, s)
				if not ok then
					warn(`[CoveVisuals] statue rebuild failed: {tostring(err)}`)
				end
			end)
		end
	end
end

local function startStatues()
	watchTag(ST.Tag, trackStatue, untrackStatue)
	watchQuality(refreshStatueQuality, "statue ")
end

-- Cove upgrades (T120) -----------------------------------------------------------------------
-- The server builds the shown upgrade levels into each plot (World/CoveUpgradeBuilder); here, client only:
--  * annex detail Models (DetailTag) on OTHER players' plots are hidden below DetailMinQuality (local Transparency,
--    lights off), like the kelp detail cull; the owner always sees their own;
--  * night lamps (NightLampTag) switch to LampNightMaterial + PointLight at night, LampDayMaterial by day;
--  * water parts (ShimmerTag, cascade pool) wave their Transparency by +-Shimmer.Amplitude near the camera at
--    graphics >= Shimmer.MinQuality.

local CU = Config.CoveUpgrades
local SHIMMER = CU.Shimmer
local LAMP_DAY = material(CU.LampDayMaterial)
local LAMP_NIGHT = material(CU.LampNightMaterial)
local HIDDEN_ALPHA = 1

type Detail = { conns: { RBXScriptConnection }, plot: Model? }
type Shimmer = { base: number, phase: number }

local details: { [Instance]: Detail } = {}
local hiddenParts: { [BasePart]: number } = {} -- part -> its own Transparency while hidden
local lamps: { [BasePart]: boolean } = {}
local shimmers: { [BasePart]: Shimmer } = {}
local shimmerCount = 0
local lampsNight = false
local shimmerOn = false

-- The CovePlot model holding `inst`, or nil.
local function plotOf(inst: Instance): Model?
	local node = inst.Parent
	while node ~= nil do
		if node:IsA("Model") and CollectionService:HasTag(node, TAG) then
			return node
		end
		node = node.Parent
	end
	return nil
end

local function applyLamp(part: BasePart)
	local lit = lampsNight and hiddenParts[part] == nil
	part.Material = if lampsNight then LAMP_NIGHT else LAMP_DAY
	local light = part:FindFirstChildOfClass("PointLight")
	if light then
		light.Enabled = lit
	end
end

local function detailHidden(d: Detail): boolean
	local plot = d.plot
	if plot ~= nil and plot:GetAttribute("OwnerUserId") == localPlayer.UserId then
		return false
	end
	return Quality.level() < CU.DetailMinQuality
end

local function setPartHidden(part: BasePart, hide: boolean)
	local saved = hiddenParts[part]
	if hide and saved == nil then
		hiddenParts[part] = part.Transparency
		part.Transparency = HIDDEN_ALPHA
	elseif not hide and saved ~= nil then
		hiddenParts[part] = nil
		part.Transparency = saved
	end
	if lamps[part] then
		applyLamp(part)
	end
end

local function applyDetail(inst: Instance, d: Detail)
	local hide = detailHidden(d)
	for _, p in inst:GetDescendants() do
		if p:IsA("BasePart") then
			setPartHidden(p, hide)
		end
	end
end

local function untrackDetail(inst: Instance)
	local d = details[inst]
	if d == nil then
		return
	end
	details[inst] = nil
	for _, c in d.conns do
		c:Disconnect()
	end
	for _, p in inst:GetDescendants() do
		if p:IsA("BasePart") then
			setPartHidden(p, false)
		end
	end
end

local function trackDetail(inst: Instance)
	if details[inst] ~= nil then
		return
	end
	local d: Detail = { conns = {}, plot = plotOf(inst) }
	details[inst] = d
	table.insert(
		d.conns,
		inst.DescendantAdded:Connect(function(p: Instance)
			if p:IsA("BasePart") then
				setPartHidden(p, detailHidden(d))
			end
		end)
	)
	local plot = d.plot
	if plot then
		table.insert(
			d.conns,
			plot:GetAttributeChangedSignal("OwnerUserId"):Connect(function()
				applyDetail(inst, d)
			end)
		)
	end
	-- Destroyed with its track Model on a rebuild: the tag-removed signal does not always fire for that.
	table.insert(
		d.conns,
		inst.Destroying:Connect(function()
			untrackDetail(inst)
		end)
	)
	applyDetail(inst, d)
end

local function trackLamp(inst: Instance)
	if inst:IsA("BasePart") then
		lamps[inst] = true
		applyLamp(inst)
	end
end

local function untrackLamp(inst: Instance)
	if inst:IsA("BasePart") then
		lamps[inst] = nil
	end
end

local function trackShimmer(inst: Instance)
	if not inst:IsA("BasePart") or shimmers[inst] ~= nil then
		return
	end
	shimmerCount += 1
	shimmers[inst] = { base = inst.Transparency, phase = shimmerCount * SHIMMER.PhaseStep }
end

local function untrackShimmer(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	local s = shimmers[inst]
	if s then
		shimmers[inst] = nil
		inst.Transparency = s.base
	end
end

local function refreshLamps()
	local night = WorldClock.isNight()
	if night == lampsNight then
		return
	end
	lampsNight = night
	for part in lamps do
		applyLamp(part)
	end
end

local function refreshUpgradeQuality()
	for inst, d in details do
		applyDetail(inst, d)
	end
	local on = Quality.level() >= SHIMMER.MinQuality
	if on ~= shimmerOn then
		shimmerOn = on
		if not on then
			for part, s in shimmers do
				part.Transparency = s.base
			end
		end
	end
end

local function stepShimmer(now: number)
	if not shimmerOn or next(shimmers) == nil then
		return
	end
	local camera = Workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else nil
	for part, s in shimmers do
		if eye ~= nil and (part.Position - eye).Magnitude > SHIMMER.MaxDistance then
			continue
		end
		local wave = SHIMMER.Amplitude * math.sin(now * SHIMMER.Speed + s.phase)
		part.Transparency = math.clamp(s.base + wave, 0, 1)
	end
end

local function startCoveUpgrades()
	lampsNight = WorldClock.isNight()
	shimmerOn = Quality.level() >= SHIMMER.MinQuality
	watchTag(CU.NightLampTag, trackLamp, untrackLamp)
	watchTag(CU.DetailTag, trackDetail, untrackDetail)
	watchTag(CU.ShimmerTag, trackShimmer, untrackShimmer)
	watchQuality(refreshUpgradeQuality, "cove upgrade ")
	task.spawn(function()
		while started do
			refreshLamps()
			task.wait(CU.LampCheckInterval)
		end
	end)
end

-- Animation (single Heartbeat) ---------------------------------------------------------------

local function stepFollowers(pe: PlayerEntry, now: number, alpha: number, sid: number)
	local root = pe.root
	if root == nil or root.Parent == nil or #pe.list == 0 then
		return
	end
	local feet = feetY(root, pe.humanoid)
	local air = airborne(pe.humanoid)
	local mine = pe.player == localPlayer
	local rootPos = root.Position
	local leader = Vector3.new(rootPos.X, feet + FL.Lift, rootPos.Z)
	local back = flat(-root.CFrame.LookVector)
	if back.Magnitude <= L.FaceEpsilon then
		back = Vector3.zAxis
	else
		back = back.Unit
	end
	for _, f in pe.list do
		local away = flat(f.pos - leader)
		local dir = if away.Magnitude > L.FaceEpsilon then away.Unit else back
		local target = leader + dir * V.FollowerSpacing
		-- Own ground under this follower's X/Z (T73). Local player: one ray per follower per frame; others:
		-- at most one ray per follower per RayInterval, reusing the last ground in between.
		local ground = f.ground
		local due = if mine then f.rayStep ~= sid else now - f.rayAt >= FL.RayInterval
		if ground == nil or due then
			ground = groundAt(target.X, target.Z, feet)
			f.ground = ground
			f.rayAt = now
			f.rayStep = sid
		end
		target = Vector3.new(target.X, followY(ground, feet, air), target.Z)
		local newPos = f.pos:Lerp(target, alpha)
		local toLeader = flat(leader - newPos)
		if toLeader.Magnitude > L.FaceEpsilon then
			f.facing = toLeader.Unit
		end
		f.pos = newPos
		local p = newPos + bob(now, f.phase)
		f.bubble.CFrame = CFrame.new(p)
		local glim = f.glim
		if glim then
			glim:PivotTo(CFrame.lookAt(p, p + f.facing))
		end
		leader = newPos
	end
end

local function step(dt: number)
	local now = os.clock()
	local sid = stepId
	stepId += 1
	local alpha = 1 - math.exp(-V.FollowSpeed * dt)
	for _, e in plots do
		if not e.built then
			continue
		end
		for _, slot in e.slots do
			local m = slot.model
			if m then
				local p = slot.pos + bob(now, slot.phase)
				m:PivotTo(CFrame.lookAt(p, p + slot.facing))
			end
		end
	end
	for _, pe in people do
		stepFollowers(pe, now, alpha, sid)
	end
	stepDecor(now)
	stepShimmer(now)
end

-- Read-only resident picking (T155): Glim parts stay CanQuery = false, so world raycasts never hit them. Instead the
-- ray is tested against a sphere of `radius` studs around each built resident model's pivot; returns the nearest
-- hit closer than maxDistance as { key, model, plot, slot, ownerId } (the Pick type lives in GlimCard).
function CoveVisuals.pickResident(
	ray: Ray,
	maxDistance: number,
	radius: number
): { key: string, model: Model, plot: Model, slot: number, ownerId: number }?
	local dir = ray.Direction
	if dir.Magnitude <= 0 then
		return nil
	end
	dir = dir.Unit
	local origin = ray.Origin
	local rSq = radius * radius
	local best: { key: string, model: Model, plot: Model, slot: number, ownerId: number }? = nil
	local bestT = maxDistance
	for plot, e in plots do
		if not e.built or not e.alive then
			continue
		end
		for i, slot in e.slots do
			local m = slot.model
			if m == nil or m.Parent == nil then
				continue
			end
			-- Ray vs sphere: distance along the unit ray to the first entry point (exit point when inside).
			local toCenter = m:GetPivot().Position - origin
			local along = toCenter:Dot(dir)
			local missSq = toCenter:Dot(toCenter) - along * along
			if missSq > rSq then
				continue
			end
			local half = math.sqrt(rSq - missSq)
			local t = if along - half >= 0 then along - half else along + half
			if t >= 0 and t < bestT then
				bestT = t
				best = { key = slot.key, model = m, plot = plot, slot = i, ownerId = ownerId(e) }
			end
		end
	end
	return best
end

function CoveVisuals.start()
	if started then
		return
	end
	started = true
	getFolder()

	watchTag(TAG, trackPlot, untrackPlot)

	Players.PlayerAdded:Connect(trackPlayer)
	Players.PlayerRemoving:Connect(untrackPlayer)
	for _, player in Players:GetPlayers() do
		trackPlayer(player)
	end

	startDecorMotion()
	startStatues()
	startCoveUpgrades()
	heartbeat = RunService.Heartbeat:Connect(step)

	task.spawn(function()
		while heartbeat ~= nil do
			cullPlots()
			task.wait(V.CullInterval)
		end
	end)
end

return CoveVisuals
