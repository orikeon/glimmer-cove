--!strict
-- Node spawning per zone area (GDD 3.3, 12.3, 12.7). Nodes are invisible server-owned anchor Parts
-- tagged GlimNode; the client draws the visuals. Behaviours live in src/server/Nodes/<CatchType>.luau.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local ZonesData = require(Shared:WaitForChild("Data"):WaitForChild("Zones"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local Roll = require(script.Parent.Parent:WaitForChild("Roll"))
local Geometry = require(script.Parent.Parent:WaitForChild("World"):WaitForChild("Geometry"))
local ZoneBuilder = require(script.Parent.Parent:WaitForChild("World"):WaitForChild("ZoneBuilder"))

type ZoneRow = ZonesData.Zone
type AreaRow = ZonesData.Area

export type Node = {
	Id: number,
	Zone: ZoneRow,
	Area: AreaRow,
	Kind: string,
	Part: BasePart,
	Tier: string,
	SpeciesId: string?,
	VariantId: string?,
	SpawnedAt: number,
	State: string,
	Alive: boolean,
	Consume: () -> (),
}

export type Behaviour = {
	Kind: string,
	Visible: boolean,
	create: (node: Node) -> (),
	step: ((node: Node, dt: number) -> ())?,
}

type AreaState = {
	Zone: ZoneRow,
	Area: AreaRow,
	Behaviour: Behaviour,
	Nodes: { Node }, -- alive nodes, oldest first
	NextSpawnAt: number,
}

local TAG = "GlimNode"
local FOLDER_NAME = "Nodes"
local ROOT_NAME = "HumanoidRootPart"
local TIER_GLOW = "Glow"
local TIER_PLAIN = "Plain"
local STATE_IDLE = "Idle"

local SpawnService = {}

local rng = Random.new()
local areaStates: { AreaState } = {}
local stateByArea: { [AreaRow]: AreaState } = {}
local nodeByPart: { [BasePart]: Node } = {}
local folder: Folder? = nil
local nextId = 0

local function loadBehaviours()
	local nodesFolder = script.Parent.Parent:FindFirstChild("Nodes")
	local cache: { [string]: Behaviour | false } = {}
	for _, zone in Config.Zones do
		local catchType = zone.CatchType
		local behaviour = cache[catchType]
		if behaviour == nil then
			behaviour = false
			local moduleScript = if nodesFolder then nodesFolder:FindFirstChild(catchType) else nil
			if moduleScript and moduleScript:IsA("ModuleScript") then
				local ok, result = pcall(require, moduleScript)
				if
					ok
					and type(result) == "table"
					and type(result.Kind) == "string"
					and type(result.create) == "function"
				then
					behaviour = result :: Behaviour
				else
					warn(`[SpawnService] behaviour "{catchType}" invalid: {if ok then "bad shape" else tostring(result)}`)
				end
			else
				warn(`[SpawnService] no behaviour module for catch type "{catchType}", zones skipped`)
			end
			cache[catchType] = behaviour
		end
		if behaviour then
			for _, area in zone.Areas do
				local state: AreaState = {
					Zone = zone,
					Area = area,
					Behaviour = behaviour,
					Nodes = {},
					NextSpawnAt = 0,
				}
				table.insert(areaStates, state)
				stateByArea[area] = state
			end
		end
	end
end

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local existing = workspace:FindFirstChild(FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		folder = existing
		return existing
	end
	local created = Instance.new("Folder")
	created.Name = FOLDER_NAME
	created.Parent = workspace
	folder = created
	return created
end

local function rootPositions(): { Vector3 }
	local out: { Vector3 } = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character then character:FindFirstChild(ROOT_NAME) else nil
		if root and root:IsA("BasePart") then
			table.insert(out, root.Position)
		end
	end
	return out
end

-- Half height of the visual drawn for an area's nodes (anchor cube when the area has no behaviour).
local function areaHalfHeight(area: AreaRow): number
	local state = stateByArea[area]
	if state then
		return ZoneUtil.nodeHalfHeight(state.Behaviour.Kind)
	end
	return Config.Spawn.AnchorSize / 2
end

-- Surface ray (T71). Replaces the T70 safety net, which started only RayHeight above the node and ended at the
-- planned floor: it could only LIFT, and when the real ground was lower (or the ray began inside a rock / mesa,
-- or ran before the decorators existed) it hit nothing and returned silently, so floating and buried nodes
-- were never corrected or reported. Now: only the built map (Geometry.root, CanCollide parts; nodes live in
-- Workspace.Nodes, players and the client-only water are never in it), from RayStartHeight above the designed
-- ground through the whole map, and the node rests on whatever it hits, up or down.
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Include
rayParams.RespectCanCollide = true
local warnedLift: { [AreaRow]: boolean } = {}
local warnedMiss: { [AreaRow]: boolean } = {}

local function fmt(n: number): string
	return string.format("%.2f", n)
end

-- Y of the first collidable map surface straight down at X/Z, and the ray result; nil when nothing is there.
function SpawnService.surfaceAt(x: number, z: number): (number?, RaycastResult?)
	local S = Config.Spawn
	local W = Config.World
	local top = ZoneUtil.groundY(x, z) + S.RayStartHeight
	local bottom = W.SeaFloor.Top - W.SeaFloor.Thickness - S.RayEndDepth
	rayParams.FilterDescendantsInstances = { Geometry.root() }
	local hit = workspace:Raycast(Vector3.new(x, top, z), Vector3.new(0, bottom - top, 0), rayParams)
	if hit then
		return hit.Position.Y, hit
	end
	return nil, nil
end

-- Ground under X/Z for a node of `area`: the ray hit, else (warned once per area) the designed groundY.
local function groundFor(area: AreaRow, zoneId: string, x: number, z: number): number
	local y = SpawnService.surfaceAt(x, z)
	if y then
		return y
	end
	if not warnedMiss[area] then
		warnedMiss[area] = true
		warn(
			`[SpawnService] {zoneId}/{area.Id}: surface ray hit nothing at ({fmt(x)}, {fmt(z)}); `
				.. "using ZoneUtil.groundY (world not built yet, or a hole in the map)"
		)
	end
	return (ZoneUtil.groundY(x, z))
end

local function setRest(part: BasePart, restY: number)
	part:SetAttribute(Config.Spawn.RestAttribute, restY)
end

-- Re-rests the node on the surface under its centre, up AND down. A node that sits above its rest height on
-- purpose (a rising Bubble: StartLift + rise) keeps that offset above the new rest height. Warns once per
-- area when the correction exceeds RayWarnLift (the node had been floating or buried).
function SpawnService.settle(node: Node)
	if not node.Alive then
		return
	end
	local part = node.Part
	local position = part.Position
	local surface = groundFor(node.Area, node.Zone.Id, position.X, position.Z)
	local rest = ZoneUtil.nodeRestY(surface, ZoneUtil.nodeHalfHeight(node.Kind))
	local old = part:GetAttribute(Config.Spawn.RestAttribute)
	local oldRest = if type(old) == "number" then old else position.Y
	local offset = position.Y - oldRest
	local correction = rest - oldRest
	setRest(part, rest)
	if math.abs(correction) <= Config.World.SeamEpsilon then
		return
	end
	part.Position = Vector3.new(position.X, rest + offset, position.Z)
	if math.abs(correction) > Config.Spawn.RayWarnLift and not warnedLift[node.Area] then
		warnedLift[node.Area] = true
		warn(
			`[SpawnService] {node.Zone.Id}/{node.Area.Id}: node moved {fmt(correction)} studs onto the surface at `
				.. `({fmt(position.X)}, {fmt(position.Z)}), was {if correction > 0 then "buried" else "floating"}`
		)
	end
end

-- Moves a node to a resting point from randomPoint (Lure dart). The ONLY other writer of a resting anchor's
-- Position besides spawnNode and settle, so every path records the same rest height.
-- NOTE (T71): never Position = point followed by settle: settle would read the OLD RestY, treat the height
-- difference between the old and the new spot as an intended offset and keep it (floating / buried darts).
function SpawnService.moveTo(node: Node, point: Vector3)
	if not node.Alive then
		return
	end
	node.Part.Position = point
	setRest(node.Part, point.Y)
end

-- Resting anchor centre Y of a node (RestY attribute; the anchor Y when it has none). Bubbles rise above it.
function SpawnService.restOf(node: Node): number
	local rest = node.Part:GetAttribute(Config.Spawn.RestAttribute)
	return if type(rest) == "number" then rest else node.Part.Position.Y
end

-- Removes a node without touching the area's respawn timer.
local function removeNode(node: Node)
	if not node.Alive then
		return
	end
	node.Alive = false
	nodeByPart[node.Part] = nil
	local state = stateByArea[node.Area]
	if state then
		local index = table.find(state.Nodes, node)
		if index then
			table.remove(state.Nodes, index)
		end
	end
	node.Part:Destroy()
end

-- Every alive node of every area (seabed areas keep MinSpacing across area borders, T69).
local function allNodes(): { Node }
	local out: { Node } = {}
	for _, node in nodeByPart do
		table.insert(out, node)
	end
	return out
end

-- True when the ray at X/Z lands on non-map decor (a rock, a Terraces mesa, a prop) standing more than
-- DecorTolerance above the designed ground. A node there would perch on top (rock collision boxes are
-- larger than the visible ellipsoid, so it floats) or, before T71, sit inside it.
local function onDecor(x: number, z: number, surface: number?, hit: RaycastResult?): boolean
	if surface == nil or hit == nil then
		return false
	end
	if CollectionService:HasTag(hit.Instance, Config.World.PieceTag) then
		return false
	end
	return surface - ZoneUtil.groundY(x, z) > Config.Spawn.DecorTolerance
end

-- Anchor centre at a random point of the area, resting on the surface under its own X/Z (T71): the downward
-- map ray (SpawnService.surfaceAt), which equals ZoneUtil.groundY on every map piece (see
-- ZoneUtil.groundPiece for which surface that is). halfHeight defaults to the area's node kind.
-- NOTE (T71): T70 rested the node on the highest groundY of its footprint corners; on the 14 deg bank ramp and
-- the 25 deg walk-outs that floated it 0.6 - 1.2 studs. The footprint is now only the filter that skips points
-- straddling a cliff / wall (designed corners via footprintY, decor via a ray at each corner).
function SpawnService.randomPoint(area: AreaRow, minDistanceFromPlayers: number?, halfHeight: number?): Vector3?
	local S = Config.Spawn
	local state = stateByArea[area]
	local zoneId = if state then state.Zone.Id else area.Id
	local seabed = area.Seabed == true
	local others: { Node } = if seabed then allNodes() elseif state then state.Nodes else {}
	local roots = if minDistanceFromPlayers then rootPositions() else {}
	local half = halfHeight or areaHalfHeight(area)
	local r = S.FootprintRadius
	for _ = 1, S.Attempts do
		local x = rng:NextNumber(area.MinX, area.MaxX)
		local z = rng:NextNumber(area.MinZ, area.MaxZ)
		-- Seabed areas (T69): only bare sea floor clear of walls, ramps and the plot pit.
		if seabed and ZoneUtil.seabedFloorY(x, z) == nil then
			continue
		end
		local centre, owner = ZoneUtil.groundY(x, z)
		-- Non-seabed areas: groundY falls back to the sea floor top where no zone piece / island covers the
		-- point, which would bury the node far below the area's floor. Skip those points so every land node
		-- rests on a real designed surface.
		if not seabed and owner == nil then
			continue
		end
		if ZoneUtil.footprintY(x, z) - centre > S.MaxFootprintRise then
			-- The footprint straddles a cliff or wall: the node would float beside it.
			continue
		end
		local surface, hit = SpawnService.surfaceAt(x, z)
		if onDecor(x, z, surface, hit) then
			continue
		end
		local blocked = false
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local cx, cz = x + sx * r, z + sz * r
				local cy, chit = SpawnService.surfaceAt(cx, cz)
				if onDecor(cx, cz, cy, chit) then
					blocked = true
				end
			end
		end
		if blocked then
			continue
		end
		local ground = surface or groundFor(area, zoneId, x, z)
		local point = Vector3.new(x, ZoneUtil.nodeRestY(ground, half), z)
		local ok = true
		for _, other in others do
			if other.Alive and (other.Part.Position - point).Magnitude < S.MinSpacing then
				ok = false
				break
			end
		end
		if ok and minDistanceFromPlayers then
			for _, position in roots do
				if (position - point).Magnitude < minDistanceFromPlayers then
					ok = false
					break
				end
			end
		end
		if ok then
			return point
		end
	end
	return nil
end

local function spawnNode(state: AreaState)
	local zone, area, behaviour = state.Zone, state.Area, state.Behaviour
	local point = SpawnService.randomPoint(area)
	if not point then
		return
	end

	local tier = if rng:NextNumber() < (zone.GlowChance or 0) then TIER_GLOW else TIER_PLAIN
	local speciesId: string? = nil
	local variantId: string? = nil
	if behaviour.Visible then
		local row = Roll.species(zone, area, tier)
		if not row then
			return
		end
		speciesId = row.Id
		variantId = Roll.variant(row)
	end

	nextId += 1
	local size = Config.Spawn.AnchorSize
	local part = Instance.new("Part")
	part.Name = `{zone.Id}_{area.Id}_{nextId}`
	part.Size = Vector3.new(size, size, size)
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Position = point
	-- Rest height recorded before create, so a behaviour that lifts the anchor (Bubble StartLift) keeps its
	-- offset through settle instead of having it read as the rest height and dropped.
	setRest(part, point.Y)
	part:SetAttribute("Kind", behaviour.Kind)
	part:SetAttribute("ZoneId", zone.Id)
	part:SetAttribute("Tier", tier)
	part:SetAttribute("Charmed", false)
	if behaviour.Visible then
		part:SetAttribute("SpeciesId", speciesId)
		part:SetAttribute("VariantId", variantId)
	end

	local node: Node
	node = {
		Id = nextId,
		Zone = zone,
		Area = area,
		Kind = behaviour.Kind,
		Part = part,
		Tier = tier,
		SpeciesId = speciesId,
		VariantId = variantId,
		SpawnedAt = os.clock(),
		State = STATE_IDLE,
		Alive = true,
		Consume = function()
			if not node.Alive then
				return
			end
			removeNode(node)
			state.NextSpawnAt = os.clock() + zone.Respawn
		end,
	}

	local ok, err = pcall(behaviour.create, node)
	if not ok then
		warn(`[SpawnService] {zone.CatchType}.create failed: {tostring(err)}`)
		part:Destroy()
		return
	end
	-- After create: a behaviour may have moved the anchor (Bubble start height).
	local settled, settleErr = pcall(SpawnService.settle, node)
	if not settled then
		warn(`[SpawnService] settle failed: {tostring(settleErr)}`)
	end

	nodeByPart[part] = node
	table.insert(state.Nodes, node)
	CollectionService:AddTag(part, TAG)
	part.Parent = getFolder()
end

local function tick()
	local now = WorldClock.now()
	local tide = WorldClock.tide(now)
	local spring = WorldClock.springActive(now)
	local clock = os.clock()
	local low = tide.Group == "Low"
	for _, state in areaStates do
		local area = state.Area
		local target = if area.SpringOnly and not spring
			then 0
			elseif low then area.Nodes.Low
			else area.Nodes.High
		while #state.Nodes > target do
			removeNode(state.Nodes[1])
		end
		if #state.Nodes < target and clock >= state.NextSpawnAt then
			spawnNode(state)
		end
	end
end

local function stepAll(dt: number)
	for _, state in areaStates do
		local step = state.Behaviour.step
		if not step or #state.Nodes == 0 then
			continue
		end
		-- Snapshot: a step may consume or remove nodes.
		for _, node in table.clone(state.Nodes) do
			if node.Alive then
				local ok, err = pcall(step, node, dt)
				if not ok then
					warn(`[SpawnService] {state.Zone.CatchType}.step failed: {tostring(err)}`)
				end
			end
		end
	end
end

function SpawnService.nodeFromPart(part: Instance): Node?
	if typeof(part) ~= "Instance" or not part:IsA("BasePart") then
		return nil
	end
	local node = nodeByPart[part]
	return if node and node.Alive then node else nil
end

function SpawnService.nodesInZone(zoneId: string): { Node }
	local out: { Node } = {}
	for _, state in areaStates do
		if state.Zone.Id == zoneId then
			for _, node in state.Nodes do
				if node.Alive then
					table.insert(out, node)
				end
			end
		end
	end
	return out
end

-- Re-places every alive node on the built map (T71). start() no longer spawns before ZoneBuilder is built, so
-- nothing calls this automatically; it is a public tool for anything that rebuilds or edits the map geometry
-- at runtime (and for Studio debugging) to put existing nodes back on the current surface. A node a rock
-- now covers is removed (its area respawns it on the next tick, respawn timer untouched); every other node is
-- settled up or down onto the surface ray. Safe to call at any time.
function SpawnService.resettleAll()
	for _, node in allNodes() do
		if not node.Alive then
			continue
		end
		local position = node.Part.Position
		local surface, hit = SpawnService.surfaceAt(position.X, position.Z)
		if onDecor(position.X, position.Z, surface, hit) then
			removeNode(node)
			continue
		end
		local ok, err = pcall(SpawnService.settle, node)
		if not ok then
			warn(`[SpawnService] resettle failed: {tostring(err)}`)
		end
	end
end

function SpawnService.init() end

function SpawnService.start()
	loadBehaviours()
	getFolder()

	task.spawn(function()
		-- No node before the world exists (T71): WorldService.start runs the decorators in their own threads
		-- and they yield on mesh loads, so the first tick used to place nodes before the collidable rocks /
		-- mesas were built: nodes ended up inside them, and nothing ever re-placed them afterwards.
		-- Never spawn before the build: keep waiting in WorldWaitTimeout-sized chunks, warning after each one,
		-- so a slow/stuck build is visible in Output instead of nodes landing on the designed ground.
		local waited = 0
		while not ZoneBuilder.waitBuilt(Config.Spawn.WorldWaitTimeout) do
			waited += Config.Spawn.WorldWaitTimeout
			warn(`[SpawnService] world not built after {waited}s; still waiting before the first node spawn`)
		end
		while true do
			local ok, err = pcall(tick)
			if not ok then
				warn(`[SpawnService] tick failed: {tostring(err)}`)
			end
			task.wait(Config.Spawn.TickInterval)
		end
	end)

	task.spawn(function()
		while true do
			local dt = task.wait(Config.Spawn.StepInterval)
			local ok, err = pcall(stepAll, dt)
			if not ok then
				warn(`[SpawnService] step failed: {tostring(err)}`)
			end
		end
	end)
end

return SpawnService
