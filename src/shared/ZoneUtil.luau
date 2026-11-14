--!strict
-- Pure zone/area lookups (GDD 3.3, 7.2). No Instances, no yields in the functions.
local Shared = script.Parent
local Config = require(Shared:WaitForChild("Config"))
local ZonesData = require(Shared:WaitForChild("Data"):WaitForChild("Zones"))

export type ZoneRow = ZonesData.Zone
export type AreaRow = ZonesData.Area
export type Piece = ZonesData.Piece

local DEFAULT_FAMILY = "Net"
local SLAB = "Slab"
local AXIS_X = "X"
local AXIS_Z = "Z"
local DEFAULT_SEAWARD = "+Z"
local NEGATIVE = "-"

local ZoneUtil = {}

local byIdMap: { [string]: ZoneRow } = {}
for _, zone in Config.Zones do
	byIdMap[zone.Id] = zone
end

local function inside(x: number, z: number, minX: number, maxX: number, minZ: number, maxZ: number): boolean
	return x >= minX and x <= maxX and z >= minZ and z <= maxZ
end

function ZoneUtil.byId(id: string): ZoneRow?
	return byIdMap[id]
end

function ZoneUtil.zoneAt(position: Vector3): ZoneRow?
	for _, zone in Config.Zones do
		local r = zone.Rect
		if inside(position.X, position.Z, r.MinX, r.MaxX, r.MinZ, r.MaxZ) then
			return zone
		end
	end
	return nil
end

function ZoneUtil.areaAt(zone: ZoneRow, position: Vector3): AreaRow?
	for _, area in zone.Areas do
		if inside(position.X, position.Z, area.MinX, area.MaxX, area.MinZ, area.MaxZ) then
			return area
		end
	end
	return nil
end

-- Tilted zone floors (T59, rules in Data/Zones) ---------------------------------------------

-- Seaward axis of a Slab piece: "X" or "Z", and +1 / -1 for the direction its top descends.
function ZoneUtil.slabAxis(piece: Piece): (string, number)
	local seaward = piece.Seaward or DEFAULT_SEAWARD
	local sign = if string.sub(seaward, 1, 1) == NEGATIVE then -1 else 1
	local axis = if string.upper(string.sub(seaward, 2, 2)) == AXIS_X then AXIS_X else AXIS_Z
	return axis, sign
end

function ZoneUtil.slabCovers(piece: Piece, x: number, z: number): boolean
	local minX, maxX, minZ, maxZ = piece.MinX, piece.MaxX, piece.MinZ, piece.MaxZ
	if not (minX and maxX and minZ and maxZ) then
		return false
	end
	return inside(x, z, math.min(minX, maxX), math.max(minX, maxX), math.min(minZ, maxZ), math.max(minZ, maxZ))
end

-- Height of a Slab piece's tilted top at X/Z (the plane is extended past the slab bounds).
function ZoneUtil.slabTop(piece: Piece, x: number, z: number): number
	local top = piece.Top or Config.World.SeaFloor.Top
	local axis, sign = ZoneUtil.slabAxis(piece)
	local lo = if axis == AXIS_X then piece.MinX else piece.MinZ
	local hi = if axis == AXIS_X then piece.MaxX else piece.MaxZ
	local coord = if axis == AXIS_X then x else z
	local ref = piece.TiltRef or ((lo or coord) + (hi or coord)) / 2
	local slope = math.tan(math.rad(piece.TiltDeg or Config.World.PlateauTiltDeg))
	return top - slope * sign * (coord - ref)
end

-- Highest tilted slab top of the zone under X/Z, or nil when no slab of the zone covers it.
function ZoneUtil.slabFloorAt(zone: ZoneRow, x: number, z: number): number?
	local best: number? = nil
	for _, piece in zone.Pieces do
		if piece.Kind == SLAB and ZoneUtil.slabCovers(piece, x, z) then
			local y = ZoneUtil.slabTop(piece, x, z)
			if best == nil or y > best then
				best = y
			end
		end
	end
	return best
end

-- THE floor height helper: the walkable floor of a zone at X/Z. Off the zone's slabs (the shelf is the
-- flat sea floor) it falls back to the area's nominal Y, then to the sea floor top.
function ZoneUtil.floorY(zoneId: string, x: number, z: number): number
	local zone = byIdMap[zoneId]
	if zone then
		local y = ZoneUtil.slabFloorAt(zone, x, z)
		if y then
			return y
		end
		local area = ZoneUtil.areaAt(zone, Vector3.new(x, 0, z))
		if area then
			return area.Y
		end
	end
	return Config.World.SeaFloor.Top
end

function ZoneUtil.familyAt(position: Vector3): string
	local zone = ZoneUtil.zoneAt(position)
	if zone then
		return zone.Family
	end
	return DEFAULT_FAMILY
end

function ZoneUtil.unlockLevelOfFamily(family: string): number
	local best = math.huge
	for _, zone in Config.Zones do
		if zone.Family == family and zone.UnlockLevel < best then
			best = zone.UnlockLevel
		end
	end
	if best == math.huge and family == DEFAULT_FAMILY then
		return 1
	end
	return best
end

return ZoneUtil
