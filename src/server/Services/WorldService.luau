--!strict
-- Island hub and zones (GDD 8). init builds all walkable primitives without yielding;
-- start decorates (meshes may yield) inside task.spawn.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local Perf = require(Shared:WaitForChild("Perf"))

local WorldFolder = script.Parent.Parent:WaitForChild("World")
local Geometry = require(WorldFolder:WaitForChild("Geometry"))
local Props = require(WorldFolder:WaitForChild("Props"))
local ZoneBuilder = require(WorldFolder:WaitForChild("ZoneBuilder"))

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

-- Visual identity (GDD 8, 10); every coordinate and size lives in Config.World.
local SEABED = Geometry.style("Ground", hex("#B79A6B"), "seabed_deep")
local GRASS = Geometry.style("Grass", hex("#7ED36F"), "island_grass")
local CLIFF = Geometry.style("Slate", hex("#8D8478"), "cliff_rock")
local SAND = Geometry.style("Sand", hex("#F4D9A0"), "sand_dry")
local WALL = Geometry.style("SmoothPlastic", hex("#FFFFFF"))
local TOWER_COLORS = { hex("#FFF6E5"), hex("#FF6B5E") }
local LAMP = Geometry.style("Neon", hex("#FFD86B"))
local LIGHT_COLOR = hex("#FFD86B")

local LIGHTHOUSE_TAG = "Lighthouse"

local W = Config.World

local WorldService = {}

local function buildSeaFloor(parent: Folder)
	local s = W.SeaFloor
	Geometry.slab(s.MinX, s.MaxX, s.MinZ, s.MaxZ, s.Top, s.Top - s.Thickness, SEABED, parent)
end

local function buildWalls(parent: Folder)
	local s, t = W.SeaFloor, W.WallThickness
	local bottom = s.Top - s.Thickness
	local top = bottom + W.WallHeight
	local walls = {
		Geometry.slab(s.MinX - t, s.MinX, s.MinZ - t, s.MaxZ + t, top, bottom, WALL, parent), -- west
		Geometry.slab(s.MaxX, s.MaxX + t, s.MinZ - t, s.MaxZ + t, top, bottom, WALL, parent), -- east
		Geometry.slab(s.MinX, s.MaxX, s.MinZ - t, s.MinZ, top, bottom, WALL, parent), -- north
		Geometry.slab(s.MinX, s.MaxX, s.MaxZ, s.MaxZ + t, top, bottom, WALL, parent), -- south
	}
	for _, wall in walls do
		wall.Name = "BoundaryWall"
		wall.Transparency = 1
		wall.CanCollide = true
		wall.CastShadow = false
	end
end

local function buildIsland(parent: Folder)
	local i, k = W.Island, W.Skirt
	Geometry.slab(i.MinX, i.MaxX, i.MinZ, i.MaxZ, i.Top, i.Bottom, GRASS, parent).Name = "Island"
	local top = i.Top - k.TopInset
	local t = k.Thickness
	Geometry.slab(i.MinX - t, i.MinX, i.MinZ - t, i.MaxZ + t, top, i.Bottom, CLIFF, parent) -- west
	Geometry.slab(i.MaxX, i.MaxX + t, i.MinZ - t, i.MaxZ + t, top, i.Bottom, CLIFF, parent) -- east
	Geometry.slab(i.MinX, i.MaxX, i.MinZ - t, i.MinZ, top, i.Bottom, CLIFF, parent) -- north
	Geometry.slab(i.MinX, i.MaxX, i.MaxZ, i.MaxZ + t, top, i.Bottom, CLIFF, parent) -- south
end

local function buildPlaza(parent: Folder)
	local p = W.Plaza
	local base = W.Island.Top
	Geometry.slab(p.MinX, p.MaxX, p.MinZ, p.MaxZ, base + p.Thickness, base, SAND, parent).Name = "Plaza"
end

local function buildSpawn(parent: Folder)
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "SpawnLocation"
	spawn.Size = W.SpawnSize
	spawn.CFrame = CFrame.lookAt(W.Spawn, W.Spawn + Vector3.zAxis)
	spawn.Anchored = true
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.CanTouch = true
	spawn.CastShadow = false
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Parent = parent
end

local function buildLighthouse(parent: Folder)
	local L = W.Lighthouse
	local model = Instance.new("Model")
	model.Name = "Lighthouse"
	model.WorldPivot = CFrame.new(L.Position)

	-- Rock base
	local baseTop = L.Position.Y + L.BaseHeight
	Geometry.cylinder(L.Position + Vector3.new(0, L.BaseHeight / 2, 0), L.BaseHeight, L.BaseDiameter, CLIFF, model, true).Name =
		"Base"

	-- Tower: mesh standing on the base, or striped primitive tiers.
	local tower, builtSize = MeshFactory.build("lighthouse", L.Size, { Anchored = true, CanCollide = true })
	if tower then
		local height = if builtSize then builtSize.Y else L.Size.Y
		tower:PivotTo(CFrame.new(L.Position.X, baseTop + height / 2, L.Position.Z))
		Perf.decor(tower, true)
		tower.Name = "Tower"
		tower.Parent = model
	else
		for index, diameter in L.Tiers do
			local center = Vector3.new(L.Position.X, baseTop + L.TierHeight * (index - 0.5), L.Position.Z)
			local color = TOWER_COLORS[(index - 1) % #TOWER_COLORS + 1]
			local tier = Geometry.cylinder(center, L.TierHeight, diameter, Geometry.style("SmoothPlastic", color), model, true)
			tier.Name = "Tier" .. index
		end
	end

	-- Lamp (always present)
	local size = L.LampSize
	local lamp = Geometry.ball(
		Vector3.new(L.Position.X, baseTop + L.LampHeight, L.Position.Z),
		Vector3.new(size, size, size),
		LAMP,
		model,
		false
	)
	lamp.Name = "Lamp"
	lamp.CastShadow = false
	local light = Instance.new("PointLight")
	light.Range = L.LightRange
	light.Brightness = L.LightBrightness
	light.Color = LIGHT_COLOR
	light.Parent = lamp

	CollectionService:AddTag(model, LIGHTHOUSE_TAG)
	model.Parent = parent
end

local function countBaseParts(root: Instance): number
	local n = 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			n += 1
		end
	end
	return n
end

-- Zone rows paired with the folders built for them in init, decorated in start.
local builtZones: { { zone: any, folder: Folder } } = {}

function WorldService.init()
	local hub = Geometry.folder("Hub")
	buildSeaFloor(hub)
	buildWalls(hub)
	buildIsland(hub)
	buildPlaza(hub)
	buildSpawn(hub)
	for _, zone in Config.Zones do
		table.insert(builtZones, { zone = zone, folder = ZoneBuilder.build(zone) })
	end
end

local function decorateHub()
	local decor = Geometry.folder("HubDecor")
	buildLighthouse(decor)
	for _, position in W.Palms do
		Props.palm(position, 1, decor)
	end
	for _, position in W.Lanterns do
		Props.lanternPost(position, 1, decor)
	end
	for _, position in W.Rocks do
		Props.rock(position, 1, decor)
	end
end

function WorldService.start()
	-- Zone decorators each run in their own pcall-protected thread.
	for _, entry in builtZones do
		ZoneBuilder.decorate(entry.zone, entry.folder)
	end
	task.spawn(function()
		local ok, err = pcall(decorateHub)
		if not ok then
			warn(`[WorldService] hub decoration failed: {err}`)
		end
		print(`[WorldService] World has {countBaseParts(Geometry.root())} BaseParts`)
	end)
end

return WorldService
