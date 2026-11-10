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

return ZoneBuilder
