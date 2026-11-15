--!strict
-- Horizon islands (T92, GDD 8): client-only distant island silhouettes, sea stacks and a far lighthouse.
-- Pure decor built ONCE locally into Workspace.Horizon (like the Sea Part): never streamed, never on the server,
-- never counted by Perf.MaxWorldParts / MapAudit / MapProbe. Every part is anchored, non-collidable, non-touchable
-- and non-queryable (ignored by ground, mouse and camera rays). Layout in shared/Data/Horizon, tuning in
-- Config.Horizon. Base folder always shown; Detail folder (built lazily) only at Quality.level() >= DetailQuality,
-- toggled on SavedQualityLevel changes (event driven, no per-frame loop). Night: village windows glow and the far
-- lamp blinks through one task.delay chain guarded by a generation counter.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local HorizonData = require(Shared:WaitForChild("Data"):WaitForChild("Horizon"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Quality = require(Lib:WaitForChild("Quality"))
local TideController = require(script.Parent:WaitForChild("TideController"))

type Piece = HorizonData.Piece
type Island = HorizonData.Island
type ColorKey = HorizonData.ColorKey
type DomeGeom = { R: number, CenterY: number, Top: number }

local H = Config.Horizon
local C = H.Colors
local SF = Config.World.SeaFloor
local COLORS: { [string]: Color3 } = { Sand = C.Sand, Wet = C.Wet, Grass = C.Grass, Rock = C.Rock, Far = C.Far }

-- Playable rectangle (SeaFloor + walls + ClearMargin) and the Sea edge limit for the bounds check.
local CLEAR = Config.World.WallThickness + H.ClearMargin
local PLAY_MIN_X = SF.MinX - CLEAR
local PLAY_MAX_X = SF.MaxX + CLEAR
local PLAY_MIN_Z = SF.MinZ - CLEAR
local PLAY_MAX_Z = SF.MaxZ + CLEAR
local SEA_LIMIT = math.min(Config.Water.Size.X, Config.Water.Size.Z) / 2 - H.SeaMargin
-- Windows face the middle of the playable area.
local COVE_X = (SF.MinX + SF.MaxX) / 2
local COVE_Z = (SF.MinZ + SF.MaxZ) / 2
-- Cylinder axis is X: roll it upright.
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)
-- Every Horizon mesh: cheap far-away rendering, Box collision fidelity, never collidable.
local MESH_OPTS: MeshFactory.Opts = {
	Anchored = true,
	CanCollide = false,
	PreciseCollision = false,
	RenderFidelity = Enum.RenderFidelity.Performance,
}

local Horizon = {}

local started = false
local root: Folder? = nil
local baseFolder: Folder? = nil
local detailFolder: Folder? = nil
local detailBuilding = false

local night = false
local windows: { BasePart } = {}
local lamp: BasePart? = nil
local blinkGen = 0

-- Dome geometry per piece, validated once (warn + clamp).
local domeCache: { [Piece]: DomeGeom } = {}
local stackCache: { [HorizonData.Stack]: DomeGeom } = {}

local function finish(part: BasePart, color: Color3, parent: Instance)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Locked = true
	part.Material = Enum.Material.SmoothPlastic
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	-- MeshParts get RenderFidelity Performance and CollisionFidelity Box at creation (MESH_OPTS): both are
	-- write-protected afterwards.
	part.Parent = parent
end

local function newPart(name: string, shape: Enum.PartType): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = shape
	return part
end

local function colorFor(key: ColorKey, worldX: number, worldZ: number): Color3
	if key == "Grass" and Vector2.new(worldX, worldZ).Magnitude > H.FarDistance then
		return C.Far
	end
	return COLORS[key] or C.Sand
end

-- Vertical Cylinder of radius r from bottom to top, centred on (x, z).
local function disc(name: string, x: number, z: number, r: number, bottom: number, top: number, color: Color3, parent: Instance)
	local part = newPart(name, Enum.PartType.Cylinder)
	local height = math.max(top - bottom, 0)
	part.Size = Vector3.new(height, r * 2, r * 2)
	part.CFrame = CFrame.new(x, (bottom + top) / 2, z) * UPRIGHT
	finish(part, color, parent)
end

local function domeGeom(label: string, r: number, top: number): DomeGeom
	local h = top - H.ShoreY
	local minH = H.DomeMinH * r
	local maxH = H.DomeMaxH * r
	if h < minH or h > maxH then
		warn(`[Horizon] {label}: dome height {h} outside {minH}..{maxH} (r {r}), clamped`)
		h = math.clamp(h, minH, maxH)
	end
	local clampedTop = H.ShoreY + h
	local radius = (r * r + h * h) / (2 * h)
	return { R = radius, CenterY = clampedTop - radius, Top = clampedTop }
end

local function geomFor(label: string, piece: Piece): DomeGeom
	local cached = domeCache[piece]
	if cached then
		return cached
	end
	local geom = domeGeom(label, piece.R or 0, piece.Top or H.ShoreY)
	domeCache[piece] = geom
	return geom
end

-- Ball sunk to the given geometry; plinth Disc (Rock) when the sphere bottom is above BaseY so nothing floats.
local function dome(name: string, x: number, z: number, r: number, geom: DomeGeom, color: Color3, parent: Instance)
	local part = newPart(name, Enum.PartType.Ball)
	part.Size = Vector3.one * (geom.R * 2)
	part.CFrame = CFrame.new(x, geom.CenterY, z)
	finish(part, color, parent)
	if geom.CenterY - geom.R > H.BaseY then
		disc(name .. "_Plinth", x, z, r, H.BaseY, H.ShoreY, C.Rock, parent)
	end
end

-- Highest island surface (Disc tops, Dome caps) at an offset; BaseY when nothing covers it.
local function surfaceY(island: Island, ox: number, oz: number): number
	local best = H.BaseY
	for _, piece in island.Pieces do
		local r = piece.R
		if r == nil then
			continue
		end
		local d = Vector2.new(ox - piece.X, oz - piece.Z).Magnitude
		if d > r then
			continue
		end
		if piece.Kind == "Disc" then
			best = math.max(best, piece.Top or H.BaseY)
		elseif piece.Kind == "Dome" then
			local geom = geomFor(island.Id, piece)
			best = math.max(best, geom.CenterY + math.sqrt(math.max(geom.R * geom.R - d * d, 0)))
		end
	end
	return best
end

local function placeMesh(part: BasePart, x: number, footY: number, z: number)
	part.CFrame = CFrame.new(x, footY + part.Size.Y / 2, z) * part.CFrame.Rotation
end

local function palm(name: string, x: number, footY: number, z: number, parent: Instance)
	local P = H.Palm
	local model, box = MeshFactory.build("palm_tree", P.Size, MESH_OPTS)
	if model and box then
		model.Name = name
		model:PivotTo(CFrame.new(x, footY + box.Y / 2, z))
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				finish(d, d.Color, d.Parent :: Instance)
			end
		end
		model.Parent = parent
		return
	end
	local trunk = newPart(name .. "_Trunk", Enum.PartType.Cylinder)
	trunk.Size = Vector3.new(P.TrunkHeight, P.TrunkDiameter, P.TrunkDiameter)
	trunk.CFrame = CFrame.new(x, footY + P.TrunkHeight / 2, z) * UPRIGHT
	finish(trunk, P.TrunkColor, parent)
	local crown = newPart(name .. "_Crown", Enum.PartType.Ball)
	crown.Size = Vector3.one * P.CrownSize
	crown.CFrame = CFrame.new(x, footY + P.TrunkHeight, z)
	finish(crown, P.CrownColor, parent)
end

local function applyWindow(part: BasePart)
	part.Material = if night then Enum.Material.Neon else Enum.Material.SmoothPlastic
	part.Color = if night then H.Window.NightColor else H.Window.DayColor
end

local function window(name: string, x: number, footY: number, z: number, parent: Instance)
	local size: Vector3 = H.Window.Size
	local part = newPart(name, Enum.PartType.Block)
	part.Size = size
	local pos = Vector3.new(x, footY + size.Y / 2, z)
	part.CFrame = CFrame.lookAt(pos, Vector3.new(COVE_X, pos.Y, COVE_Z))
	finish(part, H.Window.DayColor, parent)
	applyWindow(part)
	table.insert(windows, part)
end

local function setLamp(lit: boolean)
	local part = lamp
	if part == nil then
		return
	end
	part.Material = if lit then Enum.Material.Neon else Enum.Material.SmoothPlastic
	part.Color = if lit then H.Lamp.Color else H.Lamp.DimColor
end

local function tower(name: string, x: number, footY: number, z: number, parent: Instance)
	local T = H.Tower
	local topY: number
	local mesh = MeshFactory.buildPart("lighthouse", Vector3.new(T.MeshWidth, T.Height, T.MeshWidth), MESH_OPTS)
	if mesh then
		mesh.Name = name
		placeMesh(mesh, x, footY, z)
		finish(mesh, T.Colors[1], parent)
		topY = footY + mesh.Size.Y
	else
		local count = #T.Diameters
		local segment = T.Height / count
		for i, diameter in T.Diameters do
			local part = newPart(`{name}_{i}`, Enum.PartType.Cylinder)
			part.Size = Vector3.new(segment, diameter, diameter)
			part.CFrame = CFrame.new(x, footY + segment * (i - 1) + segment / 2, z) * UPRIGHT
			finish(part, T.Colors[i] or T.Colors[1], parent)
		end
		topY = footY + T.Height
	end
	local ball = newPart(name .. "_Lamp", Enum.PartType.Ball)
	ball.Size = Vector3.one * H.Lamp.Size
	ball.CFrame = CFrame.new(x, topY + H.Lamp.Size / 2, z)
	finish(ball, H.Lamp.DimColor, parent)
	lamp = ball
end

local function buildPiece(island: Island, piece: Piece, index: number, parent: Instance)
	local x = island.X + piece.X
	local z = island.Z + piece.Z
	local name = `{island.Id}_{piece.Kind}_{index}`
	if piece.Kind == "Disc" then
		local r = piece.R or 0
		local top = piece.Top or H.ShoreY
		if piece.Wet then
			disc(name .. "_Wet", x, z, r + H.WetRing, H.BaseY, H.WetTop, C.Wet, parent)
		end
		disc(name, x, z, r, H.BaseY, top, colorFor(piece.Color or "Sand", x, z), parent)
	elseif piece.Kind == "Dome" then
		dome(name, x, z, piece.R or 0, geomFor(island.Id, piece), colorFor(piece.Color or "Grass", x, z), parent)
	elseif piece.Kind == "Palm" then
		palm(name, x, surfaceY(island, piece.X, piece.Z), z, parent)
	elseif piece.Kind == "Window" then
		window(name, x, surfaceY(island, piece.X, piece.Z), z, parent)
	elseif piece.Kind == "Tower" then
		tower(name, x, surfaceY(island, piece.X, piece.Z), z, parent)
	end
end

-- Stack dome geometry, validated once per entry (shared by the build and the bounds check).
local function stackGeom(index: number, st: HorizonData.Stack): DomeGeom
	local cached = stackCache[st]
	if cached then
		return cached
	end
	local geom = domeGeom(`Stack_{index}`, st.S / 2, H.ShoreY + H.Stack.HeightFrac * st.S)
	stackCache[st] = geom
	return geom
end

local function stack(index: number, st: HorizonData.Stack, parent: Instance)
	local S = H.Stack
	local name = `Stack_{index}`
	local s, x, z = st.S, st.X, st.Z
	local geom = stackGeom(index, st)
	dome(name, x, z, s / 2, geom, C.Rock, parent)
	local crown = MeshFactory.buildPart("beach_rock", S.CrownScale * s, MESH_OPTS)
	if crown then
		crown.Name = name .. "_Crown"
		placeMesh(crown, x, geom.Top - crown.Size.Y * S.CrownSink, z)
		finish(crown, C.Rock, parent)
	else
		-- Primitive fallback when beach_rock has no mesh id: a Rock block of the same target box, sunk the same way.
		local block = newPart(name .. "_Crown", Enum.PartType.Block)
		block.Size = S.CrownScale * s
		placeMesh(block, x, geom.Top - block.Size.Y * S.CrownSink, z)
		finish(block, C.Rock, parent)
	end
end

-- Builds every island piece of one tier into per-island subfolders.
local function buildTier(folder: Folder, detail: boolean)
	for _, island in HorizonData.Islands do
		local sub: Folder? = nil
		for index, piece in island.Pieces do
			if (piece.Detail == true) ~= detail then
				continue
			end
			if sub == nil then
				local f = Instance.new("Folder")
				f.Name = island.Id
				f.Parent = folder
				sub = f
			end
			buildPiece(island, piece, index, sub :: Folder)
		end
	end
	if detail then
		for index, st in HorizonData.Stacks do
			stack(index, st, folder)
		end
	end
end

local function countParts(folder: Folder?): number
	if folder == nil then
		return 0
	end
	local n = 0
	for _, d in folder:GetDescendants() do
		if d:IsA("BasePart") then
			n += 1
		end
	end
	return n
end

local function checkBudget()
	local total = countParts(baseFolder) + countParts(detailFolder)
	if total > H.MaxParts then
		warn(`[Horizon] {total} parts exceed Config.Horizon.MaxParts ({H.MaxParts})`)
	end
end

-- Square footprint (centre +- radius) must miss the playable rectangle and stay inside the Sea edge.
local function checkFootprint(label: string, x: number, z: number, r: number)
	if x + r > PLAY_MIN_X and x - r < PLAY_MAX_X and z + r > PLAY_MIN_Z and z - r < PLAY_MAX_Z then
		warn(`[Horizon] {label} at ({x}, {z}) r {r} intersects the playable area + ClearMargin`)
	end
	if math.abs(x) + r > SEA_LIMIT or math.abs(z) + r > SEA_LIMIT then
		warn(`[Horizon] {label} at ({x}, {z}) r {r} reaches past the Sea edge - SeaMargin ({SEA_LIMIT})`)
	end
end

local function checkBounds()
	local towerRadius = math.max(H.Tower.MeshWidth, H.Tower.Diameters[1] or H.Tower.MeshWidth) / 2
	for _, island in HorizonData.Islands do
		for index, piece in island.Pieces do
			local r: number
			if piece.Kind == "Disc" then
				r = (piece.R or 0) + (if piece.Wet then H.WetRing else 0)
			elseif piece.Kind == "Dome" then
				-- The sphere's horizontal extent (its radius) exceeds the ShoreY circle radius whenever h < r.
				r = geomFor(island.Id, piece).R
			elseif piece.Kind == "Palm" then
				r = H.Palm.Size.X / 2
			elseif piece.Kind == "Window" then
				r = H.Window.Size.X / 2
			else
				r = towerRadius
			end
			checkFootprint(`{island.Id} {piece.Kind} #{index}`, island.X + piece.X, island.Z + piece.Z, r)
		end
	end
	for index, st in HorizonData.Stacks do
		checkFootprint(`Stack #{index}`, st.X, st.Z, stackGeom(index, st).R)
	end
end

local function blinkStep(gen: number)
	if gen ~= blinkGen then
		return
	end
	setLamp(true)
	task.delay(H.Lamp.OnTime, function()
		if gen ~= blinkGen then
			return
		end
		setLamp(false)
		task.delay(math.max(H.Lamp.BlinkPeriod - H.Lamp.OnTime, 0), blinkStep, gen)
	end)
end

local function setNight(isNight: boolean)
	night = isNight
	for _, part in windows do
		applyWindow(part)
	end
	-- Any new state ends the running chain; night starts a fresh one.
	blinkGen += 1
	if night then
		blinkStep(blinkGen)
	else
		setLamp(false)
	end
end

local function refreshDetail()
	local folder = root
	if folder == nil then
		return
	end
	local want = Quality.level() >= H.DetailQuality
	if want and detailFolder == nil then
		if detailBuilding then
			return
		end
		detailBuilding = true
		local f = Instance.new("Folder")
		f.Name = H.DetailFolder
		buildTier(f, true)
		detailFolder = f
		detailBuilding = false
		checkBudget()
		-- The level may have changed while meshes loaded: re-read it.
		want = Quality.level() >= H.DetailQuality
	end
	local detail = detailFolder
	if detail then
		detail.Parent = if want then folder else nil
	end
end

function Horizon.start()
	if started then
		return
	end
	started = true

	local folder = Instance.new("Folder")
	folder.Name = H.FolderName
	folder.Parent = Workspace
	root = folder

	checkBounds()

	night = WorldClock.isNight()
	TideController.nightChanged:Connect(setNight)

	local base = Instance.new("Folder")
	base.Name = H.BaseFolder
	buildTier(base, false)
	base.Parent = folder
	baseFolder = base
	checkBudget()
	setNight(night)

	local ok, err = pcall(function()
		local settings = UserSettings():GetService("UserGameSettings")
		settings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(refreshDetail)
	end)
	if not ok then
		warn(`[Horizon] graphics level changes not watched: {tostring(err)}`)
	end
	refreshDetail()
end

return Horizon
