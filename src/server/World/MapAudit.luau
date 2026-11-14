--!strict
-- Map audit (T61): a pure data check over Config.World and Config.Zones (through ZoneUtil). Lists every
-- platform edge with an exposed side, overlapping platforms, uncovered sea floor, wrongly tilted slabs and
-- creased wide twisted ramps (T74), valleys between slabs of different tilt direction (T76).
-- Creates no Instances and never yields. Ridge rule (T76, Data/Zones header): every slab descends away from the
-- Z -60 ridge, in the direction Config.World.SeawardByZone gives its zone (default "+Z").
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

export type Finding = {
	Kind: string,
	Owner: string,
	Piece: number,
	Edge: string,
	From: number,
	To: number,
	Drop: number,
	Other: string?,
}

type Platform = {
	Owner: string,
	Piece: number,
	MinX: number,
	MaxX: number,
	MinZ: number,
	MaxZ: number,
	Top: (x: number, z: number) -> number?,
}

local ISLAND_OWNER = "island"
local SEAFLOOR_OWNER = "seafloor"
local SLAB = "Slab"
-- Seaward of a slab with no Seaward field, and of a zone not listed in Config.World.SeawardByZone (T76).
local DEFAULT_SEAWARD = "+Z"
local KIND_VALLEY = "Valley"
local KIND_STEP = "Step"
local KIND_EXPOSED = "Exposed"
local KIND_OVERLAP = "Overlap"
local KIND_UNCOVERED = "Uncovered"
local KIND_TILT = "Tilt"
local KIND_CREASE = "Crease"
local RAMP = "Ramp"
local EDGE_X = "X"
local EDGE_FACET = "facet"
local LOG_PREFIX = "[MapAudit]"

local W = Config.World

local MapAudit = {}

local function inside(x: number, z: number, minX: number, maxX: number, minZ: number, maxZ: number): boolean
	return x >= minX and x <= maxX and z >= minZ and z <= maxZ
end

-- The open-water rect containing X/Z, or nil.
local function openRectAt(x: number, z: number): { Id: string, Walk: boolean? }?
	for _, rect in W.SeaFloorOpen do
		if inside(x, z, rect.MinX, rect.MaxX, rect.MinZ, rect.MaxZ) then
			return rect
		end
	end
	return nil
end

local function onSeaFloor(x: number, z: number): boolean
	local s = W.SeaFloor
	return inside(x, z, s.MinX, s.MaxX, s.MinZ, s.MaxZ)
end

-- The island plus every zone piece that has corners.
local function platforms(): { Platform }
	local list: { Platform } = {}
	local island = W.Island
	table.insert(list, {
		Owner = ISLAND_OWNER,
		Piece = 0,
		MinX = island.MinX,
		MaxX = island.MaxX,
		MinZ = island.MinZ,
		MaxZ = island.MaxZ,
		Top = function(x: number, z: number): number?
			if inside(x, z, island.MinX, island.MaxX, island.MinZ, island.MaxZ) then
				return island.Top
			end
			return nil
		end,
	})
	for _, zone in Config.Zones do
		for index, piece in zone.Pieces do
			local minX, maxX, minZ, maxZ = ZoneUtil.pieceBounds(piece)
			if minX and maxX and minZ and maxZ then
				table.insert(list, {
					Owner = zone.Id,
					Piece = index,
					MinX = minX,
					MaxX = maxX,
					MinZ = minZ,
					MaxZ = maxZ,
					Top = function(x: number, z: number): number?
						return ZoneUtil.pieceTop(piece, x, z)
					end,
				})
			end
		end
	end
	return list
end

-- Classifies one edge sample: (kind, other) for a finding, or nil when the sample is fine.
local function classify(drop: number, owner: string?, outX: number, outZ: number): (string?, string?)
	if drop <= W.Audit.MaxStep then
		return nil, nil
	end
	if owner ~= nil then
		return KIND_STEP, owner
	end
	if not onSeaFloor(outX, outZ) then
		return nil, nil
	end
	local rect = openRectAt(outX, outZ)
	if rect then
		if rect.Walk then
			return KIND_STEP, rect.Id
		end
		return nil, nil
	end
	return KIND_EXPOSED, nil
end

-- Edge name, the fixed coordinate of the edge, the running axis range and the outward sign.
type EdgeSpec = { Name: string, AlongX: boolean, Fixed: number, Lo: number, Hi: number, Out: number }

local function edgeSpecs(p: Platform): { EdgeSpec }
	return {
		{ Name = "-X", AlongX = false, Fixed = p.MinX, Lo = p.MinZ, Hi = p.MaxZ, Out = -1 },
		{ Name = "+X", AlongX = false, Fixed = p.MaxX, Lo = p.MinZ, Hi = p.MaxZ, Out = 1 },
		{ Name = "-Z", AlongX = true, Fixed = p.MinZ, Lo = p.MinX, Hi = p.MaxX, Out = -1 },
		{ Name = "+Z", AlongX = true, Fixed = p.MaxZ, Lo = p.MinX, Hi = p.MaxX, Out = 1 },
	}
end

-- One sample of a platform edge (T67): Inner = the point Probe inside the edge at the platform's top
-- (hIn), Outer = the point Probe outside it at the designed ground height there (hOut), Normal = the
-- horizontal unit vector pointing out of the platform. Along = the coordinate along the edge.
export type EdgeSample = {
	Owner: string,
	Piece: number,
	Edge: string,
	Along: number,
	Inner: Vector3,
	Outer: Vector3,
	Normal: Vector3,
}

-- Appends the samples of one edge; points where the platform has no top (outside a non-rectangular
-- footprint) are skipped.
local function sampleEdge(p: Platform, e: EdgeSpec, out: { EdgeSample })
	local audit = W.Audit
	local probe, sample = audit.Probe, audit.Sample
	local lo, hi = e.Lo + probe, e.Hi - probe
	if lo > hi then
		return
	end
	local inFixed = e.Fixed - e.Out * probe
	local outFixed = e.Fixed + e.Out * probe
	local normal = if e.AlongX then Vector3.new(0, 0, e.Out) else Vector3.new(e.Out, 0, 0)
	local steps = math.ceil((e.Hi - e.Lo) / sample)
	for i = 0, steps do
		local c = math.clamp(e.Lo + i * sample, lo, hi)
		local inX, inZ = if e.AlongX then c else inFixed, if e.AlongX then inFixed else c
		local outX, outZ = if e.AlongX then c else outFixed, if e.AlongX then outFixed else c
		local hIn = p.Top(inX, inZ)
		if hIn then
			local hOut = ZoneUtil.groundY(outX, outZ)
			table.insert(out, {
				Owner = p.Owner,
				Piece = p.Piece,
				Edge = e.Name,
				Along = c,
				Inner = Vector3.new(inX, hIn, inZ),
				Outer = Vector3.new(outX, hOut, outZ),
				Normal = normal,
			})
		end
	end
end

-- Every edge sample of every platform, in platform / edge / along order. Pure: no Instances, no yields.
function MapAudit.edgeSamples(): { EdgeSample }
	local out: { EdgeSample } = {}
	for _, p in platforms() do
		for _, e in edgeSpecs(p) do
			sampleEdge(p, e, out)
		end
	end
	return out
end

function MapAudit.edges(): { Finding }
	local out: { Finding } = {}
	-- Two samples of one edge are consecutive when no sample was skipped between them (spacing <= Sample).
	local maxGap = W.Audit.Sample + W.SeamEpsilon
	local current: Finding? = nil
	local prev: EdgeSample? = nil
	for _, s in MapAudit.edgeSamples() do
		local last = prev
		local sameRun = last ~= nil
			and last.Owner == s.Owner
			and last.Piece == s.Piece
			and last.Edge == s.Edge
			and s.Along - last.Along <= maxGap
		if not sameRun then
			current = nil
		end
		prev = s
		local _, owner = ZoneUtil.groundY(s.Outer.X, s.Outer.Z)
		local drop = s.Inner.Y - s.Outer.Y
		local kind, other = classify(drop, owner, s.Outer.X, s.Outer.Z)
		if kind then
			local run = current
			if run and run.Kind == kind and run.Other == other then
				run.To = s.Along
				run.Drop = math.max(run.Drop, drop)
			else
				local finding: Finding = {
					Kind = kind,
					Owner = s.Owner,
					Piece = s.Piece,
					Edge = s.Edge,
					From = s.Along,
					To = s.Along,
					Drop = drop,
					Other = other,
				}
				current = finding
				table.insert(out, finding)
			end
		else
			current = nil
		end
	end
	return out
end

function MapAudit.overlaps(): { Finding }
	local out: { Finding } = {}
	local probe = W.Audit.Probe
	local list = platforms()
	for i = 1, #list do
		local a = list[i]
		for j = i + 1, #list do
			local b = list[j]
			local x0, x1 = math.max(a.MinX, b.MinX), math.min(a.MaxX, b.MaxX)
			local z0, z1 = math.max(a.MinZ, b.MinZ), math.min(a.MaxZ, b.MaxZ)
			if x1 - x0 > probe and z1 - z0 > probe then
				table.insert(out, {
					Kind = KIND_OVERLAP,
					Owner = a.Owner,
					Piece = a.Piece,
					Edge = EDGE_X,
					From = x0,
					To = x1,
					Drop = 0,
					Other = `{b.Owner}#{b.Piece}`,
				})
			end
		end
	end
	return out
end

function MapAudit.coverage(): { Finding }
	local out: { Finding } = {}
	local s, audit = W.SeaFloor, W.Audit
	local x = s.MinX + audit.GridOffset
	while x <= s.MaxX do
		local current: Finding? = nil
		local z = s.MinZ + audit.GridOffset
		while z <= s.MaxZ do
			local _, owner = ZoneUtil.groundY(x, z)
			if owner == nil and openRectAt(x, z) == nil then
				if current then
					current.To = z
				else
					current = {
						Kind = KIND_UNCOVERED,
						Owner = SEAFLOOR_OWNER,
						Piece = 0,
						Edge = `X={string.format("%.2f", x)}`,
						From = z,
						To = z,
						Drop = 0,
					}
					table.insert(out, current :: Finding)
				end
			else
				current = nil
			end
			z += audit.Grid
		end
		x += audit.Grid
	end
	return out
end

type SlabRef = {
	Owner: string,
	Piece: number,
	Data: ZoneUtil.Piece,
	Seaward: string,
	MinX: number,
	MaxX: number,
	MinZ: number,
	MaxZ: number,
}

-- Every Slab of every zone with its normalised footprint and Seaward (nil = DEFAULT_SEAWARD).
local function slabRefs(): { SlabRef }
	local list: { SlabRef } = {}
	for _, zone in Config.Zones do
		for index, piece in zone.Pieces do
			local minX, maxX, minZ, maxZ = piece.MinX, piece.MaxX, piece.MinZ, piece.MaxZ
			if piece.Kind == SLAB and minX and maxX and minZ and maxZ then
				table.insert(list, {
					Owner = zone.Id,
					Piece = index,
					Data = piece,
					Seaward = piece.Seaward or DEFAULT_SEAWARD,
					MinX = math.min(minX, maxX),
					MaxX = math.max(minX, maxX),
					MinZ = math.min(minZ, maxZ),
					MaxZ = math.max(minZ, maxZ),
				})
			end
		end
	end
	return list
end

-- Highest point of a slab's tilted top (a plane, so the maximum is at a corner).
local function highestTop(s: SlabRef): number
	local best = -math.huge
	for _, x in { s.MinX, s.MaxX } do
		for _, z in { s.MinZ, s.MaxZ } do
			best = math.max(best, ZoneUtil.slabTop(s.Data, x, z))
		end
	end
	return best
end

-- The edge segment two footprints share (touching within SeamEpsilon, overlapping by more than SeamEpsilon
-- along it): (endpoint 1, endpoint 2, edge name) or nil when they only meet at a corner or not at all.
local function sharedEdge(a: SlabRef, b: SlabRef): (Vector2?, Vector2?, string?)
	local eps = W.SeamEpsilon
	local x0, x1 = math.max(a.MinX, b.MinX), math.min(a.MaxX, b.MaxX)
	local z0, z1 = math.max(a.MinZ, b.MinZ), math.min(a.MaxZ, b.MaxZ)
	if z1 - z0 > eps then
		local x: number? = if math.abs(a.MaxX - b.MinX) <= eps
			then a.MaxX
			elseif math.abs(b.MaxX - a.MinX) <= eps then a.MinX
			else nil
		if x then
			return Vector2.new(x, z0), Vector2.new(x, z1), `X={string.format("%.2f", x)}`
		end
	end
	if x1 - x0 > eps then
		local z: number? = if math.abs(a.MaxZ - b.MinZ) <= eps
			then a.MaxZ
			elseif math.abs(b.MaxZ - a.MinZ) <= eps then a.MinZ
			else nil
		if z then
			return Vector2.new(x0, z), Vector2.new(x1, z), `Z={string.format("%.2f", z)}`
		end
	end
	return nil, nil, nil
end

-- How far the shared edge p1..p2 lies below the slab's highest edge (<= 0 when it IS the highest edge). The
-- top is a plane, so its lowest point on the segment is at an endpoint.
local function seamDeficit(s: SlabRef, p1: Vector2, p2: Vector2): number
	local seamLow = math.min(ZoneUtil.slabTop(s.Data, p1.X, p1.Y), ZoneUtil.slabTop(s.Data, p2.X, p2.Y))
	return highestTop(s) - seamLow
end

-- Ridge rule (T76): two touching slabs with different Seaward may only meet at the highest edge of both (a
-- ridge); anything lower is a valley the water drains towards. Drop = the larger deficit in studs.
function MapAudit.valleys(): { Finding }
	local out: { Finding } = {}
	local eps = W.SeamEpsilon
	local list = slabRefs()
	for i = 1, #list do
		local a = list[i]
		for j = i + 1, #list do
			local b = list[j]
			if a.Seaward == b.Seaward then
				continue
			end
			local p1, p2, name = sharedEdge(a, b)
			if not (p1 and p2 and name) then
				continue
			end
			local deficit = math.max(seamDeficit(a, p1, p2), seamDeficit(b, p1, p2))
			if deficit > eps then
				local alongX = p1.Y == p2.Y
				table.insert(out, {
					Kind = KIND_VALLEY,
					Owner = a.Owner,
					Piece = a.Piece,
					Edge = name,
					From = if alongX then p1.X else p1.Y,
					To = if alongX then p2.X else p2.Y,
					Drop = deficit,
					Other = `{b.Owner}#{b.Piece}`,
				})
			end
		end
	end
	return out
end

-- Tilt direction (T76): every Slab must descend in its zone's intended direction (Config.World.SeawardByZone,
-- default "+Z"; a slab without Seaward descends "+Z"), and no two slabs may form a valley (MapAudit.valleys).
function MapAudit.tilt(): { Finding }
	local out: { Finding } = {}
	for _, s in slabRefs() do
		local intended = W.SeawardByZone[s.Owner] or DEFAULT_SEAWARD
		if s.Seaward ~= intended then
			table.insert(out, {
				Kind = KIND_TILT,
				Owner = s.Owner,
				Piece = s.Piece,
				Edge = s.Seaward,
				From = 0,
				To = 0,
				Drop = 0,
				Other = intended,
			})
		end
	end
	local valleys = MapAudit.valleys()
	table.move(valleys, 1, #valleys, #out + 1, out)
	return out
end

-- Smooth twisted ramps (T74): every Ramp at least Audit.CreaseMinWidth wide whose neighbouring skin facets
-- (ZoneUtil.pieceFacets, neighbour rule of ZoneUtil.facetCrease / pieceStrips) differ by more than
-- FacetMaxDeg. From 0, To = its strip count, Drop = the worst angle in degrees.
function MapAudit.creases(): { Finding }
	local out: { Finding } = {}
	local limit = W.FacetMaxDeg + W.SeamEpsilon
	for _, zone in Config.Zones do
		for index, piece in zone.Pieces do
			local width = piece.Width
			if piece.Kind ~= RAMP or not width or width < W.Audit.CreaseMinWidth then
				continue
			end
			local facets = ZoneUtil.pieceFacets(piece)
			if not facets then
				continue
			end
			local worst = ZoneUtil.facetCrease(facets)
			if worst > limit then
				table.insert(out, {
					Kind = KIND_CREASE,
					Owner = zone.Id,
					Piece = index,
					Edge = EDGE_FACET,
					From = 0,
					To = ZoneUtil.pieceStrips(piece),
					Drop = worst,
				})
			end
		end
	end
	return out
end

function MapAudit.run(): { Finding }
	local all: { Finding } = {}
	for _, part in { MapAudit.edges(), MapAudit.overlaps(), MapAudit.coverage(), MapAudit.tilt(), MapAudit.creases() } do
		table.move(part, 1, #part, #all + 1, all)
	end
	return all
end

local function describe(f: Finding): string
	local line = string.format(
		"%s %s %s#%d edge %s %.1f..%.1f drop %.2f",
		LOG_PREFIX,
		f.Kind,
		f.Owner,
		f.Piece,
		f.Edge,
		f.From,
		f.To,
		f.Drop
	)
	if f.Other then
		line ..= ` -> {f.Other}`
	end
	return line
end

function MapAudit.report(): number
	local findings = MapAudit.run()
	local n = #findings
	for i = 1, math.min(n, W.Audit.MaxLines) do
		warn(describe(findings[i]))
	end
	if n > 0 then
		warn(`{LOG_PREFIX} {n} findings`)
	else
		print(`{LOG_PREFIX} OK: 0 findings`)
	end
	return n
end

return MapAudit
