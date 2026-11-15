--!strict
-- Node spawning per zone area (GDD 3.3, 12.3, 12.7). Nodes are invisible server-owned anchor Parts
-- tagged GlimNode; the client draws the visuals. Behaviours live in src/server/Nodes/<CatchType>.luau.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local KelpLayout = require(Shared:WaitForChild("KelpLayout"))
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
	Consume: () -> (), -- caught: area waits zone.Respawn before its next spawn
	Expire: () -> (), -- left unclaimed (Bubble pop at TopY, T88): area waits only Config.Bubble.ExpireRespawn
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
local KELP_ARCHETYPE = "Kelp"
local KIND_BUBBLE = "Bubble"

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

-- True when the ray at X/Z lands on non-map decor (a rock, a coral-topped Terraces mesa, a prop) standing more
-- than DecorTolerance above the designed ground. A node there would perch on top (rock collision boxes are
-- larger than the visible ellipsoid, so it floats) or, before T71, sit inside it.
-- T86: parts tagged Config.World.SpawnSurfaceTag (Terraces mesas without coral) are real ground like MapPiece
-- parts; a ring straddling a mesa edge still fails the slope rule in checkPoint.
local function onDecor(x: number, z: number, surface: number?, hit: RaycastResult?): boolean
	if surface == nil or hit == nil then
		return false
	end
	local W = Config.World
	if CollectionService:HasTag(hit.Instance, W.PieceTag) or CollectionService:HasTag(hit.Instance, W.SpawnSurfaceTag) then
		return false
	end
	return surface - ZoneUtil.groundY(x, z) > Config.Spawn.DecorTolerance
end

-- Result of a footprint ring (T72). MaxY / MinY / MaxHit are nil when no ray hit anything.
export type Footprint = {
	MaxY: number?,
	MinY: number?,
	MaxHit: RaycastResult?,
	OnDecor: boolean,
	Hits: number,
	Misses: number,
	Radius: number,
}

-- Footprint ring (T72): the surface ray (SpawnService.surfaceAt) at the centre, at Config.Spawn.FootRays points
-- on a circle of `radius` and at FootRays points on a circle of radius * Config.Spawn.InnerRingFraction (rotated
-- half a step to fill the gaps).
-- A node's flat-bottomed visual of that radius must clear the HIGHEST of these hits; T71 sampled only the centre,
-- so on any slope the uphill half sank into the ground / a rock flank.
local function footprintRays(x: number, z: number, radius: number): Footprint
	local rays = Config.Spawn.FootRays
	local step = 2 * math.pi / rays
	local fp: Footprint = {
		MaxY = nil,
		MinY = nil,
		MaxHit = nil,
		OnDecor = false,
		Hits = 0,
		Misses = 0,
		Radius = radius,
	}
	local function sample(px: number, pz: number)
		local y, hit = SpawnService.surfaceAt(px, pz)
		if y == nil or hit == nil then
			fp.Misses += 1
			return
		end
		fp.Hits += 1
		if onDecor(px, pz, y, hit) then
			fp.OnDecor = true
		end
		local maxY = fp.MaxY
		if maxY == nil or y > maxY then
			fp.MaxY, fp.MaxHit = y, hit
		end
		local minY = fp.MinY
		if minY == nil or y < minY then
			fp.MinY = y
		end
	end
	local innerRadius = radius * Config.Spawn.InnerRingFraction
	sample(x, z)
	for i = 0, rays - 1 do
		local outer = i * step
		sample(x + math.cos(outer) * radius, z + math.sin(outer) * radius)
		local inner = outer + step / 2
		sample(x + math.cos(inner) * innerRadius, z + math.sin(inner) * innerRadius)
	end
	return fp
end

-- Public read-only access to the footprint ring (NodeAudit uses the exact same sampling as the spawner).
function SpawnService.footprint(x: number, z: number, radius: number): Footprint
	return footprintRays(x, z, radius)
end

-- Ring slope (T72): (highest - lowest ring hit) over the ring diameter; 0 when nothing was hit.
local function footprintSlope(fp: Footprint): number
	local maxY, minY = fp.MaxY, fp.MinY
	if maxY == nil or minY == nil or fp.Radius <= 0 then
		return 0
	end
	return (maxY - minY) / (2 * fp.Radius)
end

-- THE rest height of every node anchor (T72): nodeRestY(highest ring hit, halfHeight). When no ring ray hit
-- anything (world not built yet, or a hole in the map) it falls back, warned once per area, to the designed
-- ZoneUtil.groundY under the centre.
local function footprintRest(area: AreaRow, zoneId: string, x: number, z: number, fp: Footprint, half: number): number
	local ground = fp.MaxY
	if ground == nil then
		if not warnedMiss[area] then
			warnedMiss[area] = true
			warn(
				`[SpawnService] {zoneId}/{area.Id}: footprint rays hit nothing at ({fmt(x)}, {fmt(z)}); `
					.. "using ZoneUtil.groundY (world not built yet, or a hole in the map)"
			)
		end
		ground = (ZoneUtil.groundY(x, z))
	end
	return ZoneUtil.nodeRestY(ground :: number, half)
end

local function setRest(part: BasePart, restY: number)
	part:SetAttribute(Config.Spawn.RestAttribute, restY)
end

-- Re-rests the node on the highest hit of its footprint ring (T72), up AND down. A node that sits above its
-- rest height on purpose (a rising Bubble: StartLift + rise) keeps that offset above the new rest height.
-- Warns once per area when the correction exceeds RayWarnLift (the node had been floating or buried).
local function settleOn(node: Node, fp: Footprint)
	local part = node.Part
	local position = part.Position
	local rest = footprintRest(node.Area, node.Zone.Id, position.X, position.Z, fp, ZoneUtil.nodeHalfHeight(node.Kind))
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

function SpawnService.settle(node: Node)
	if not node.Alive then
		return
	end
	local position = node.Part.Position
	settleOn(node, footprintRays(position.X, position.Z, ZoneUtil.nodeFootRadius(node.Kind)))
end

-- Moves a node to a resting point from randomPoint (Lure dart) or restPointFor (T84 Chime approach). The ONLY other writer of a resting anchor's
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

-- Minimum rise (T86): true when a Bubble resting at restY still has at least Config.Bubble.MinRise studs to rise
-- from its spawn height (restY + StartLift) to TopY. The ONE rule every Bubble candidate goes through.
function SpawnService.bubbleRiseOk(restY: number): boolean
	local B = Config.Bubble
	return restY + B.StartLift <= B.TopY - B.MinRise
end

-- Hub prop X/Z with their clearance (T100, T101), cached once: lantern posts and palm trunks have thin colliders
-- that the footprint rays can slip past, so checkPoint keeps Config.Spawn.PropClearance.Lantern / .Palm away from
-- the configured positions explicitly.
type PropClear = { XZ: Vector2, Clearance: number }
local propClear: { PropClear } = {}
for _, position in Config.World.Lanterns do
	table.insert(propClear, { XZ = Vector2.new(position.X, position.Z), Clearance = Config.Spawn.PropClearance.Lantern })
end
for _, position in Config.World.Palms do
	table.insert(propClear, { XZ = Vector2.new(position.X, position.Z), Clearance = Config.Spawn.PropClearance.Palm })
end

local function nearProp(x: number, z: number): boolean
	local point = Vector2.new(x, z)
	for _, prop in propClear do
		if (prop.XZ - point).Magnitude < prop.Clearance then
			return true
		end
	end
	return false
end

-- Every per-point rule of randomPoint (T72) for one candidate X/Z: seabed / owner rule, lantern / palm clearance (T100, T101),
-- footprint ring on no decor,
-- no hit/miss straddle, ring slope within MaxSlopeDeg, MinSpacing to `others`, minDistanceFromPlayers to `roots`;
-- for kind Bubble also the minimum rise below TopY (T86, SpawnService.bubbleRiseOk).
-- Returns the resting anchor centre (footprintRest) or nil when the candidate fails any rule.
local function checkPoint(
	area: AreaRow,
	zoneId: string,
	x: number,
	z: number,
	radius: number,
	half: number,
	others: { Node },
	roots: { Vector3 },
	minDistanceFromPlayers: number?,
	kind: string?
): Vector3?
	local S = Config.Spawn
	local seabed = area.Seabed == true
	-- Seabed areas (T69): only bare sea floor clear of walls, ramps and the plot pit.
	if seabed and ZoneUtil.seabedFloorY(x, z) == nil then
		return nil
	end
	local _, owner = ZoneUtil.groundY(x, z)
	-- Non-seabed areas: groundY falls back to the sea floor top where no zone piece / island covers the
	-- point, which would bury the node far below the area's floor. Skip those points so every land node
	-- rests on a real designed surface.
	if not seabed and owner == nil then
		return nil
	end
	-- Too close to a lantern post or palm trunk (T100, T101): the node would touch or sit inside its collider.
	if nearProp(x, z) then
		return nil
	end
	local fp = footprintRays(x, z, radius)
	-- Any ring ray on a rock / mesa / prop: the visual would sit in its flank.
	if fp.OnDecor then
		return nil
	end
	-- Some rays hit, some fell through: the footprint straddles a hole or the map edge.
	if fp.Hits > 0 and fp.Misses > 0 then
		return nil
	end
	-- Too steep (also a cliff / wall straddle): a flat visual would float on one side.
	if footprintSlope(fp) > math.tan(math.rad(S.MaxSlopeDeg)) then
		return nil
	end
	local point = Vector3.new(x, footprintRest(area, zoneId, x, z, fp, half), z)
	-- Too high for a bubble (level-4 mesa tops): it would pop within seconds of spawning.
	if kind == KIND_BUBBLE and not SpawnService.bubbleRiseOk(point.Y) then
		return nil
	end
	for _, other in others do
		if other.Alive and (other.Part.Position - point).Magnitude < S.MinSpacing then
			return nil
		end
	end
	if minDistanceFromPlayers then
		for _, position in roots do
			if (position - point).Magnitude < minDistanceFromPlayers then
				return nil
			end
		end
	end
	return point
end

-- Hiding spots (T82): the non-Detail KelpLayout stalks of a Kelp-archetype zone that lie inside the area rect
-- (Detail stalks vanish on low graphics, so a Glim beside one would look exposed). Cached per area.
local hideStalks: { [AreaRow]: { KelpLayout.Stalk } } = {}

local function stalksFor(zone: ZoneRow, area: AreaRow): { KelpLayout.Stalk }
	local cached = hideStalks[area]
	if cached then
		return cached
	end
	local list: { KelpLayout.Stalk } = {}
	for _, stalk in KelpLayout.forZone(zone) do
		if
			not stalk.Detail
			and stalk.X >= area.MinX
			and stalk.X <= area.MaxX
			and stalk.Z >= area.MinZ
			and stalk.Z <= area.MaxZ
		then
			table.insert(list, stalk)
		end
	end
	hideStalks[area] = list
	return list
end

-- Anchor centre at a random point of the area (T72): the footprint ring (footprintRays at the kind's foot
-- radius) must hit no decor, every ring ray must hit the map, and the ring slope must stay within
-- Config.Spawn.MaxSlopeDeg; the node then rests on the highest ring hit (footprintRest). On the <= 1.5 deg slabs
-- where node areas lie that floats at most R*tan(1.5 deg) ~0.05 studs, and the steep ramps that made the T70
-- footprint maximum float 0.6 - 1.2 studs are now rejected outright. halfHeight defaults to the area's node kind;
-- kind (addition, T72) defaults to the area's node kind and picks the foot radius.
-- T82: in Kelp-archetype zones, with probability Kelp.Hide.Chance, first up to Hide.Attempts candidates beside a
-- non-Detail stalk (shy Glims hide in the kelp; the Lure dart gets the same preference); every candidate goes
-- through the same checkPoint. When none passes, the uniform loop runs unchanged.
function SpawnService.randomPoint(
	area: AreaRow,
	minDistanceFromPlayers: number?,
	halfHeight: number?,
	kind: string?
): Vector3?
	local S = Config.Spawn
	local state = stateByArea[area]
	local zoneId = if state then state.Zone.Id else area.Id
	local seabed = area.Seabed == true
	local others: { Node } = if seabed then allNodes() elseif state then state.Nodes else {}
	local roots = if minDistanceFromPlayers then rootPositions() else {}
	local half = halfHeight or areaHalfHeight(area)
	local nodeKind = kind or (if state then state.Behaviour.Kind else nil)
	local radius = if nodeKind then ZoneUtil.nodeFootRadius(nodeKind) else S.AnchorSize / 2
	local hide = Config.World.Kelp.Hide
	if hide.Enabled and state and state.Zone.Archetype == KELP_ARCHETYPE and rng:NextNumber() < hide.Chance then
		local stalks = stalksFor(state.Zone, area)
		if #stalks > 0 then
			for _ = 1, hide.Attempts do
				local stalk = stalks[rng:NextInteger(1, #stalks)]
				local angle = rng:NextNumber(0, 2 * math.pi)
				local reach = stalk.Scale * math.max(stalk.SizeMult.X, stalk.SizeMult.Z)
				local distance = rng:NextNumber(hide.MinDist, hide.MaxDist) * reach
				local x = stalk.X + math.cos(angle) * distance
				local z = stalk.Z + math.sin(angle) * distance
				-- A spot beside a stalk near the area edge may fall outside the area: skip it, nodes stay in their area.
				if x >= area.MinX and x <= area.MaxX and z >= area.MinZ and z <= area.MaxZ then
					local point =
						checkPoint(area, zoneId, x, z, radius, half, others, roots, minDistanceFromPlayers, nodeKind)
					if point then
						return point
					end
				end
			end
		end
	end
	for _ = 1, S.Attempts do
		local x = rng:NextNumber(area.MinX, area.MaxX)
		local z = rng:NextNumber(area.MinZ, area.MaxZ)
		local point = checkPoint(area, zoneId, x, z, radius, half, others, roots, minDistanceFromPlayers, nodeKind)
		if point then
			return point
		end
	end
	return nil
end

-- Resting anchor centre for an existing node moved to X/Z (T84 Chime approach). Read-only: moves nothing.
-- The same checkPoint as randomPoint (seabed / owner, footprint ring, decor, slope, footprintRest) with the node's
-- area, zone, kind foot radius and half height; MinSpacing against the same set as randomPoint but WITHOUT this
-- node; no player-distance rule. Nil when X/Z lies outside node.Area's rect or any rule fails.
function SpawnService.restPointFor(node: Node, x: number, z: number): Vector3?
	if not node.Alive or type(x) ~= "number" or type(z) ~= "number" or x ~= x or z ~= z then
		return nil
	end
	local area = node.Area
	if x < area.MinX or x > area.MaxX or z < area.MinZ or z > area.MaxZ then
		return nil
	end
	local state = stateByArea[area]
	local pool: { Node } = if area.Seabed == true then allNodes() elseif state then state.Nodes else {}
	local others: { Node } = {}
	for _, other in pool do
		if other ~= node then
			table.insert(others, other)
		end
	end
	return checkPoint(
		area,
		node.Zone.Id,
		x,
		z,
		ZoneUtil.nodeFootRadius(node.Kind),
		ZoneUtil.nodeHalfHeight(node.Kind),
		others,
		{},
		nil,
		node.Kind
	)
end

-- Gentle spawn diagnostics (T87): per area ("zoneId/areaId") count of near-player and fallback Bubble spawns.
export type NearStats = { Near: number, Fallback: number }
local nearStats: { [string]: NearStats } = {}

local function inRect(area: AreaRow, x: number, z: number, inset: number): boolean
	return x >= area.MinX + inset and x <= area.MaxX - inset and z >= area.MinZ + inset and z <= area.MaxZ - inset
end

local function flatDistance(a: Vector3, b: Vector3): number
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

-- Gentle spawn (T87): a resting anchor centre in the MinRadius..MaxRadius ring (X/Z, uniform over the ring area)
-- around `root`, EdgeInset inside the area rect, through the same checkPoint as randomPoint (seabed / owner,
-- footprint ring, decor / SpawnSurface, slope, MinSpacing to this area's nodes, MinRadius from EVERY player root,
-- and for Bubble kind the T86 MinRise rule via SpawnService.bubbleRiseOk), then at most MaxAbove above the root
-- and a surface at most MaxWaterDepth below the current tide level. Nil when no candidate passes.
function SpawnService.nearPlayerPoint(area: AreaRow, root: Vector3): Vector3?
	local N = Config.Bubble.NearPlayer
	local state = stateByArea[area]
	local zoneId = if state then state.Zone.Id else area.Id
	local others: { Node } = if area.Seabed == true then allNodes() elseif state then state.Nodes else {}
	local nodeKind = if state then state.Behaviour.Kind else KIND_BUBBLE
	local half = areaHalfHeight(area)
	local radius = ZoneUtil.nodeFootRadius(nodeKind)
	local roots = rootPositions()
	local tideLevel = WorldClock.tide(WorldClock.now()).Level
	local minSq, maxSq = N.MinRadius * N.MinRadius, N.MaxRadius * N.MaxRadius
	for _ = 1, N.Attempts do
		local angle = rng:NextNumber(0, 2 * math.pi)
		local distance = math.sqrt(rng:NextNumber(minSq, maxSq))
		local x = root.X + math.cos(angle) * distance
		local z = root.Z + math.sin(angle) * distance
		if not inRect(area, x, z, N.EdgeInset) then
			continue
		end
		local point = checkPoint(area, zoneId, x, z, radius, half, others, roots, N.MinRadius, nodeKind)
		if not point then
			continue
		end
		-- checkPoint already applied bubbleRiseOk for Bubble kind; repeated here so the rule holds for any kind.
		if not SpawnService.bubbleRiseOk(point.Y) then
			continue
		end
		if point.Y - root.Y > N.MaxAbove then
			continue
		end
		local surface = point.Y - half - Config.Spawn.LiftMargin
		if tideLevel - surface > N.MaxWaterDepth then
			continue
		end
		return point
	end
	return nil
end

-- Root of the living player inside the area rect with the fewest alive nodes of this area within MaxRadius (X/Z),
-- random among ties; nil when nobody is inside or everyone already has MaxPerPlayer nearby (T87).
local function pickNearRoot(state: AreaState): Vector3?
	local N = Config.Bubble.NearPlayer
	local area = state.Area
	local best: { Vector3 } = {}
	local bestCount = math.huge
	for _, player in Players:GetPlayers() do
		local character = player.Character
		if not character then
			continue
		end
		local root = character:FindFirstChild(ROOT_NAME)
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not (root and root:IsA("BasePart")) or not humanoid or humanoid.Health <= 0 then
			continue
		end
		local position = (root :: BasePart).Position
		if not inRect(area, position.X, position.Z, 0) then
			continue
		end
		local count = 0
		for _, node in state.Nodes do
			if node.Alive and flatDistance(node.Part.Position, position) <= N.MaxRadius then
				count += 1
			end
		end
		if count >= N.MaxPerPlayer then
			continue
		end
		if count < bestCount then
			bestCount = count
			best = { position }
		elseif count == bestCount then
			table.insert(best, position)
		end
	end
	if #best == 0 then
		return nil
	end
	return best[rng:NextInteger(1, #best)]
end

-- Spawn point for an area: Bubble-kind areas first try the near-player path (T87), everything else and every
-- fallback uses randomPoint unchanged.
local function spawnPoint(state: AreaState): Vector3?
	local area = state.Area
	if state.Behaviour.Kind ~= KIND_BUBBLE then
		return SpawnService.randomPoint(area)
	end
	local N = Config.Bubble.NearPlayer
	local key = `{state.Zone.Id}/{area.Id}`
	local stats = nearStats[key]
	if not stats then
		stats = { Near = 0, Fallback = 0 }
		nearStats[key] = stats
	end
	if N.Enabled and rng:NextNumber() < N.Chance then
		local root = pickNearRoot(state)
		local point = if root then SpawnService.nearPlayerPoint(area, root) else nil
		if point then
			stats.Near += 1
			return point
		end
	end
	local point = SpawnService.randomPoint(area)
	if point then
		stats.Fallback += 1
	end
	return point
end

-- Read-only copy of the gentle spawn counters (NodeAudit prints them).
function SpawnService.nearSpawnStats(): { [string]: NearStats }
	local out: { [string]: NearStats } = {}
	for key, stats in nearStats do
		out[key] = { Near = stats.Near, Fallback = stats.Fallback }
	end
	return out
end

local function spawnNode(state: AreaState)
	local zone, area, behaviour = state.Zone, state.Area, state.Behaviour
	local point = spawnPoint(state)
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
	part:SetAttribute(Config.Spawn.SpawnTimeAttribute, WorldClock.now())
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
		Expire = function()
			if not node.Alive then
				return
			end
			removeNode(node)
			-- An unclaimed pop must not delay the area by the full zone Respawn (T88), but it never shortens a
			-- longer wait already set by a catch.
			state.NextSpawnAt = math.max(state.NextSpawnAt, os.clock() + Config.Bubble.ExpireRespawn)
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
-- now covers is removed (any footprint ring ray on decor, T72; its area respawns it on the next tick, respawn
-- timer untouched); every other node is settled up or down onto its highest ring hit. Safe to call at any time.
function SpawnService.resettleAll()
	for _, node in allNodes() do
		if not node.Alive then
			continue
		end
		local position = node.Part.Position
		local fp = footprintRays(position.X, position.Z, ZoneUtil.nodeFootRadius(node.Kind))
		if fp.OnDecor then
			removeNode(node)
			continue
		end
		local ok, err = pcall(settleOn, node, fp)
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
