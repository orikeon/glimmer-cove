--!strict
-- Data-driven zone builder (GDD 7.2, 8): build creates a zone row's Slab/Ramp pieces;
-- decorate runs the decorator registered for its Archetype in its own thread.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local Geometry = require(script.Parent:WaitForChild("Geometry"))
local Props = require(script.Parent:WaitForChild("Props"))

type ZoneRow = ZoneUtil.ZoneRow
export type Decorator = (zone: ZoneRow, folder: Folder) -> ()

local ZoneBuilder = {}

local decorators: { [string]: Decorator } = {}

function ZoneBuilder.register(archetype: string, fn: Decorator)
	decorators[archetype] = fn
end

local SLAB = "Slab"
local RAMP = "Ramp"

-- A ramp end whose Y equals a zone slab's nominal Top (any zone: the Glass Flats ramp starts on the kelp
-- floor) lands on that slab's tilted top at its own X/Z (T59), so the seam stays flush.
local function snapY(point: Vector3): number
	local eps = Config.World.SeamEpsilon
	for _, zone in Config.Zones do
		for _, piece in zone.Pieces do
			local top = piece.Top
			if piece.Kind == SLAB and top and math.abs(top - point.Y) <= eps and ZoneUtil.slabCovers(piece, point.X, point.Z) then
				return ZoneUtil.slabTop(piece, point.X, point.Z)
			end
		end
	end
	return point.Y
end

local function snapped(point: Vector3): Vector3
	return Vector3.new(point.X, snapY(point), point.Z)
end

local function buildRamp(from: Vector3, to: Vector3, width: number, style: Geometry.Style, folder: Folder)
	local run = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	if run.Magnitude <= Config.World.SeamEpsilon then
		Geometry.ramp(snapped(from), snapped(to), width, style, folder)
		return
	end
	local side = Vector3.new(-run.Z, 0, run.X).Unit * (width / 2)
	local fromA, fromB = snapped(from + side), snapped(from - side)
	local toA, toB = snapped(to + side), snapped(to - side)
	local eps = Config.World.SeamEpsilon
	if math.abs(fromA.Y - fromB.Y) <= eps and math.abs(toA.Y - toB.Y) <= eps then
		-- Both ends level across the width: one tilted block.
		local f = Vector3.new(from.X, (fromA.Y + fromB.Y) / 2, from.Z)
		local t = Vector3.new(to.X, (toA.Y + toB.Y) / 2, to.Z)
		Geometry.ramp(f, t, width, style, folder)
	else
		-- An end lies on a slab edge that slopes across the ramp (island -> Kelp / Coral): two flush triangles.
		Geometry.quad(fromA, toA, toB, fromB, Config.World.RampThickness, style, folder)
	end
end

local function buildPiece(zone: ZoneRow, index: number, piece: any, folder: Folder)
	local style = Geometry.style(piece.Material, piece.Color, piece.Variant)
	if piece.Kind == SLAB then
		local minX, maxX, minZ, maxZ = piece.MinX, piece.MaxX, piece.MinZ, piece.MaxZ
		local top, bottom = piece.Top, piece.Bottom
		if minX and maxX and minZ and maxZ and top and bottom then
			-- Tilted towards the sea (T59); slabTop only reads the coordinate along the slab's axis.
			local axis = ZoneUtil.slabAxis(piece)
			local loX, hiX = math.min(minX, maxX), math.max(minX, maxX)
			local loZ, hiZ = math.min(minZ, maxZ), math.max(minZ, maxZ)
			local topAtMin = ZoneUtil.slabTop(piece, loX, loZ)
			local topAtMax = ZoneUtil.slabTop(piece, hiX, hiZ)
			Geometry.tiltedSlab(minX, maxX, minZ, maxZ, axis, topAtMin, topAtMax, bottom, style, folder)
			return
		end
	elseif piece.Kind == RAMP then
		local from, to, width = piece.From, piece.To, piece.Width
		if from and to and width then
			buildRamp(from, to, width, style, folder)
			return
		end
	end
	warn(`[ZoneBuilder] {zone.Id}: piece {index} ({tostring(piece.Kind)}) is invalid, skipped`)
end

-- Builds only the walkable primitive pieces (never yields; safe from init).
function ZoneBuilder.build(zone: ZoneRow): Folder
	local folder = Geometry.folder("Zone_" .. zone.Id)
	for index, piece in zone.Pieces do
		buildPiece(zone, index, piece, folder)
	end
	return folder
end

-- Runs the decorator registered for zone.Archetype in its own thread (decorators may yield on meshes).
-- Call from start, not init.
function ZoneBuilder.decorate(zone: ZoneRow, folder: Folder)
	local decorator = decorators[zone.Archetype]
	if not decorator then
		return
	end
	task.spawn(function()
		local ok, err = pcall(decorator, zone, folder)
		if not ok then
			warn(`[ZoneBuilder] {zone.Id}: decorator {zone.Archetype} failed: {err}`)
		end
	end)
end

-- Flats: seeded scattered rocks resting on the area floors (points outside every area are skipped).
ZoneBuilder.register("Flats", function(zone: ZoneRow, folder: Folder)
	local rng = Random.new(zone.Params.Seed or 0)
	local count = zone.Params.Rocks or 0
	local rect = zone.Rect
	local scaleRange = Config.World.FlatsRockScale
	for _ = 1, count do
		local x = rng:NextNumber(rect.MinX, rect.MaxX)
		local z = rng:NextNumber(rect.MinZ, rect.MaxZ)
		local scale = rng:NextNumber(scaleRange.Min, scaleRange.Max)
		local area = ZoneUtil.areaAt(zone, Vector3.new(x, 0, z))
		if area then
			Props.rock(Vector3.new(x, ZoneUtil.floorY(zone.Id, x, z), z), scale, folder)
		end
	end
end)

-- Kelp: seeded kelp stalks and rocks at random points inside the first area's bounds.
-- Params.Color / Params.Color2 are optional Color3 overrides for the stalk colours.
ZoneBuilder.register("Kelp", function(zone: ZoneRow, folder: Folder)
	local area = zone.Areas[1]
	if not area then
		return
	end
	local params = zone.Params :: { [string]: any }
	local seed = if type(params.Seed) == "number" then params.Seed else 0
	local stalks = if type(params.Stalks) == "number" then params.Stalks else 0
	local rocks = if type(params.Rocks) == "number" then params.Rocks else 0
	local color: Color3? = if typeof(params.Color) == "Color3" then params.Color else nil
	local color2: Color3? = if typeof(params.Color2) == "Color3" then params.Color2 else nil
	local rng = Random.new(seed)
	local W = Config.World

	local function point(): Vector3
		local x = rng:NextNumber(area.MinX, area.MaxX)
		local z = rng:NextNumber(area.MinZ, area.MaxZ)
		return Vector3.new(x, ZoneUtil.floorY(zone.Id, x, z), z)
	end

	for _ = 1, stalks do
		local position = point()
		local scale = rng:NextNumber(W.KelpStalkScale.Min, W.KelpStalkScale.Max)
		Props.kelp(position, scale, folder, color, color2)
	end
	for _ = 1, rocks do
		local position = point()
		local scale = rng:NextNumber(W.KelpRockScale.Min, W.KelpRockScale.Max)
		Props.rock(position, scale, folder)
	end
end)

-- Terraces: a grid of collidable mesas centred in zone.Rect, standing on the first area's floor.
-- height = level * Step, level = ((ix + iz) % Levels) + 1 (GDD 8): diagonal staircases rising one
-- Step per neighbour. The wrap from Levels back to 1 is an intended cliff; every mesa above
-- level 1 still has a neighbour one Step lower, so all are reachable by normal jumps.
-- Coral clusters sit on mesa tops where (ix + TerracesCoralRowStride * iz) % TerracesCoralEvery == 0.
ZoneBuilder.register("Terraces", function(zone: ZoneRow, folder: Folder)
	local area = zone.Areas[1]
	local slab: any = nil
	for _, piece in zone.Pieces do
		if piece.Kind == "Slab" then
			slab = piece
			break
		end
	end
	if not area or not slab then
		return
	end
	local params = zone.Params
	local cell, mesa, step, levels = params.Cell, params.Mesa, params.Step, params.Levels
	if not (cell and mesa and step and levels) or cell <= 0 or levels <= 0 then
		warn(`[ZoneBuilder] {zone.Id}: Terraces params incomplete, skipped`)
		return
	end
	local W = Config.World
	local rect = zone.Rect
	local cols = math.floor((rect.MaxX - rect.MinX) / cell)
	-- NOTE: GDD 8 describes a 5 x 4 grid, but the task formula on the coral_terraces Rect
	-- (200 x 172, Cell 34) yields 5 x 5; the formula is followed so the grid stays data-driven.
	local rows = math.floor((rect.MaxZ - rect.MinZ) / cell)
	local startX = (rect.MinX + rect.MaxX) / 2 - cols * cell / 2 + cell / 2
	local startZ = (rect.MinZ + rect.MaxZ) / 2 - rows * cell / 2 + cell / 2
	local style = Geometry.style(slab.Material, slab.Color, slab.Variant)
	local half = mesa / 2

	local function floorAt(x: number, z: number): number
		return ZoneUtil.floorY(zone.Id, x, z)
	end

	for ix = 0, cols - 1 do
		for iz = 0, rows - 1 do
			local level = ((ix + iz) % levels) + 1
			local h = level * step
			local x = startX + ix * cell
			local z = startZ + iz * cell
			-- Tilted floor (T59): the flat mesa top is h above the floor at its centre, and the block reaches
			-- down to the lowest floor corner so no gap shows under its downhill side.
			-- NOTE: neighbouring mesa tops now differ by Step plus up to Cell * tan(PlateauTiltDeg) (about
			-- 0.9 studs at 1.5 deg), still well inside a normal jump.
			local top = floorAt(x, z) + h
			local low = math.min(
				floorAt(x - half, z - half),
				floorAt(x + half, z - half),
				floorAt(x - half, z + half),
				floorAt(x + half, z + half)
			)
			local height = math.max(top - low, h)
			Geometry.block(Vector3.new(mesa, height, mesa), CFrame.new(x, top - height / 2, z), style, folder, true)
			if (ix + W.TerracesCoralRowStride * iz) % W.TerracesCoralEvery == 0 then
				Props.coral(Vector3.new(x, top, z), W.TerracesCoralScale, folder)
			end
		end
	end
end)

return ZoneBuilder
