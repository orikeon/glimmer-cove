--!strict
-- Island hub and zones (GDD 8). init builds all walkable primitives without yielding;
-- start decorates (meshes may yield) inside task.spawn.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local Perf = require(Shared:WaitForChild("Perf"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

local WorldFolder = script.Parent.Parent:WaitForChild("World")
local Geometry = require(WorldFolder:WaitForChild("Geometry"))
local MapAudit = require(WorldFolder:WaitForChild("MapAudit"))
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

local function tagPiece(part: BasePart)
	CollectionService:AddTag(part, W.PieceTag)
end

local function buildSeaFloor(parent: Instance)
	local s = W.SeaFloor
	tagPiece(Geometry.slab(s.MinX, s.MaxX, s.MinZ, s.MaxZ, s.Top, s.Top - s.Thickness, SEABED, parent))
end

local function buildWalls(parent: Instance)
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

local function buildIsland(parent: Instance)
	local i, k = W.Island, W.Skirt
	local island = Geometry.slab(i.MinX, i.MaxX, i.MinZ, i.MaxZ, i.Top, i.Bottom, GRASS, parent)
	island.Name = "Island"
	tagPiece(island)
	local top = i.Top - k.TopInset
	local t = k.Thickness
	tagPiece(Geometry.slab(i.MinX - t, i.MinX, i.MinZ - t, i.MaxZ + t, top, i.Bottom, CLIFF, parent)) -- west
	tagPiece(Geometry.slab(i.MaxX, i.MaxX + t, i.MinZ - t, i.MaxZ + t, top, i.Bottom, CLIFF, parent)) -- east
	tagPiece(Geometry.slab(i.MinX, i.MaxX, i.MinZ - t, i.MinZ, top, i.Bottom, CLIFF, parent)) -- north
	tagPiece(Geometry.slab(i.MinX, i.MaxX, i.MaxZ, i.MaxZ + t, top, i.Bottom, CLIFF, parent)) -- south
end

-- Top of a sunken surface (plaza) at X/Z: the shared walkable ground plus SurfaceLift (T68).
local function surfaceY(x: number, z: number): number
	return ZoneUtil.groundY(x, z) + W.SurfaceLift
end

-- T68: the plaza (beach slab at the island's south edge) is sunk into the island, its top flush with the
-- ground (no side edge shows), instead of standing Thickness above it.
local function buildPlaza(parent: Instance)
	local p = W.Plaza
	local top = surfaceY((p.MinX + p.MaxX) / 2, (p.MinZ + p.MaxZ) / 2)
	Geometry.slab(p.MinX, p.MaxX, p.MinZ, p.MaxZ, top, top - p.Thickness, SAND, parent).Name = "Plaza"
end

local function buildSpawn(parent: Instance)
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "SpawnLocation"
	spawn.Size = W.SpawnSize
	-- Bottom on the plaza surface (T68); only X/Z of Config.World.Spawn are used.
	local at = Vector3.new(W.Spawn.X, surfaceY(W.Spawn.X, W.Spawn.Z) + W.SpawnSize.Y / 2, W.Spawn.Z)
	spawn.CFrame = CFrame.lookAt(at, at + Vector3.zAxis)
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
	-- T126: landmark visible from everywhere; EventBanner.findLamp and LighthouseService rely on it existing.
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent

	-- Rock base
	local baseTop = L.Position.Y + L.BaseHeight
	local base =
		Geometry.cylinder(L.Position + Vector3.new(0, L.BaseHeight / 2, 0), L.BaseHeight, L.BaseDiameter, CLIFF, model, true)
	base.Name = "Base"

	-- Pearl donation prompt (T117); LighthouseService finds it through the Lighthouse tag, keeps its
	-- ActionText current (price or cap text) and handles Triggered.
	local donate = Config.Lighthouse.Donate
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = donate.PromptName
	prompt.ObjectText = donate.ObjectText
	prompt.HoldDuration = donate.HoldDuration
	prompt.MaxActivationDistance = donate.PromptDistance
	prompt.RequiresLineOfSight = false
	prompt.Parent = base

	-- Tower: mesh standing on the base, or striped primitive tiers.
	local tower, builtSize = MeshFactory.build("lighthouse", L.Size, { Anchored = true, CanCollide = true })
	local lampHeight = L.LampHeight
	if tower then
		local height = if builtSize then builtSize.Y else L.Size.Y
		-- The mesh is scaled to fit L.Size, so its lantern room sits at a fraction of the built height.
		lampHeight = height * L.MeshLampFraction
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
		Vector3.new(L.Position.X, baseTop + lampHeight, L.Position.Z),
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

local NODES_FOLDER = "Nodes"

-- Part budget state: the first count prints; later recounts (triggered by node spawns) stay silent
-- unless the total crosses the limit, and warn once per crossing so steady respawns do not spam output.
local budgetPrinted = false
local budgetOver = false
local recheckPending = false

local function checkPartBudget()
	local world = countBaseParts(Geometry.root())
	local nodesFolder = Workspace:FindFirstChild(NODES_FOLDER)
	local nodes = if nodesFolder then countBaseParts(nodesFolder) else 0
	local total = world + nodes
	local limit = Config.Perf.MaxWorldParts
	if not budgetPrinted then
		budgetPrinted = true
		print(`[WorldService] Part budget: {total} BaseParts (World {world}, Nodes {nodes}), limit {limit}`)
	end
	local over = total > limit
	if over and not budgetOver then
		warn(`[WorldService] Part budget exceeded: {total} > {limit} (World {world}, Nodes {nodes})`)
	end
	budgetOver = over
end

-- Debounced recount: any number of node spawns inside one window cause a single recount at its end.
local function scheduleRecheck()
	if recheckPending then
		return
	end
	recheckPending = true
	task.delay(Config.Perf.BudgetRecheckDebounce, function()
		recheckPending = false
		checkPartBudget()
	end)
end

local function watchNodesFolder(folder: Instance)
	folder.DescendantAdded:Connect(function(d: Instance)
		if d:IsA("BasePart") then
			scheduleRecheck()
		end
	end)
end

-- Counts once, then keeps re-checking (debounced) as SpawnService keeps adding node parts.
local function startPartBudget()
	checkPartBudget()
	local nodesFolder = Workspace:FindFirstChild(NODES_FOLDER)
	if nodesFolder then
		watchNodesFolder(nodesFolder)
	else
		local conn: RBXScriptConnection
		conn = Workspace.ChildAdded:Connect(function(child: Instance)
			if child.Name == NODES_FOLDER then
				conn:Disconnect()
				watchNodesFolder(child)
				scheduleRecheck()
			end
		end)
	end
end

-- Zone rows paired with the folders built for them in init, decorated in start.
local builtZones: { { zone: any, folder: Folder } } = {}

function WorldService.init()
	-- T126: hub ground (sea floor, walls, island, plaza, spawn) in the persistent Ground model under Hub.
	local hub = ZoneBuilder.groundModel(Geometry.folder("Hub"))
	buildSeaFloor(hub)
	buildWalls(hub)
	buildIsland(hub)
	buildPlaza(hub)
	buildSpawn(hub)
	for _, zone in Config.Zones do
		table.insert(builtZones, { zone = zone, folder = ZoneBuilder.build(zone) })
	end
	-- Map audit (T61): Studio only, after every zone is built; never runs on a live server.
	if RunService:IsStudio() and W.Audit.Enabled then
		local ok, err = pcall(MapAudit.report)
		if not ok then
			warn(`[WorldService] map audit failed: {err}`)
		end
	end
end

-- Hub prop models built so far (T130); read after decorateHub for the build log, also when some failed.
local hubDecorBuilt = 0

-- One hub job (T133): `build` receives a `visible` callback it must call once the prop is parented (it may keep
-- working afterwards, e.g. the lantern collider probe). `counted`: whether it is a streamed hub prop in the log.
type HubJob = { name: string, counted: boolean, build: (visible: () -> ()) -> () }

-- T133: every hub prop builds in its own pcall-protected thread; returns once all of them are visible (parented)
-- or failed, without waiting for work they do after parenting.
local function decorateHub()
	local decor = Geometry.folder("HubDecor")
	local jobs: { HubJob } = {}
	-- The Lighthouse stays Persistent (T126) and is not counted as a streamed hub prop.
	table.insert(jobs, {
		name = "Lighthouse",
		counted = false,
		build = function(visible: () -> ())
			buildLighthouse(decor)
			visible()
		end,
	})
	-- hub = true: Atomic streaming + Config.Loading.HubDecorTag, so the loading screen can wait for them (T130).
	for _, position in W.Palms do
		table.insert(jobs, {
			name = "Palm",
			counted = true,
			build = function(visible: () -> ())
				Props.palm(position, 1, decor, true)
				visible()
			end,
		})
	end
	for _, position in W.Lanterns do
		table.insert(jobs, {
			name = "LanternPost",
			counted = true,
			build = function(visible: () -> ())
				-- The collider probe runs after `visible` in this same thread (T133).
				Props.lanternPost(position, 1, decor, true, function()
					visible()
				end)
			end,
		})
	end
	for _, position in W.Rocks do
		table.insert(jobs, {
			name = "Rock",
			counted = true,
			build = function(visible: () -> ())
				Props.rock(position, 1, decor, true)
				visible()
			end,
		})
	end

	local pending = #jobs
	local waiter: thread? = nil
	for _, job in jobs do
		task.spawn(function()
			local done = false
			local function finishJob(builtOk: boolean)
				if done then
					return
				end
				done = true
				if builtOk and job.counted then
					hubDecorBuilt += 1
				end
				pending -= 1
				local w = waiter
				if pending == 0 and w then
					waiter = nil
					task.spawn(w)
				end
			end
			local ok, err = pcall(job.build, function()
				finishJob(true)
			end)
			if not ok then
				warn(`[WorldService] hub {job.name} failed: {err}`)
			end
			-- No-op when `visible` already ran; otherwise the prop failed before it was parented.
			finishJob(false)
		end)
	end
	if pending > 0 then
		waiter = coroutine.running()
		coroutine.yield()
	end
end

function WorldService.start()
	-- T133: hub decoration first (players spawn in the hub), before the zone decorators compete for meshes.
	task.spawn(function()
		local began = os.clock()
		local ok, err = pcall(decorateHub)
		if not ok then
			warn(`[WorldService] hub decoration failed: {err}`)
		end
		Workspace:SetAttribute(Config.Loading.HubReadyAttr, true)
		print(`[WorldService] hub decor built: {hubDecorBuilt} models in {string.format("%.1f", os.clock() - began)}s`)
	end)
	-- Zone decorators each run in their own pcall-protected thread.
	for _, entry in builtZones do
		ZoneBuilder.decorate(entry.zone, entry.folder)
	end
	-- Part budget (GDD 8): first count after decorators and the first node spawns had time to run,
	-- then re-checked (debounced) whenever node parts are added later.
	task.delay(Config.Perf.BudgetCheckDelay, startPartBudget)
end

return WorldService
