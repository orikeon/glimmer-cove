--!strict
-- Data-driven zone builder (GDD 7.2, 8): build creates a zone row's Slab/Ramp/Quad pieces;
-- decorate runs the decorator registered for its Archetype in its own thread.
local CollectionService = game:GetService("CollectionService")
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
local QUAD = "Quad"

local function tag(part: BasePart?)
	if part then
		CollectionService:AddTag(part, Config.World.PieceTag)
	end
end

local function tagAll(parts: { BasePart })
	for _, part in parts do
		tag(part)
	end
end

-- Twisted ramp or quad (T62): two flush triangles thick enough to reach below the lowest corner, plus a
-- fill under them from the sea floor, kept FillInset inside the footprint and under the lowest corner so
-- no visible faces are coplanar. No cavity remains under the surface.
local function buildSolidQuad(piece: any, corners: { Vector3 }, style: Geometry.Style, folder: Folder)
	local W = Config.World
	local c1, c2, c3, c4 = corners[1], corners[2], corners[3], corners[4]
	local minY = math.min(c1.Y, c2.Y, c3.Y, c4.Y)
	local maxY = math.max(c1.Y, c2.Y, c3.Y, c4.Y)
	tagAll(Geometry.quad(c1, c2, c3, c4, (maxY - minY) + W.RampThickness, style, folder))
	local minX, maxX, minZ, maxZ = ZoneUtil.pieceBounds(piece)
	if minX and maxX and minZ and maxZ then
		local inset = W.FillInset
		tag(Geometry.fill(minX + inset, maxX - inset, minZ + inset, maxZ - inset, minY - inset, style, folder))
	end
end

-- Corners come from ZoneUtil.pieceCorners (snapped onto slab tops there, T59/T60):
-- c1 = from+side, c2 = to+side, c3 = to-side, c4 = from-side.
local function buildRamp(piece: any, corners: { Vector3 }, width: number, style: Geometry.Style, folder: Folder)
	local c1, c2, c3, c4 = corners[1], corners[2], corners[3], corners[4]
	local eps = Config.World.SeamEpsilon
	if math.abs(c1.Y - c4.Y) <= eps and math.abs(c2.Y - c3.Y) <= eps then
		-- Both ends level across the width: a solid wedge standing on a fill down to the sea floor (T62).
		local from, to = (c1 + c4) / 2, (c2 + c3) / 2
		tag(Geometry.wedgeRamp(from, to, width, style, folder))
		local minX, maxX, minZ, maxZ = ZoneUtil.pieceBounds(piece)
		if minX and maxX and minZ and maxZ then
			tag(Geometry.fill(minX, maxX, minZ, maxZ, math.min(from.Y, to.Y), style, folder))
		end
	else
		-- An end lies on a slab edge that slopes across the ramp (island -> Kelp / Coral): two flush triangles.
		buildSolidQuad(piece, corners, style, folder)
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
			tag(Geometry.tiltedSlab(minX, maxX, minZ, maxZ, axis, topAtMin, topAtMax, bottom, style, folder))
			return
		end
	elseif piece.Kind == RAMP then
		-- NOTE: a ramp whose horizontal run is within SeamEpsilon has no outline (pieceCorners returns nil):
		-- it would be a vertical wall with no walkable top, so it is skipped as invalid and the built world
		-- never has a surface that ZoneUtil.groundY / floorY do not know about. No current row is affected.
		local corners = ZoneUtil.pieceCorners(piece)
		local width = piece.Width
		if corners and width then
			buildRamp(piece, corners, width, style, folder)
			return
		end
	elseif piece.Kind == QUAD then
		local c = ZoneUtil.pieceCorners(piece)
		if c then
			buildSolidQuad(piece, c, style, folder)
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

type RockStyle = { Material: Enum.Material?, Color: Color3?, Transparency: number? }

-- Optional rock overrides from Params (T65): RockColor (Color3), RockMaterial (Enum.Material name; an
-- unknown name is ignored), RockTransparency (number). Returns nil when the zone sets none of them.
local function rockStyle(params: { [string]: any }): RockStyle?
	local color: Color3? = if typeof(params.RockColor) == "Color3" then params.RockColor else nil
	local transparency: number? = if type(params.RockTransparency) == "number" then params.RockTransparency else nil
	local material: Enum.Material? = nil
	local name = params.RockMaterial
	if type(name) == "string" then
		local ok, value = pcall(function()
			return (Enum.Material :: any)[name]
		end)
		if ok and typeof(value) == "EnumItem" and value.EnumType == Enum.Material then
			material = value
		end
	end
	if not (color or transparency or material) then
		return nil
	end
	return { Material = material, Color = color, Transparency = transparency }
end

local function restyleRock(model: Model, style: RockStyle)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			if style.Material then
				d.Material = style.Material
				d.MaterialVariant = ""
			end
			if style.Color then
				d.Color = style.Color
			end
			if d:IsA("MeshPart") then
				-- The baked texture would hide the restyled colour / material.
				d.TextureID = ""
			end
			if style.Transparency then
				d.Transparency = style.Transparency
			end
		end
	end
end

-- Flats: seeded scattered rocks resting on the area floors (points outside every area are skipped).
-- Restyling happens after Props.rock, so the rng call sequence (and every rock position) is unchanged.
ZoneBuilder.register("Flats", function(zone: ZoneRow, folder: Folder)
	local rng = Random.new(zone.Params.Seed or 0)
	local count = zone.Params.Rocks or 0
	local rect = zone.Rect
	local scaleRange = Config.World.FlatsRockScale
	local style = rockStyle(zone.Params :: { [string]: any })
	for _ = 1, count do
		local x = rng:NextNumber(rect.MinX, rect.MaxX)
		local z = rng:NextNumber(rect.MinZ, rect.MaxZ)
		local scale = rng:NextNumber(scaleRange.Min, scaleRange.Max)
		local area = ZoneUtil.areaAt(zone, Vector3.new(x, 0, z))
		if area then
			local rock = Props.rock(Vector3.new(x, ZoneUtil.floorY(zone.Id, x, z), z), scale, folder)
			if style then
				restyleRock(rock, style)
			end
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
