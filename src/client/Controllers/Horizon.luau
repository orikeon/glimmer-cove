--!strict
-- Horizon islands (T92, rebuilt on meshes in T95, GDD 8): client-only distant island silhouettes, sea stacks and a
-- far lighthouse. Pure decor built ONCE locally into Workspace.Horizon (like the Sea Part): never streamed, never on
-- the server, never counted by Perf.MaxWorldParts / MapAudit / MapProbe. Every part is anchored, non-collidable,
-- non-touchable and non-queryable (ignored by ground, mouse and camera rays), Transparency 0, matte H.Material
-- (Plastic, Reflectance 0, T98/T99); lights are Neon only while lit.
-- Layout in shared/Data/Horizon, tuning in Config.Horizon. Base folder always shown; Detail folder (built lazily)
-- only at Quality.level() >= DetailQuality, toggled by Quality.onChanged. Night: village windows glow and the
-- far lamp blinks through one task.delay chain guarded by a generation counter.
-- T95: islands are MeshFactory models (primitive Block + Wedge ridge when a mesh has no ids, never Balls / Cylinders).
-- Every static piece rides the tide: its CFrame is stored relative to the waterline once and all of them are moved
-- with one workspace:BulkMoveTo when WorldClock.tide().Level moved more than TideStep, bottoms Sink below the water,
-- so nothing ever shows under the semi-transparent Sea. Palms, windows and the lighthouse are snapped onto the island
-- mesh by a downward ray limited to that model.
-- T96: after the uniform fit (and quarter turn) every island mesh is stretched per axis to its Data/Horizon box
-- (factors clamped to [1, MaxStretch]); Sink, snaps and footprint checks all use the stretched geometry.
-- T93 living horizon: a primitive sailboat (Detail tier) circling the origin, position derived from WorldClock.now()
-- so every client sees it in the same place, riding the tide level; gull flocks (graphics >= Gulls.MinQuality, day
-- only) over the cove, all wings moved with one workspace:BulkMoveTo. One throttled Heartbeat (LifeInterval) drives
-- the tide ride, the boat and the gulls; hidden tiers do no per-tick work.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
type Stack = HorizonData.Stack
type Spot = HorizonData.Spot
type ColorKey = HorizonData.ColorKey
-- Parts of one tier with their CFrames relative to the waterline (Y 0) and the level they currently sit at.
type Tier = { Parts: { BasePart }, Rel: { CFrame }, Level: number }
-- A built island piece: Frame = centre + design yaw relative to the waterline, Ext = built box in that frame.
type Built = { Model: Model, Frame: CFrame, Ext: Vector3 }

local H = Config.Horizon
local C = H.Colors
local SF = Config.World.SeaFloor
local COLORS: { [string]: Color3 } = { Sand = C.Sand, Grass = C.Grass, Rock = C.Rock }

-- Playable rectangle (SeaFloor + walls + ClearMargin) and the Sea edge limit for the bounds check.
local CLEAR = Config.World.WallThickness + H.ClearMargin
local PLAY_MIN_X = SF.MinX - CLEAR
local PLAY_MAX_X = SF.MaxX + CLEAR
local PLAY_MIN_Z = SF.MinZ - CLEAR
local PLAY_MAX_Z = SF.MaxZ + CLEAR
local PLAY_CX = (PLAY_MIN_X + PLAY_MAX_X) / 2
local PLAY_CZ = (PLAY_MIN_Z + PLAY_MAX_Z) / 2
local PLAY_HX = (PLAY_MAX_X - PLAY_MIN_X) / 2
local PLAY_HZ = (PLAY_MAX_Z - PLAY_MIN_Z) / 2
local SEA_LIMIT = math.min(Config.Water.Size.X, Config.Water.Size.Z) / 2 - H.SeaMargin
-- Windows face the middle of the playable area.
local COVE_X = (SF.MinX + SF.MaxX) / 2
local COVE_Z = (SF.MinZ + SF.MaxZ) / 2
-- Cylinder axis is X: roll it upright.
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)
local QUARTER_TURN = CFrame.Angles(0, math.pi / 2, 0)
-- Props (palms, lighthouse, stacks): cheap far-away rendering, Box collision fidelity, never collidable.
local MESH_OPTS: MeshFactory.Opts = {
	Anchored = true,
	CanCollide = false,
	PreciseCollision = false,
	RenderFidelity = Enum.RenderFidelity.Performance,
}
-- T97: every island keeps its own texture (distance haze comes only from Lighting.Atmosphere). NOTE: PreciseCollision
-- (CollisionFidelity Default) because raycasts hit the collision geometry, not the render mesh: with Box fidelity the
-- surface snap would put palms on the box top.
local ISLAND_OPTS: MeshFactory.Opts = {
	Anchored = true,
	CanCollide = false,
	PreciseCollision = true,
	RenderFidelity = Enum.RenderFidelity.Performance,
}

local S = H.Ship
local G = H.Gulls
local TAU = 2 * math.pi
local HALF_SPAN = G.Span / 2
local DIHEDRAL = math.rad(G.DihedralDeg)
local FLAP = math.rad(G.FlapDeg)
local FLAP_SPAN = 1 - G.GlideFrac
-- Wing Wedge local Y (span) turned outward; the triangle tip sits at local +Z (swept back, bird forward is -Z).
-- Each wing is HALF_SPAN long, so its centre sits HALF_SPAN / 2 out from the bird's centre line.
local RIGHT_WING = CFrame.new(HALF_SPAN / 2, 0, 0) * CFrame.Angles(0, 0, -math.pi / 2)
local LEFT_WING = CFrame.new(-HALF_SPAN / 2, 0, 0) * CFrame.Angles(0, 0, math.pi / 2)

type Gull = { Left: BasePart, Right: BasePart, Radius: number, Height: number, Offset: number, Phase: number }
type Flock = { Centre: Vector3, Radius: number, Speed: number, Dir: number, Birds: { Gull } }

local Horizon = {}

local started = false
local root: Folder? = nil
local baseFolder: Folder? = nil
local detailFolder: Folder? = nil
local detailBuilding = false
local detailShown = false

local night = false
local windows: { BasePart } = {}
local lamp: BasePart? = nil
local blinkGen = 0

-- T95 tide ride state.
local baseTier: Tier = { Parts = {}, Rel = {}, Level = 0 }
local detailTier: Tier = { Parts = {}, Rel = {}, Level = 0 }
local builtPieces: { [Piece]: Built } = {}
local tideParts: { BasePart } = {}
local tideFrames: { CFrame } = {}
local snapWarned = false
-- Boat circle samples (XZ) for the clearance check of every built footprint.
local shipXs: { number } = {}
local shipZs: { number } = {}

-- T93 life state.
local shipModel: Model? = nil
local lantern: BasePart? = nil
local shipShown = false
local gullFolder: Folder? = nil
local flocks: { Flock } = {}
local gullsShown = false
local lifeElapsed = 0
-- Reused BulkMoveTo buffers (cleared every tick).
local moveParts: { BasePart } = {}
local moveFrames: { CFrame } = {}

local function finish(part: BasePart, color: Color3, parent: Instance)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Locked = true
	part.Transparency = 0
	-- T98/T99: Plastic (rougher than SmoothPlastic, near-uniform fine noise) so mesh textures stay clean with little
	-- specular / sky reflection; the previous patterned material smeared the textures and was removed (T99).
	part.Material = H.Material
	part.Reflectance = 0
	part.Color = color
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	-- MeshParts get RenderFidelity Performance and their CollisionFidelity at creation (MESH_OPTS / ISLAND_OPTS):
	-- both are write-protected afterwards.
	part.Parent = parent
end

local function newPart(name: string, shape: Enum.PartType): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = shape
	return part
end

local function newWedge(name: string, size: Vector3): WedgePart
	local part = Instance.new("WedgePart")
	part.Name = name
	part.Size = size
	return part
end

local function colorOf(key: ColorKey): Color3
	return COLORS[key] or C.Sand
end

-- Records every BasePart under root with its CFrame relative to the tier's current waterline.
local function register(tier: Tier, rootInstance: Instance)
	local offset = Vector3.new(0, tier.Level, 0)
	for _, d in rootInstance:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(tier.Parts, d)
			table.insert(tier.Rel, d.CFrame - offset)
		end
	end
end

local function appendTier(tier: Tier, level: number)
	local offset = Vector3.new(0, level, 0)
	for i, part in tier.Parts do
		table.insert(tideParts, part)
		table.insert(tideFrames, tier.Rel[i] + offset)
	end
	tier.Level = level
end

local function flushTide()
	if #tideParts > 0 then
		Workspace:BulkMoveTo(tideParts, tideFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	table.clear(tideParts)
	table.clear(tideFrames)
end

-- Throttled tide ride: Base and the shown Detail tier follow the level in one BulkMoveTo.
local function updateTide(t: number)
	local level = WorldClock.tide(t).Level
	if math.abs(level - baseTier.Level) <= H.TideStep then
		return
	end
	appendTier(baseTier, level)
	if detailShown then
		appendTier(detailTier, level)
	end
	flushTide()
end

-- Primitive island / stack inside the target box, centred on the origin (pivot = box centre like a mesh model).
-- withBlock: flat Block + Wedge ridge on it (island); otherwise the Wedge pair fills the whole box (stack).
local function ridgeModel(name: string, size: Vector3, withBlock: boolean, blockColor: Color3, ridgeColor: Color3): (Model, Vector3)
	local F = H.Fallback
	local model = Instance.new("Model")
	model.Name = name
	local bottom = -size.Y / 2
	local length = size.X
	local depth = size.Z
	local boxDepth = size.Z
	if withBlock then
		local blockHeight = size.Y * F.BlockHeight
		boxDepth = size.Z * F.BlockDepth
		local block = newPart("Base", Enum.PartType.Block)
		block.Size = Vector3.new(size.X, blockHeight, boxDepth)
		block.CFrame = CFrame.new(0, bottom + blockHeight / 2, 0)
		finish(block, blockColor, model)
		bottom += blockHeight
		length = size.X * F.RidgeLength
		depth = boxDepth * F.RidgeDepth
	end
	-- NOTE: the ridge tops out at Size.Y (block + wedges) so the fallback fills exactly the target box.
	local ridgeHeight = size.Y / 2 - bottom
	local half = depth / 2
	-- Default Wedge: vertical face at +Z, slope down to -Z. Front half keeps it, back half is turned around:
	-- the two vertical faces meet on the centre line and form the ridge.
	local front = newWedge("RidgeFront", Vector3.new(length, ridgeHeight, half))
	front.CFrame = CFrame.new(0, bottom + ridgeHeight / 2, -half / 2)
	finish(front, ridgeColor, model)
	local back = newWedge("RidgeBack", Vector3.new(length, ridgeHeight, half))
	back.CFrame = CFrame.new(0, bottom + ridgeHeight / 2, half / 2) * CFrame.Angles(0, math.pi, 0)
	finish(back, ridgeColor, model)
	model.WorldPivot = CFrame.identity
	return model, Vector3.new(size.X, size.Y, boxDepth)
end

-- MeshFactory model with the Horizon finish (each part keeps its own colour / texture); nil when the mesh has no ids.
local function meshModel(mesh: string, target: Vector3, opts: MeshFactory.Opts): (Model?, Vector3?)
	local model, box = MeshFactory.build(mesh, target, opts)
	if model == nil or box == nil then
		return nil, nil
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			finish(d, d.Color, d.Parent :: Instance)
		end
	end
	return model, box
end

-- Rotation snapped to the nearest quarter-turn yaw (MeshFactory parts are upright: yaw only).
local function quarterYaw(rot: CFrame): CFrame
	local look = rot.LookVector
	local quarter = math.pi / 2
	local yaw = math.atan2(-look.X, -look.Z)
	return CFrame.Angles(0, math.round(yaw / quarter) * quarter, 0)
end

-- T96: per-axis stretch of a freshly built island model (model frame, i.e. before the quarter turn) so its box
-- reaches the target box. Factors f = target / box (box = the uniform fit) clamped to [1, MaxStretch]: a mesh is
-- never squashed. Returns the stretched box and whether a factor was clamped at MaxStretch.
local function stretch(model: Model, box: Vector3, target: Vector3): (Vector3, boolean)
	local maxStretch = H.MaxStretch
	local need = target / box
	local f = need:Max(Vector3.one):Min(Vector3.one * maxStretch)
	local clamped = need.X > maxStretch or need.Y > maxStretch or need.Z > maxStretch
	local stretched = box * f
	local pivot = model:GetPivot()
	local parts: { BasePart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	if #parts == 1 then
		-- NOTE: a box yawed by a non-right angle (the horizon meshes record about 16 degrees in Meshes.luau) cannot be
		-- stretched along the model axes without shear, and keeping that yaw makes the stretched strip overshoot its
		-- box (the atoll would span about 100 studs instead of 70). Single-part islands therefore drop the residual
		-- yaw (kept to the nearest quarter turn, e.g. island_green's 90 degrees) and their part fills the stretched
		-- box exactly, centred on the pivot: the box, Sink, snaps and footprint checks then match the geometry.
		local part = parts[1]
		local rot = quarterYaw(pivot:ToObjectSpace(part.CFrame).Rotation)
		local size = rot:VectorToObjectSpace(stretched)
		part.Size = Vector3.new(math.abs(size.X), math.abs(size.Y), math.abs(size.Z))
		part.CFrame = pivot * rot
	elseif #parts > 1 then
		-- Multi-part: offsets scaled by f, sizes by f mapped through each part's rotation (no shear), box measured.
		local lo = Vector3.one * math.huge
		local hi = -lo
		for _, part in parts do
			local rel = pivot:ToObjectSpace(part.CFrame)
			local r = rel.Rotation
			local xv, yv, zv = r.XVector, r.YVector, r.ZVector
			part.Size *= Vector3.new((xv * f).Magnitude, (yv * f).Magnitude, (zv * f).Magnitude)
			local pos = rel.Position * f
			part.CFrame = pivot * (CFrame.new(pos) * r)
			local half = part.Size / 2
			local ext = Vector3.new(
				math.abs(xv.X) * half.X + math.abs(yv.X) * half.Y + math.abs(zv.X) * half.Z,
				math.abs(xv.Y) * half.X + math.abs(yv.Y) * half.Y + math.abs(zv.Y) * half.Z,
				math.abs(xv.Z) * half.X + math.abs(yv.Z) * half.Y + math.abs(zv.Z) * half.Z
			)
			lo = lo:Min(pos - ext)
			hi = hi:Max(pos + ext)
		end
		stretched = hi - lo
	end
	-- Keep the model pivot where it was (PivotOffset is relative to the moved / resized primary part).
	local primary = model.PrimaryPart
	if primary then
		primary.PivotOffset = primary.CFrame:ToObjectSpace(pivot)
	else
		model.WorldPivot = pivot
	end
	return stretched, clamped
end

-- Island model, its box in the design frame and the extra yaw (radians) applied on top of the piece Yaw.
local function islandModel(label: string, piece: Piece): (Model, Vector3, CFrame)
	local target = piece.Size
	local model, box = meshModel(piece.Mesh, target, ISLAND_OPTS)
	local turned = false
	-- Target in the model's own frame (before the quarter turn).
	local modelTarget = target
	-- NOTE: the uniform fit keeps the mesh's own long axis. When it lies across the target's long axis, the mesh is
	-- fitted into the swapped target and turned a quarter, so the T96 stretch works along the mesh's own long axis.
	if model and box and target.X ~= target.Z and box.X ~= box.Z and (box.X > box.Z) ~= (target.X > target.Z) then
		local swappedTarget = Vector3.new(target.Z, target.Y, target.X)
		local swapped, swappedBox = meshModel(piece.Mesh, swappedTarget, ISLAND_OPTS)
		if swapped and swappedBox then
			model:Destroy()
			model = swapped
			box = swappedBox
			modelTarget = swappedTarget
			turned = true
		end
	end
	if model and box then
		-- T96: stretch per axis to the layout box before anything is placed or snapped on it.
		local built, clamped = stretch(model, box, modelTarget)
		local ext = if turned then Vector3.new(built.Z, built.Y, built.X) else built
		local tol = H.FitTolerance
		if clamped and (ext.X < target.X * tol or ext.Y < target.Y * tol or ext.Z < target.Z * tol) then
			warn(
				`[Horizon] {label} ({piece.Mesh}): stretched box {math.floor(ext.X)} x {math.floor(ext.Y)} x {math.floor(ext.Z)} is much smaller than the target {target.X} x {target.Y} x {target.Z} (stretch capped at MaxStretch {H.MaxStretch})`
			)
		end
		return model, ext, if turned then QUARTER_TURN else CFrame.identity
	end
	local fallback, fallbackBox = ridgeModel(label, target, true, colorOf(piece.Ground or "Sand"), colorOf("Grass"))
	return fallback, fallbackBox, CFrame.identity
end

-- Boat path point (XZ) at a lap angle; counter-clockwise seen from above (+X towards -Z).
local function shipPoint(angle: number): (number, number)
	return S.Radius * math.cos(angle), -S.Radius * math.sin(angle)
end

-- Built footprint (rotated box from GetBoundingBox): outside the walls + ClearMargin rectangle, inside the Sea edge
-- - SeaMargin, and Ship.Clearance away from every boat path sample.
local function checkFootprint(label: string, model: Model)
	local cf, size = model:GetBoundingBox()
	local p = cf.Position
	local ax, az = cf.XVector, cf.ZVector
	local hx, hz = size.X / 2, size.Z / 2
	-- World-axis half extents of the rotated footprint.
	local ex = math.abs(ax.X) * hx + math.abs(az.X) * hz
	local ez = math.abs(ax.Z) * hx + math.abs(az.Z) * hz
	-- Separating axis test against the playable rectangle (world X, world Z, box X, box Z).
	local dx, dz = PLAY_CX - p.X, PLAY_CZ - p.Z
	local overlap = math.abs(dx) <= ex + PLAY_HX
		and math.abs(dz) <= ez + PLAY_HZ
		and math.abs(dx * ax.X + dz * ax.Z) <= hx + math.abs(ax.X) * PLAY_HX + math.abs(ax.Z) * PLAY_HZ
		and math.abs(dx * az.X + dz * az.Z) <= hz + math.abs(az.X) * PLAY_HX + math.abs(az.Z) * PLAY_HZ
	if overlap then
		warn(`[Horizon] {label} at ({math.floor(p.X)}, {math.floor(p.Z)}) intersects the playable area + ClearMargin`)
	end
	if math.abs(p.X) + ex > SEA_LIMIT or math.abs(p.Z) + ez > SEA_LIMIT then
		warn(`[Horizon] {label} at ({math.floor(p.X)}, {math.floor(p.Z)}) reaches past the Sea edge - SeaMargin ({SEA_LIMIT})`)
	end
	local nearest = math.huge
	for i, x in shipXs do
		local qx, qz = x - p.X, shipZs[i] - p.Z
		local lx = math.max(math.abs(qx * ax.X + qz * ax.Z) - hx, 0)
		local lz = math.max(math.abs(qx * az.X + qz * az.Z) - hz, 0)
		nearest = math.min(nearest, math.sqrt(lx * lx + lz * lz))
	end
	if nearest < S.Clearance then
		warn(`[Horizon] Ship path passes {math.floor(nearest)} studs from {label} (Ship.Clearance {S.Clearance})`)
	end
end

-- World XZ of a spot (fractions of the built half box in the design frame).
local function spotXZ(rec: Built, spot: Spot): (number, number)
	local p = rec.Frame:PointToWorldSpace(Vector3.new(spot.U * rec.Ext.X / 2, 0, spot.V * rec.Ext.Z / 2))
	return p.X, p.Z
end

-- Surface Y relative to the waterline under (x, z) on this island model only; nil when the ray misses it.
local function snap(rec: Built, x: number, z: number): number?
	local level = baseTier.Level
	local top = level + rec.Frame.Y + rec.Ext.Y / 2 + H.RayMargin
	local parts: { BasePart } = {}
	for _, d in rec.Model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanQuery = true
			table.insert(parts, d)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { rec.Model }
	local hit = Workspace:Raycast(Vector3.new(x, top, z), Vector3.new(0, -(rec.Ext.Y + 2 * H.RayMargin), 0), params)
	for _, part in parts do
		part.CanQuery = false
	end
	if hit then
		return hit.Position.Y - level
	end
	return nil
end

local function missed(label: string)
	if snapWarned or not RunService:IsStudio() then
		return
	end
	snapWarned = true
	warn(`[Horizon] {label}: surface-snap ray missed its island, skipped (further misses are not reported)`)
end

local function placeMesh(part: BasePart, x: number, footY: number, z: number)
	part.CFrame = CFrame.new(x, footY + part.Size.Y / 2, z) * part.CFrame.Rotation
end

local function palm(name: string, x: number, footY: number, z: number, parent: Instance)
	local P = H.Palm
	local foot = footY - P.FootSink
	local model, box = MeshFactory.build("palm_tree", P.Size, MESH_OPTS)
	if model and box then
		model.Name = name
		model:PivotTo(CFrame.new(x, foot + box.Y / 2, z))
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
	trunk.CFrame = CFrame.new(x, foot + P.TrunkHeight / 2, z) * UPRIGHT
	finish(trunk, P.TrunkColor, parent)
	-- Crown: the same two-Wedge ridge as the island fallback (no Ball), sitting on the trunk top.
	local crownSize = Vector3.new(P.CrownSize, P.CrownHeight, P.CrownSize)
	local crown = ridgeModel(name .. "_Crown", crownSize, false, P.CrownColor, P.CrownColor)
	crown:PivotTo(CFrame.new(x, foot + P.TrunkHeight + P.CrownHeight / 2, z))
	crown.Parent = parent
end

local function applyWindow(part: BasePart)
	part.Material = if night then Enum.Material.Neon else H.Material
	part.Color = if night then H.Window.NightColor else H.Window.DayColor
end

local function window(name: string, x: number, footY: number, z: number, parent: Instance)
	local size: Vector3 = H.Window.Size
	local part = newPart(name, Enum.PartType.Block)
	part.Size = size
	local pos = Vector3.new(x, footY - H.Window.FootSink + size.Y / 2, z)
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
	part.Material = if lit then Enum.Material.Neon else H.Material
	part.Color = if lit then H.Lamp.Color else H.Lamp.DimColor
end

-- Lighthouse on the islet: snapped at the islet centre, else on the islet box top.
local function tower(name: string, rec: Built, parent: Instance)
	local T = H.Tower
	local x, z = rec.Frame.X, rec.Frame.Z
	local rel = snap(rec, x, z) or (rec.Frame.Y + rec.Ext.Y / 2)
	local footY = baseTier.Level + rel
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
	-- NOTE: the lamp stays a small Neon Ball by spec (T95 item 3: "Lamp Neon Ball on the tower top"); it is a light,
	-- not island / ridge geometry, and it sits on the tower top far above the waterline.
	local ball = newPart(name .. "_Lamp", Enum.PartType.Ball)
	ball.Size = Vector3.one * H.Lamp.Size
	ball.CFrame = CFrame.new(x, topY + H.Lamp.Size / 2, z)
	finish(ball, H.Lamp.DimColor, parent)
	lamp = ball
end

-- Island mesh (Base tier) with its bottom Sink below the current waterline; footprint checked on the built box.
local function buildIsland(island: Island, index: number, piece: Piece, parent: Instance): Built
	local label = `{island.Id}_{index}`
	local model, ext, turn = islandModel(label, piece)
	model.Name = label
	local frame = CFrame.new(piece.X, ext.Y / 2 - H.Sink, piece.Z) * CFrame.Angles(0, math.rad(piece.Yaw), 0)
	model:PivotTo((frame * turn) + Vector3.new(0, baseTier.Level, 0))
	model.Parent = parent
	local rec: Built = { Model = model, Frame = frame, Ext = ext }
	builtPieces[piece] = rec
	checkFootprint(label, model)
	return rec
end

local function stack(index: number, st: Stack, parent: Instance)
	local St = H.Stack
	local name = `Stack_{index}`
	local target = St.Size * st.S
	local model: Model
	local box: Vector3
	local mesh, meshBox = meshModel("beach_rock", target, MESH_OPTS)
	if mesh and meshBox then
		model, box = mesh, meshBox
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Color = C.Rock
			end
		end
	else
		model, box = ridgeModel(name, target, false, C.Rock, C.Rock)
	end
	model.Name = name
	local yaw = math.rad(index * St.YawStep)
	model:PivotTo(CFrame.new(st.X, detailTier.Level - H.Sink + box.Y / 2, st.Z) * CFrame.Angles(0, yaw, 0))
	model.Parent = parent
	checkFootprint(name, model)
end

local function subFolder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

-- Base: island meshes + lighthouse. Built straight into the parented folder (the snap rays need them in Workspace).
local function buildBase(folder: Folder)
	for _, island in HorizonData.Islands do
		local sub = subFolder(folder, island.Id)
		for index, piece in island.Pieces do
			local rec = buildIsland(island, index, piece, sub)
			if piece.Tower then
				tower(`{island.Id}_{index}_Tower`, rec, sub)
			end
		end
	end
	register(baseTier, folder)
end

-- Detail: palms and windows snapped onto the built Base islands, plus the sea stacks. Placed at detailTier.Level.
local function buildDetail(folder: Folder)
	detailTier.Level = baseTier.Level
	for _, island in HorizonData.Islands do
		local sub: Folder? = nil
		for index, piece in island.Pieces do
			local rec = builtPieces[piece]
			if rec == nil or (piece.Palms == nil and piece.Windows == nil) then
				continue
			end
			local target = sub or subFolder(folder, island.Id)
			sub = target
			for i, spot in piece.Palms or {} do
				local name = `{island.Id}_{index}_Palm_{i}`
				local x, z = spotXZ(rec, spot)
				local rel = snap(rec, x, z)
				if rel then
					palm(name, x, detailTier.Level + rel, z, target)
				else
					missed(name)
				end
			end
			for i, spot in piece.Windows or {} do
				local name = `{island.Id}_{index}_Window_{i}`
				local x, z = spotXZ(rec, spot)
				local rel = snap(rec, x, z)
				if rel then
					window(name, x, detailTier.Level + rel, z, target)
				else
					missed(name)
				end
			end
		end
	end
	for index, st in HorizonData.Stacks do
		stack(index, st, folder)
	end
	register(detailTier, folder)
end

local function countParts(folder: Instance?): number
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
	local total = countParts(baseFolder) + countParts(detailFolder) + countParts(shipModel) + countParts(gullFolder)
	if total > H.MaxParts then
		warn(`[Horizon] {total} parts exceed Config.Horizon.MaxParts ({H.MaxParts})`)
	end
end

-- T93: sample the boat circle every SampleDeg (kept for the per-footprint clearance check) and test it against the
-- walls + ClearMargin rectangle.
local function checkShipPath()
	local step = math.rad(S.SampleDeg)
	if step <= 0 then
		warn("[Horizon] Ship.SampleDeg must be positive, path not checked")
		return
	end
	local clear = S.Clearance
	table.clear(shipXs)
	table.clear(shipZs)
	for i = 0, math.ceil(TAU / step) - 1 do
		local x, z = shipPoint(i * step)
		table.insert(shipXs, x)
		table.insert(shipZs, z)
	end
	for i, x in shipXs do
		local z = shipZs[i]
		if x > PLAY_MIN_X - clear and x < PLAY_MAX_X + clear and z > PLAY_MIN_Z - clear and z < PLAY_MAX_Z + clear then
			warn(`[Horizon] Ship path at ({x}, {z}) is within {clear} studs of the walls + ClearMargin rectangle`)
			break
		end
	end
end

local function applyLantern()
	local part = lantern
	if part == nil then
		return
	end
	part.Material = if night then Enum.Material.Neon else H.Material
	part.Color = if night then S.LanternColor else S.LanternDimColor
end

-- Seven primitives in the boat's local frame (forward -Z, pivot at the hull bottom centre).
local function buildShip(): Model
	local model = Instance.new("Model")
	model.Name = H.ShipName
	local hullSize: Vector3 = S.Hull
	local deck = hullSize.Y
	local function put(part: BasePart, cf: CFrame, color: Color3)
		part.CFrame = cf
		finish(part, color, model)
	end

	local hull = newPart("Hull", Enum.PartType.Block)
	hull.Size = hullSize
	put(hull, CFrame.new(0, deck / 2, 0), S.WoodColor)

	-- Default Wedge: full face at +Z (against the hull front), slope down to the -Z edge: a raked bow.
	local bow = newWedge("Bow", Vector3.new(hullSize.X, deck, S.BowLength))
	put(bow, CFrame.new(0, deck / 2, -hullSize.Z / 2 - S.BowLength / 2), S.WoodColor)

	local cabinSize: Vector3 = S.Cabin
	local cabin = newPart("Cabin", Enum.PartType.Block)
	cabin.Size = cabinSize
	put(cabin, CFrame.new(0, deck + cabinSize.Y / 2, S.CabinZ), S.CabinColor)

	local mast = newPart("Mast", Enum.PartType.Cylinder)
	mast.Size = Vector3.new(S.MastHeight, S.MastDiameter, S.MastDiameter)
	put(mast, CFrame.new(0, deck + S.MastHeight / 2, S.MastZ) * UPRIGHT, S.MastColor)

	local footY = deck + S.SailLift
	local mainSize: Vector3 = S.MainSail
	-- Turned half a lap: the vertical edge runs up the mast, the foot runs aft.
	local main = newWedge("MainSail", mainSize)
	put(main, CFrame.new(0, footY + mainSize.Y / 2, S.MastZ + mainSize.Z / 2) * CFrame.Angles(0, math.pi, 0), S.SailColor)

	local jibSize: Vector3 = S.Jib
	-- Default orientation: the vertical edge at +Z sits against the mast, the foot runs forward.
	local jib = newWedge("Jib", jibSize)
	put(jib, CFrame.new(0, footY + jibSize.Y / 2, S.MastZ - jibSize.Z / 2), S.SailColor)

	local ball = newPart("Lantern", Enum.PartType.Ball)
	ball.Size = Vector3.one * S.LanternSize
	put(ball, CFrame.new(0, deck + S.MastHeight + S.LanternSize / 2, S.MastZ), S.LanternDimColor)
	lantern = ball
	applyLantern()

	model.WorldPivot = CFrame.identity
	return model
end

local function updateShip(t: number)
	local model = shipModel
	if model == nil then
		return
	end
	local angle = (t / S.LapSeconds) * TAU + S.Phase
	local x, z = shipPoint(angle)
	local y = WorldClock.tide(t).Level + S.Draft + S.BobAmp * math.sin(t * S.BobHz * TAU)
	local pos = Vector3.new(x, y, z)
	-- Path tangent (derivative of shipPoint).
	local heading = Vector3.new(-math.sin(angle), 0, -math.cos(angle))
	local roll = math.rad(S.RollDeg) * math.sin(t * S.RollHz * TAU)
	model:PivotTo(CFrame.lookAt(pos, pos + heading) * CFrame.Angles(0, 0, roll))
end

local function newWing(name: string, parent: Instance): BasePart
	local wing = newWedge(name, Vector3.new(G.WingThickness, HALF_SPAN, G.WingChord))
	finish(wing, G.Color, parent)
	return wing
end

local function buildGulls(): Folder
	local folder = Instance.new("Folder")
	folder.Name = H.GullFolder
	local n = 0
	table.clear(flocks)
	for flockIndex, spec in G.Flocks do
		local birds: { Gull } = {}
		for i = 1, spec.Count do
			n += 1
			table.insert(birds, {
				Left = newWing(`Gull_{flockIndex}_{i}_L`, folder),
				Right = newWing(`Gull_{flockIndex}_{i}_R`, folder),
				Radius = G.RadiusJitter * math.sin(n * G.JitterStep),
				Height = G.HeightJitter * math.cos(n * G.JitterStep),
				Offset = (i - 1) * math.rad(G.SpacingDeg),
				Phase = n * G.FlapPhaseStep,
			})
		end
		table.insert(flocks, {
			Centre = spec.Centre,
			Radius = spec.Radius,
			Speed = spec.Speed,
			Dir = spec.Dir,
			Birds = birds,
		})
	end
	return folder
end

-- One BulkMoveTo for every visible wing. all = true ignores the camera cull (first placement after build / show).
local function updateGulls(t: number, all: boolean)
	table.clear(moveParts)
	table.clear(moveFrames)
	local camera = Workspace.CurrentCamera
	local camPos = if camera then camera.CFrame.Position else nil
	for _, flock in flocks do
		if not all and camPos and (flock.Centre - camPos).Magnitude > G.CullDistance then
			continue
		end
		local base = if flock.Radius > 0 then flock.Dir * (flock.Speed / flock.Radius) * t else 0
		for _, bird in flock.Birds do
			local angle = base + flock.Dir * bird.Offset
			local r = flock.Radius + bird.Radius
			local s, c = math.sin(angle), math.cos(angle)
			local bob = G.BobAmp * math.sin((t * G.BobHz + bird.Phase) * TAU)
			local pos = flock.Centre + Vector3.new(r * c, bird.Height + bob, -r * s)
			local heading = Vector3.new(-s, 0, -c) * flock.Dir
			local frame = CFrame.lookAt(pos, pos + heading)
			local cycle = (t * G.FlapHz + bird.Phase) % 1
			local flap = if cycle < G.GlideFrac or FLAP_SPAN <= 0
				then 0
				else math.sin((cycle - G.GlideFrac) / FLAP_SPAN * TAU) * FLAP
			local up = DIHEDRAL + flap
			table.insert(moveParts, bird.Right)
			table.insert(moveFrames, frame * CFrame.Angles(0, 0, up) * RIGHT_WING)
			table.insert(moveParts, bird.Left)
			table.insert(moveFrames, frame * CFrame.Angles(0, 0, -up) * LEFT_WING)
		end
	end
	if #moveParts > 0 then
		Workspace:BulkMoveTo(moveParts, moveFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- Boat at the Detail tier; gulls at Gulls.MinQuality by day. Built lazily, positioned before being shown.
local function refreshLife()
	local folder = root
	if folder == nil then
		return
	end
	local level = Quality.level()
	local built = false
	local now = WorldClock.now()

	local wantShip = level >= H.DetailQuality
	if wantShip and shipModel == nil then
		shipModel = buildShip()
		built = true
	end
	local ship = shipModel
	if ship then
		if wantShip and not shipShown then
			updateShip(now)
		end
		ship.Parent = if wantShip then folder else nil
	end
	shipShown = wantShip and ship ~= nil

	local wantGulls = level >= G.MinQuality and not night
	if wantGulls and gullFolder == nil then
		gullFolder = buildGulls()
		built = true
	end
	local gulls = gullFolder
	if gulls then
		-- Parent first so the first BulkMoveTo acts on parts that are in the DataModel.
		gulls.Parent = if wantGulls then folder else nil
		if wantGulls and not gullsShown then
			updateGulls(now, true)
		end
	end
	gullsShown = wantGulls and gulls ~= nil

	if built then
		checkBudget()
	end
end

-- One throttled Heartbeat: the tide ride (Base always shown) plus the boat and gulls when shown.
local function lifeStep(step: number)
	lifeElapsed += step
	if lifeElapsed < H.LifeInterval then
		return
	end
	lifeElapsed = 0
	local t = WorldClock.now()
	updateTide(t)
	if shipShown then
		updateShip(t)
	end
	if gullsShown then
		updateGulls(t, false)
	end
end

-- Lamp blink chain (night only): one pending task.delay at a time, ended by bumping blinkGen in setNight.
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
	-- T93: lantern glows at night; gulls hide from nightChanged true until false.
	applyLantern()
	refreshLife()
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
		buildDetail(f)
		detailFolder = f
		detailBuilding = false
		checkBudget()
		-- The level may have changed while meshes loaded: re-read it.
		want = Quality.level() >= H.DetailQuality
	end
	local detail = detailFolder
	if detail then
		detail.Parent = if want then folder else nil
		-- A hidden tier is skipped by the tide ride: catch it up with the Base tier when it is shown again
		-- (parented first so the BulkMoveTo acts on parts in the DataModel).
		if want and detailTier.Level ~= baseTier.Level then
			appendTier(detailTier, baseTier.Level)
			flushTide()
		end
	end
	detailShown = want and detail ~= nil
end

-- Quality.onChanged handler: island Detail tier plus the T93 boat / gulls.
local function refresh()
	refreshDetail()
	refreshLife()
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

	checkShipPath()

	night = WorldClock.isNight()
	-- Session-global by design (like the two connections below): Horizon is started once and lives as long as the
	-- client; nothing ever tears Workspace.Horizon down.
	TideController.nightChanged:Connect(setNight)

	baseTier.Level = WorldClock.tide().Level
	local base = Instance.new("Folder")
	base.Name = H.BaseFolder
	base.Parent = folder
	baseFolder = base
	buildBase(base)
	checkBudget()
	setNight(night)

	local _, err = Quality.onChanged(refresh)
	if err then
		warn(`[Horizon] graphics level changes not watched: {err}`)
	end
	refresh()
	-- The single throttled Heartbeat (T93, T95 tide ride); session-global, allocates no Instances or closures.
	RunService.Heartbeat:Connect(lifeStep)
end

return Horizon
