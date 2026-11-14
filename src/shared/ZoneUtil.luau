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
local RAMP = "Ramp"
local QUAD = "Quad"
local QUAD_CORNERS = 4
local ISLAND_OWNER = "island"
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

-- Shared walkable surface (T60) -------------------------------------------------------------

-- A point whose Y equals a zone slab's nominal Top (any zone, first match in data order) lands on that
-- slab's tilted top at its own X/Z (T59), so ramp/quad seams stay flush. Otherwise unchanged.
function ZoneUtil.snapPoint(point: Vector3): Vector3
	local eps = Config.World.SeamEpsilon
	for _, zone in Config.Zones do
		for _, piece in zone.Pieces do
			local top = piece.Top
			if
				piece.Kind == SLAB
				and top
				and math.abs(top - point.Y) <= eps
				and ZoneUtil.slabCovers(piece, point.X, point.Z)
			then
				return Vector3.new(point.X, ZoneUtil.slabTop(piece, point.X, point.Z), point.Z)
			end
		end
	end
	return point
end

local function computeCorners(piece: Piece): { Vector3 }?
	if piece.Kind == SLAB then
		local minX, maxX, minZ, maxZ = piece.MinX, piece.MaxX, piece.MinZ, piece.MaxZ
		if not (minX and maxX and minZ and maxZ) then
			return nil
		end
		local loX, hiX = math.min(minX, maxX), math.max(minX, maxX)
		local loZ, hiZ = math.min(minZ, maxZ), math.max(minZ, maxZ)
		return {
			Vector3.new(loX, ZoneUtil.slabTop(piece, loX, loZ), loZ),
			Vector3.new(hiX, ZoneUtil.slabTop(piece, hiX, loZ), loZ),
			Vector3.new(hiX, ZoneUtil.slabTop(piece, hiX, hiZ), hiZ),
			Vector3.new(loX, ZoneUtil.slabTop(piece, loX, hiZ), hiZ),
		}
	elseif piece.Kind == RAMP then
		local from, to, width = piece.From, piece.To, piece.Width
		if not (from and to and width) then
			return nil
		end
		local run = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
		-- A run within SeamEpsilon is a vertical wall, not a walkable surface: no corners, so pieceTop /
		-- groundY ignore it and ZoneBuilder skips it as invalid (one rule on both sides).
		if run.Magnitude <= Config.World.SeamEpsilon then
			return nil
		end
		local side = Vector3.new(-run.Z, 0, run.X).Unit * (width / 2)
		return {
			ZoneUtil.snapPoint(from + side),
			ZoneUtil.snapPoint(to + side),
			ZoneUtil.snapPoint(to - side),
			ZoneUtil.snapPoint(from - side),
		}
	elseif piece.Kind == QUAD then
		local corners = piece.Corners
		if not corners or #corners ~= QUAD_CORNERS then
			return nil
		end
		local out = table.create(QUAD_CORNERS)
		for i, corner in corners do
			out[i] = ZoneUtil.snapPoint(corner)
		end
		return out
	end
	return nil
end

-- Memo per (static) piece table; false marks "no corners".
local cornerCache: { [Piece]: { Vector3 } | false } = setmetatable({}, { __mode = "k" }) :: any

-- The four top corners c1..c4 of a piece in outline order, or nil when its fields are missing.
-- Ramp: from+side, to+side, to-side, from-side (the order Geometry.quad receives). Quad: data order.
function ZoneUtil.pieceCorners(piece: Piece): { Vector3 }?
	local cached = cornerCache[piece]
	if cached == nil then
		cached = computeCorners(piece) or false
		cornerCache[piece] = cached
	end
	if cached == false then
		return nil
	end
	return cached
end

function ZoneUtil.pieceBounds(piece: Piece): (number?, number?, number?, number?)
	local corners = ZoneUtil.pieceCorners(piece)
	if not corners then
		return nil, nil, nil, nil
	end
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, c in corners do
		minX, maxX = math.min(minX, c.X), math.max(maxX, c.X)
		minZ, maxZ = math.min(minZ, c.Z), math.max(maxZ, c.Z)
	end
	return minX, maxX, minZ, maxZ
end

-- Barycentric height of X/Z inside triangle a-b-c (X/Z plane), nil outside it or when degenerate.
local function triangleHeight(a: Vector3, b: Vector3, c: Vector3, x: number, z: number): number?
	local eps = Config.World.SeamEpsilon
	local det = (b.Z - c.Z) * (a.X - c.X) + (c.X - b.X) * (a.Z - c.Z)
	if math.abs(det) <= eps then
		return nil
	end
	local w1 = ((b.Z - c.Z) * (x - c.X) + (c.X - b.X) * (z - c.Z)) / det
	local w2 = ((c.Z - a.Z) * (x - c.X) + (a.X - c.X) * (z - c.Z)) / det
	local w3 = 1 - w1 - w2
	if w1 < -eps or w2 < -eps or w3 < -eps then
		return nil
	end
	return w1 * a.Y + w2 * b.Y + w3 * c.Y
end

-- Height of the piece's top surface at X/Z, nil outside its footprint.
-- Ramp / Quad: triangles (c1, c2, c3) then (c1, c3, c4).
function ZoneUtil.pieceTop(piece: Piece, x: number, z: number): number?
	if piece.Kind == SLAB then
		if ZoneUtil.slabCovers(piece, x, z) then
			return ZoneUtil.slabTop(piece, x, z)
		end
		return nil
	end
	if piece.Kind ~= RAMP and piece.Kind ~= QUAD then
		return nil
	end
	local c = ZoneUtil.pieceCorners(piece)
	if not c then
		return nil
	end
	return triangleHeight(c[1], c[2], c[3], x, z) or triangleHeight(c[1], c[3], c[4], x, z)
end

-- Highest Ramp/Quad top of the zone under X/Z, or nil.
local function rampFloorAt(zone: ZoneRow, x: number, z: number): number?
	local best: number? = nil
	for _, piece in zone.Pieces do
		if piece.Kind == RAMP or piece.Kind == QUAD then
			local y = ZoneUtil.pieceTop(piece, x, z)
			if y and (best == nil or y > best) then
				best = y
			end
		end
	end
	return best
end

local PIECE_ISLAND = "Island"
local PIECE_SEA_FLOOR = "SeaFloor"

-- groundY plus the kind of piece that won (T71 audit): "Slab" | "Ramp" | "Quad" | "Island" | "SeaFloor".
-- WHICH SURFACE (T71): the HIGHEST designed top over every piece of every zone and the island. Every piece is
-- built solid from its top down to the sea floor (ZoneBuilder: tilted slab blocks, wedge + fill, twisted strips
-- + columns under a skin), so where two pieces overlap in X/Z (a ramp end snapped onto a slab edge, the bank
-- ramp beside the slab, an apron beside the island) the higher top is the outer face: it is what a player stands
-- on and what a downward ray from above (SpawnService.surfaceAt, NodeAudit) meets first. A lower top under it is
-- buried inside solid geometry and can never be walked on, so "highest" and "first ray hit" are the same rule.
function ZoneUtil.groundPiece(x: number, z: number): (number, string?, string)
	local bestY: number? = nil
	local owner: string? = nil
	local kind = PIECE_SEA_FLOOR
	local island = Config.World.Island
	if inside(x, z, island.MinX, island.MaxX, island.MinZ, island.MaxZ) then
		bestY, owner, kind = island.Top, ISLAND_OWNER, PIECE_ISLAND
	end
	for _, zone in Config.Zones do
		for _, piece in zone.Pieces do
			local y = ZoneUtil.pieceTop(piece, x, z)
			if y and (bestY == nil or y > bestY) then
				bestY, owner, kind = y, zone.Id, piece.Kind
			end
		end
	end
	if bestY == nil then
		return Config.World.SeaFloor.Top, nil, PIECE_SEA_FLOOR
	end
	return bestY, owner, kind
end

-- The designed walkable height at X/Z and its owner ("island", a zone Id, or nil for bare sea floor).
-- Same surface rule as groundPiece (the highest top = the first surface a downward ray meets).
function ZoneUtil.groundY(x: number, z: number): (number, string?)
	local y, owner = ZoneUtil.groundPiece(x, z)
	return y, owner
end

-- Node resting heights (T70) -----------------------------------------------------------------

local KIND_BUBBLE = "Bubble"
local KIND_GLIM = "Glim"

-- Distance from a node anchor's centre down to the lowest point of its visual (bob included).
-- Bubble: the bubble ball; Glim: the Glim model; anything else (Shell): the anchor cube, whose bottom is the
-- shell's base on the client.
function ZoneUtil.nodeHalfHeight(kind: string): number
	local V = Config.Visuals
	if kind == KIND_BUBBLE then
		return V.Look.BubbleDiameter / 2 + V.BobHeight
	elseif kind == KIND_GLIM then
		return Config.Spawn.GlimHalfHeight + V.BobHeight
	end
	return Config.Spawn.AnchorSize / 2
end

local KIND_SHELL = "Shell"

local function computeFootRadius(kind: string): number
	local look = Config.Visuals.Look
	if kind == KIND_BUBBLE then
		return look.BubbleDiameter / 2
	elseif kind == KIND_GLIM then
		local widest = Config.Glim.FallbackSize
		for _, size in Config.Glim.MeshSizes do
			widest = math.max(widest, size.X, size.Z)
		end
		return widest / 2
	elseif kind == KIND_SHELL then
		local s, g = look.ShellSize, look.GlowDisc
		return math.max(s.X, s.Z, g.X, g.Z) / 2
	end
	return Config.Spawn.AnchorSize / 2
end

local footRadiusCache: { [string]: number } = {}

-- Horizontal radius of a node's visual footprint (T72), derived from the visual sizes: Glim = half the widest
-- X/Z of Config.Glim.MeshSizes (and the fallback ball), Shell = half the wider of ShellSize / GlowDisc,
-- Bubble = BubbleDiameter / 2, anything else = the anchor cube. SpawnService samples its ring at this radius.
function ZoneUtil.nodeFootRadius(kind: string): number
	local cached = footRadiusCache[kind]
	if cached == nil then
		cached = computeFootRadius(kind)
		footRadiusCache[kind] = cached
	end
	return cached
end

-- Highest groundY under a square footprint: the centre and the four corners at +-radius
-- (default Config.Spawn.FootprintRadius). On a plane the maximum is always at a corner.
function ZoneUtil.footprintY(x: number, z: number, radius: number?): number
	local r = radius or Config.Spawn.FootprintRadius
	local best = ZoneUtil.groundY(x, z)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local y = ZoneUtil.groundY(x + sx * r, z + sz * r)
			if y > best then
				best = y
			end
		end
	end
	return best
end

-- Centre Y for something whose lowest point is halfHeight below its centre, resting on the surface at X/Z
-- with its footprint above the slope plus Config.Spawn.LiftMargin.
-- NOTE (T71/T72): nodes do not rest on this designed-ground maximum. SpawnService rests them on the highest hit
-- of a ray ring over the kind's foot radius (nodeFootRadius) and rejects points steeper than
-- Config.Spawn.MaxSlopeDeg, so that maximum stays within R*tan(MaxSlopeDeg) of the centre. Kept for API
-- compatibility only.
function ZoneUtil.restY(x: number, z: number, halfHeight: number, radius: number?): number
	return ZoneUtil.footprintY(x, z, radius) + halfHeight + Config.Spawn.LiftMargin
end

-- THE node resting height (T71): anchor centre for a visual whose lowest point is halfHeight below it, resting
-- LiftMargin above `surfaceY`. The server passes the highest ray hit of the node's footprint ring (T72,
-- SpawnService footprint helper); the client mover passes ZoneUtil.groundY under a travelling visual.
function ZoneUtil.nodeRestY(surfaceY: number, halfHeight: number): number
	return surfaceY + halfHeight + Config.Spawn.LiftMargin
end

local function inSeabedExclude(x: number, z: number): boolean
	for _, id in Config.Spawn.SeabedExclude do
		for _, rect in Config.World.SeaFloorOpen do
			if rect.Id == id and inside(x, z, rect.MinX, rect.MaxX, rect.MinZ, rect.MaxZ) then
				return true
			end
		end
	end
	return false
end

-- Seabed spawn floor (T69): the sea floor height at X/Z when the point is bare, playable sea floor: inside
-- the sea floor bounds by Config.Spawn.SeabedMargin (clear of the boundary walls), no zone piece or island
-- within that margin (never on or in a ramp), and outside Config.Spawn.SeabedExclude. Otherwise nil.
function ZoneUtil.seabedFloorY(x: number, z: number): number?
	local s = Config.World.SeaFloor
	local m = Config.Spawn.SeabedMargin
	if not inside(x, z, s.MinX + m, s.MaxX - m, s.MinZ + m, s.MaxZ - m) or inSeabedExclude(x, z) then
		return nil
	end
	local y, owner = ZoneUtil.groundY(x, z)
	if owner ~= nil then
		return nil
	end
	for _, offset in { Vector2.new(m, 0), Vector2.new(-m, 0), Vector2.new(0, m), Vector2.new(0, -m) } do
		local _, near = ZoneUtil.groundY(x + offset.X, z + offset.Y)
		if near ~= nil then
			return nil
		end
	end
	return y
end

-- THE floor height helper: the walkable floor of a zone at X/Z. Slabs first, then the zone's ramps /
-- quads (T60); off those (the shelf is the flat sea floor) it falls back to the area's nominal Y, then
-- to the sea floor top.
function ZoneUtil.floorY(zoneId: string, x: number, z: number): number
	local zone = byIdMap[zoneId]
	if zone then
		local y = ZoneUtil.slabFloorAt(zone, x, z)
		if y then
			return y
		end
		local ramp = rampFloorAt(zone, x, z)
		if ramp then
			return ramp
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
