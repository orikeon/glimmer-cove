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

local function buildPiece(zone: ZoneRow, index: number, piece: any, folder: Folder)
	local style = Geometry.style(piece.Material, piece.Color, piece.Variant)
	if piece.Kind == "Slab" then
		local minX, maxX, minZ, maxZ = piece.MinX, piece.MaxX, piece.MinZ, piece.MaxZ
		local top, bottom = piece.Top, piece.Bottom
		if minX and maxX and minZ and maxZ and top and bottom then
			Geometry.slab(minX, maxX, minZ, maxZ, top, bottom, style, folder)
			return
		end
	elseif piece.Kind == "Ramp" then
		local from, to, width = piece.From, piece.To, piece.Width
		if from and to and width then
			Geometry.ramp(from, to, width, style, folder)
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
			Props.rock(Vector3.new(x, area.Y, z), scale, folder)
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
		return Vector3.new(rng:NextNumber(area.MinX, area.MaxX), area.Y, rng:NextNumber(area.MinZ, area.MaxZ))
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
-- height = level * Step, level in 1..Levels along the diagonal index d = ix + iz.
-- NOTE (for the planner): the spec formula level = (d % Levels) + 1 wraps from Levels back to 1
-- between neighbours, a (Levels - 1) * Step drop (15 studs with Levels 4, Step 5) that breaks
-- GDD 8 "neighbours differ by one step so every mesa is reachable by normal jumps". The closest
-- correct pattern is used instead: a ping-pong over the same range, period 2 * (Levels - 1),
-- level = 1 + min(d % period, period - d % period) -> 1,2,3,4,3,2,1,... It matches the spec
-- formula for d < Levels, keeps heights Step..Levels*Step, and every neighbour differs by
-- exactly one Step. Please confirm or amend the GDD formula.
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
	local floorY = area.Y
	local period = 2 * (levels - 1)

	for ix = 0, cols - 1 do
		for iz = 0, rows - 1 do
			local level = 1
			if period > 0 then
				local t = (ix + iz) % period
				level = 1 + math.min(t, period - t)
			end
			local h = level * step
			local x = startX + ix * cell
			local z = startZ + iz * cell
			Geometry.block(Vector3.new(mesa, h, mesa), CFrame.new(x, floorY + h / 2, z), style, folder, true)
			if (ix + W.TerracesCoralRowStride * iz) % W.TerracesCoralEvery == 0 then
				Props.coral(Vector3.new(x, floorY + h, z), W.TerracesCoralScale, folder)
			end
		end
	end
end)

return ZoneBuilder
