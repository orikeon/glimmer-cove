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

local zoneIdByArea: { [AreaRow]: string } = {}
for _, zone in Config.Zones do
	for _, area in zone.Areas do
		zoneIdByArea[area] = zone.Id
	end
end

-- Anchor centre over the (tilted, T59) zone floor at X/Z.
local function anchorY(area: AreaRow, x: number, z: number): number
	local zoneId = zoneIdByArea[area]
	local floor = if zoneId then ZoneUtil.floorY(zoneId, x, z) else area.Y
	return floor + Config.Spawn.AnchorSize / 2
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

function SpawnService.randomPoint(area: AreaRow, minDistanceFromPlayers: number?): Vector3?
	local S = Config.Spawn
	local state = stateByArea[area]
	local seabed = area.Seabed == true
	local others: { Node } = if seabed then allNodes() elseif state then state.Nodes else {}
	local roots = if minDistanceFromPlayers then rootPositions() else {}
	for _ = 1, S.Attempts do
		local x = rng:NextNumber(area.MinX, area.MaxX)
		local z = rng:NextNumber(area.MinZ, area.MaxZ)
		local y: number
		if seabed then
			-- Seabed areas (T69): only bare sea floor clear of walls, ramps and the plot pit.
			local floor = ZoneUtil.seabedFloorY(x, z)
			if floor == nil then
				continue
			end
			y = floor + S.AnchorSize / 2
		else
			y = anchorY(area, x, z)
		end
		local point = Vector3.new(x, y, z)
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

function SpawnService.init() end

function SpawnService.start()
	loadBehaviours()
	getFolder()

	task.spawn(function()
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
