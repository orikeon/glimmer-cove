--!strict
-- Pure zone/area lookups (GDD 3.3, 7.2). No Instances, no yields in the functions.
local Shared = script.Parent
local Config = require(Shared:WaitForChild("Config"))
local ZonesData = require(Shared:WaitForChild("Data"):WaitForChild("Zones"))

export type ZoneRow = ZonesData.Zone
export type AreaRow = ZonesData.Area

local DEFAULT_FAMILY = "Net"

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
