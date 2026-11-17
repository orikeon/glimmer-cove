--!strict
-- Map audit (T61): a pure data check over Config.World and Config.Zones (through ZoneUtil). Lists every
-- platform edge with an exposed side, overlapping platforms, uncovered sea floor, wrongly tilted slabs and
-- creased wide twisted ramps (T74), valleys between slabs of different tilt direction (T76), and the tide
-- sweep (T77): peak waterline speed across every zone area and the tide curve band vs the slab extremes, and
-- the cove pad layout (T119): pads inside the island, apart from each other and clear of hub props, and the cove
-- upgrades (T120): fence / annex / pool shape / pad path clear of decor anchors, clam, sign, spawn and the delivery
-- path, inside the pad, and the worst-case part budget.
-- Creates no Instances and never yields. Ridge rule (T76, Data/Zones header): every slab descends away from the
-- Z -60 ridge, in the direction Config.World.SeawardByZone gives its zone (default "+Z").
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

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
local KIND_SWEEP = "sweep"
local KIND_BAND = "band"
local TIDE_OWNER = "tide"
local EDGE_BAND_TOP = "BandTop"
local EDGE_BAND_BOTTOM = "BandBottom"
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

-- Walks the sea floor bounds in `step` studs from (MinX, MinZ) + Audit.GridOffset, X outer, Z inner: `column(x)`
-- (optional) before each X column, then `visit(x, z)` per point. Shared by MapAudit.coverage and MapProbe's
-- surface pass; `visit` may yield.
function MapAudit.forSeaFloorGrid(step: number, visit: (x: number, z: number) -> (), column: ((x: number) -> ())?)
	local s, offset = W.SeaFloor, W.Audit.GridOffset
	local x = s.MinX + offset
	while x <= s.MaxX do
		if column then
			column(x)
		end
		local z = s.MinZ + offset
		while z <= s.MaxZ do
			visit(x, z)
			z += step
		end
		x += step
	end
end

function MapAudit.coverage(): { Finding }
	local out: { Finding } = {}
	local current: Finding? = nil
	MapAudit.forSeaFloorGrid(W.Audit.Grid, function(x: number, z: number)
		local _, owner = ZoneUtil.groundY(x, z)
		if owner == nil and openRectAt(x, z) == nil then
			if current then
				current.To = z
			else
				local finding: Finding = {
					Kind = KIND_UNCOVERED,
					Owner = SEAFLOOR_OWNER,
					Piece = 0,
					Edge = `X={string.format("%.2f", x)}`,
					From = z,
					To = z,
					Drop = 0,
				}
				current = finding
				table.insert(out, finding)
			end
		else
			current = nil
		end
	end, function()
		current = nil
	end)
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

-- Lowest and highest point of a slab's tilted top (a plane, so both are at corners).
local function topRange(s: SlabRef): (number, number)
	local low, high = math.huge, -math.huge
	for _, x in { s.MinX, s.MaxX } do
		for _, z in { s.MinZ, s.MaxZ } do
			local y = ZoneUtil.slabTop(s.Data, x, z)
			low, high = math.min(low, y), math.max(high, y)
		end
	end
	return low, high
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
	local _, high = topRange(s)
	return high - seamLow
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

-- Tide sweep (T77) ------------------------------------------------------------------------------

-- One tide phase the sweep measures: a name, the explicit `now` it starts at, its length and whether it is
-- a Spring phase (falling into / rising out of a Spring low).
type SweepPhase = { Name: string, Start: number, Dur: number, Spring: boolean }

-- Crossing time (s) and peak waterline speed (studs/s) of one zone area in one phase. InBand (T123): the
-- area's sample line reaches the plateau band (highest surface >= Tide.Curve.BandBottom - Blend); only those
-- areas are checked against Limit, the band-weighted curve deliberately rushes the level below the band.
export type SweepStat = {
	Owner: string,
	Piece: number,
	Area: string,
	Phase: string,
	Crossing: number,
	Peak: number,
	Limit: number,
	InBand: boolean,
}

-- First cycle >= 1 whose Rising starts from (or whose Falling ends in) a Spring low exactly when `spring`.
local function pickCycle(spring: boolean, falling: boolean): number
	for cycle = 1, Config.Tide.SpringEvery + 1 do
		local low = WorldClock.isSpringCycle(if falling then cycle + 1 else cycle)
		if low == spring then
			return cycle
		end
	end
	return 1
end

-- The four measured phases (explicit `now` values for WorldClock.tide, phase offsets from WorldClock).
local function sweepPhases(): { SweepPhase }
	local T = Config.Tide
	local riseAt, _, fallAt = WorldClock.phaseOffsets()
	local function at(cycle: number, offset: number): number
		return cycle * T.Cycle + offset
	end
	return {
		{ Name = "Falling", Start = at(pickCycle(false, true), fallAt), Dur = T.FallDur, Spring = false },
		{ Name = "Rising", Start = at(pickCycle(false, false), riseAt), Dur = T.RiseDur, Spring = false },
		{ Name = "SpringFalling", Start = at(pickCycle(true, true), fallAt), Dur = T.FallDur, Spring = true },
		{ Name = "SpringRising", Start = at(pickCycle(true, false), riseAt), Dur = T.RiseDur, Spring = true },
	}
end

-- Water level of every sample of a phase (TideStep apart, last one at the phase end).
local function phaseLevels(p: SweepPhase): { number }
	local step = W.Audit.TideStep
	local count = math.max(1, math.ceil(p.Dur / step))
	local levels: { number } = table.create(count + 1)
	for i = 0, count do
		levels[i + 1] = WorldClock.tide(p.Start + math.min(i * step, p.Dur)).Level
	end
	return levels
end

-- Surface heights along the line X = area mid, Z MinZ..MaxZ in Sample steps.
local function areaLine(area: ZoneUtil.AreaRow): { number }
	local sample = W.Audit.Sample
	local x = (area.MinX + area.MaxX) / 2
	local steps = math.floor((area.MaxZ - area.MinZ) / sample)
	local ys: { number } = table.create(steps + 1)
	for i = 0, steps do
		ys[i + 1] = (ZoneUtil.groundY(x, math.min(area.MinZ + i * sample, area.MaxZ)))
	end
	return ys
end

local function dryLength(line: { number }, level: number): number
	local n = 0
	for _, y in line do
		if y > level then
			n += 1
		end
	end
	return n * W.Audit.Sample
end

-- Per zone / non-Seabed area / phase: crossing time (first change of the dry length until its final value)
-- and peak waterline speed |dry(t + TideWindow) - dry(t)| / TideWindow. Pure: WorldClock.tide with explicit
-- `now` values and ZoneUtil.groundY only.
function MapAudit.sweepStats(): { SweepStat }
	local audit = W.Audit
	local step, window = audit.TideStep, audit.TideWindow
	local lag = math.max(1, math.round(window / step))
	local phases = sweepPhases()
	local levels: { { number } } = {}
	for i, p in phases do
		levels[i] = phaseLevels(p)
	end
	local curve = Config.Tide.Curve
	local bandFloor = curve.BandBottom - curve.Blend
	local out: { SweepStat } = {}
	for _, zone in Config.Zones do
		for index, area in zone.Areas do
			if area.Seabed then
				continue
			end
			local line = areaLine(area)
			local top = -math.huge
			for _, y in line do
				top = math.max(top, y)
			end
			local inBand = top >= bandFloor
			for i, p in phases do
				local dry: { number } = {}
				for k, level in levels[i] do
					dry[k] = dryLength(line, level)
				end
				local n = #dry
				local first, final = dry[1], dry[n]
				local startAt: number? = nil
				local endAt = 0
				for k = 1, n do
					if startAt == nil and dry[k] ~= first then
						startAt = (k - 1) * step
					end
					if dry[k] ~= final then
						endAt = k * step
					end
				end
				local crossing = if startAt then math.max(0, math.min(endAt, p.Dur) - startAt) else 0
				local peak = 0
				for k = 1, n - lag do
					peak = math.max(peak, math.abs(dry[k + lag] - dry[k]) / (lag * step))
				end
				table.insert(out, {
					Owner = zone.Id,
					Piece = index,
					Area = area.Id,
					Phase = p.Name,
					Crossing = crossing,
					Peak = peak,
					Limit = if p.Spring then audit.TideSpringMaxSpeed else audit.TideMaxSpeed,
					InBand = inBand,
				})
			end
		end
	end
	return out
end

-- A 'band' finding when a configured band edge is more than Audit.Tolerance from the measured slab extreme.
local function bandCheck(out: { Finding }, edge: string, configured: number, measured: number)
	local diff = math.abs(configured - measured)
	if diff > W.Audit.Tolerance then
		table.insert(out, {
			Kind = KIND_BAND,
			Owner = TIDE_OWNER,
			Piece = 0,
			Edge = edge,
			From = configured,
			To = measured,
			Drop = diff,
		})
	end
end

-- Tide sweep check (T77): a 'sweep' finding per zone area / phase whose peak waterline speed exceeds the
-- limit (From = crossing seconds, To = peak speed, Drop = limit), and a 'band' finding when
-- Config.Tide.Curve.BandTop / BandBottom drift more than Audit.Tolerance from the highest / lowest slab top.
-- Areas entirely below the plateau band (InBand false, T123) are not speed-checked.
function MapAudit.sweep(): { Finding }
	local out: { Finding } = {}
	for _, s in MapAudit.sweepStats() do
		if s.InBand and s.Peak > s.Limit then
			table.insert(out, {
				Kind = KIND_SWEEP,
				Owner = s.Owner,
				Piece = s.Piece,
				Edge = s.Phase,
				From = s.Crossing,
				To = s.Peak,
				Drop = s.Limit,
				Other = s.Area,
			})
		end
	end
	local low, high = math.huge, -math.huge
	for _, s in slabRefs() do
		local a, b = topRange(s)
		low, high = math.min(low, a), math.max(high, b)
	end
	local curve = Config.Tide.Curve
	bandCheck(out, EDGE_BAND_TOP, curve.BandTop, high)
	bandCheck(out, EDGE_BAND_BOTTOM, curve.BandBottom, low)
	return out
end

-- Cove pads (T119) ----------------------------------------------------------------------------

type Rect = { MinX: number, MaxX: number, MinZ: number, MaxZ: number }

-- World X/Z footprint of plot `index`'s pad (Config.Cove.Centers + PadMin / PadMax).
local function padRect(index: number): Rect
	local C = Config.Cove
	local c = C.Centers[index]
	return { MinX = c.X + C.PadMin.X, MaxX = c.X + C.PadMax.X, MinZ = c.Z + C.PadMin.Z, MaxZ = c.Z + C.PadMax.Z }
end

-- Square-ish X/Z footprint of `size` (X / Z used) centred on `at`.
local function footprint(at: Vector3, size: Vector3): Rect
	local hx, hz = size.X / 2, size.Z / 2
	return { MinX = at.X - hx, MaxX = at.X + hx, MinZ = at.Z - hz, MaxZ = at.Z + hz }
end

-- Clear distance between two rects along the axis that separates them most (< 0: they overlap). Expanding one
-- rect by d on every side makes them overlap exactly when this is < d.
local function gap(a: Rect, b: Rect): number
	local gx = math.max(a.MinX - b.MaxX, b.MinX - a.MaxX)
	local gz = math.max(a.MinZ - b.MaxZ, b.MinZ - a.MaxZ)
	return math.max(gx, gz)
end

local KIND_PAD = "Pad"
local PAD_OWNER = "cove"
local EDGE_ISLAND = "Island"
local EDGE_PAD = "Pad"
local EDGE_PROP = "Prop"
local EDGE_AREA = "SpawnArea"

-- Every hub obstacle a pad must keep Cove.PadClearance from: named X/Z footprints of the World props
-- (Rocks / Palms / Lanterns at their Props sizes, scale 1 as WorldService builds them), the lighthouse base,
-- the SpawnLocation and the Safety rescue points.
local function hubObstacles(): { { Name: string, Rect: Rect } }
	local P = W.Props
	local list: { { Name: string, Rect: Rect } } = {}
	local function add(name: string, positions: { Vector3 }, size: Vector3)
		for i, at in positions do
			table.insert(list, { Name = `{name}{i}`, Rect = footprint(at, size) })
		end
	end
	add("Rock", W.Rocks, P.Rock.Size)
	add("Palm", W.Palms, P.Palm.Size)
	add("Lantern", W.Lanterns, P.Lantern.Size)
	local d = W.Lighthouse.BaseDiameter
	add("Lighthouse", { W.Lighthouse.Position }, Vector3.new(d, 0, d))
	add("Spawn", { W.Spawn }, W.SpawnSize)
	add("Rescue", Config.Safety.Spawns, Vector3.zero)
	return list
end

-- Pad layout (T119): every pad lies inside the island minus Cove.PadIslandInset, no two pads touch or overlap,
-- every hub obstacle (hubObstacles) keeps Cove.PadClearance from every pad and no zone node spawn area overlaps
-- a pad. Piece = plot index, Drop = the shortfall in studs, Other = what it hit.
function MapAudit.pads(): { Finding }
	local out: { Finding } = {}
	local C = Config.Cove
	local eps = W.SeamEpsilon
	local island = W.Island
	local inset = C.PadIslandInset
	local function add(index: number, edge: string, from: number, to: number, drop: number, other: string?)
		table.insert(out, {
			Kind = KIND_PAD,
			Owner = PAD_OWNER,
			Piece = index,
			Edge = edge,
			From = from,
			To = to,
			Drop = drop,
			Other = other,
		})
	end
	local pads: { Rect } = {}
	for index = 1, #C.Centers do
		pads[index] = padRect(index)
	end
	local obstacles = hubObstacles()
	for index, pad in pads do
		-- Inside the island minus the inset (worst side).
		local margin = math.min(
			pad.MinX - island.MinX,
			island.MaxX - pad.MaxX,
			pad.MinZ - island.MinZ,
			island.MaxZ - pad.MaxZ
		)
		if margin < inset - eps then
			add(index, EDGE_ISLAND, margin, inset, inset - margin, ISLAND_OWNER)
		end
		for other = index + 1, #pads do
			local g = gap(pad, pads[other])
			if g < eps then
				add(index, EDGE_PAD, g, 0, -g, `{EDGE_PAD}#{other}`)
			end
		end
		for _, o in obstacles do
			local g = gap(pad, o.Rect)
			if g < C.PadClearance - eps then
				add(index, EDGE_PROP, g, C.PadClearance, C.PadClearance - g, o.Name)
			end
		end
		for _, zone in Config.Zones do
			for _, area in zone.Areas do
				local g = gap(pad, { MinX = area.MinX, MaxX = area.MaxX, MinZ = area.MinZ, MaxZ = area.MaxZ })
				if g < 0 then
					add(index, EDGE_AREA, g, 0, -g, `{zone.Id}/{area.Id}`)
				end
			end
		end
	end
	return out
end

-- Cove upgrades (T120) ------------------------------------------------------------------------
-- A pure check in local plot coordinates (every plot shares the layout): the worst-case footprint of each upgrade
-- piece (fence runs at their widest level, the annex area, the pool shape reach, the pad path) against the decor
-- anchor footprints (Wonder size on Wonder spots), the clam, the sign, the spawn circle and the delivery path, plus
-- the pad / back strip bounds and the worst-case part budget.

type Circle = { X: number, Z: number, R: number }
type Shape = { Name: string, Rect: Rect?, Circle: Circle? }

local KIND_COVE = "CoveUpgrade"
local KIND_COVE_BUDGET = "CoveBudget"
local EDGE_BOUNDS = "Bounds"
local EDGE_PARTS = "Parts"

local function rectShape(name: string, at: Vector3, size: Vector3): Shape
	return { Name = name, Rect = footprint(at, size) }
end

local function circleShape(name: string, at: Vector3, radius: number): Shape
	return { Name = name, Circle = { X = at.X, Z = at.Z, R = radius } }
end

-- Clear distance from `rect` to `circle` (< 0: they overlap).
local function rectCircleGap(rect: Rect, circle: Circle): number
	local dx = math.max(rect.MinX - circle.X, 0, circle.X - rect.MaxX)
	local dz = math.max(rect.MinZ - circle.Z, 0, circle.Z - rect.MaxZ)
	if dx == 0 and dz == 0 then
		return -circle.R
	end
	return math.sqrt(dx * dx + dz * dz) - circle.R
end

local function shapeGap(a: Shape, b: Shape): number
	local ar, br, ac, bc = a.Rect, b.Rect, a.Circle, b.Circle
	if ar and br then
		return gap(ar, br)
	elseif ar and bc then
		return rectCircleGap(ar, bc)
	elseif ac and br then
		return rectCircleGap(br, ac)
	elseif ac and bc then
		return math.sqrt((ac.X - bc.X) ^ 2 + (ac.Z - bc.Z) ^ 2) - ac.R - bc.R
	end
	return math.huge
end

-- Widest half-width across a fence run over every fence level (posts, walls, knobs, lamps, the collider).
local function fenceHalfWidth(): number
	local F = Config.CoveUpgrades.Fence
	local widths = {
		F.Thickness,
		F.RopePosts.PostDiameter,
		F.WovenFence.PostSize,
		F.WovenFence.PanelThickness,
		F.CoralWall.Thickness,
		F.CoralWall.Knob.X,
		F.CoralWall.Knob.Z,
		F.PearlRail.PostDiameter,
		F.PearlRail.Lamp,
	}
	local widest = 0
	for _, w in widths do
		widest = math.max(widest, w)
	end
	return widest / 2
end

-- Upgrade pieces: { track id, worst-case X/Z footprint }.
local function coveUpgradePieces(): { { Track: string, Shape: Shape } }
	local C = Config.Cove
	local CU = Config.CoveUpgrades
	local list: { { Track: string, Shape: Shape } } = {}
	local hw = fenceHalfWidth()
	for i, run in CU.Fence.Layout.Runs do
		local rect: Rect = {
			MinX = math.min(run.A.X, run.B.X) - hw,
			MaxX = math.max(run.A.X, run.B.X) + hw,
			MinZ = math.min(run.A.Z, run.B.Z) - hw,
			MaxZ = math.max(run.A.Z, run.B.Z) + hw,
		}
		table.insert(list, { Track = "fence", Shape = { Name = `fence{i}`, Rect = rect } })
	end
	table.insert(list, { Track = "annex", Shape = rectShape("annex", CU.Annex.Center, CU.Annex.Size) })
	table.insert(list, { Track = "pool", Shape = circleShape("pool", C.Local.Pool, CU.Pool.Reach) })
	local pad = CU.Pad
	local fromZ = C.Local.Pool.Z + CU.Pool.Reach
	local pathAt = Vector3.new(pad.PathX, 0, (fromZ + C.PadMax.Z) / 2)
	table.insert(list, {
		Track = "pad",
		Shape = rectShape("path", pathAt, Vector3.new(pad.PathWidth, 0, C.PadMax.Z - fromZ)),
	})
	return list
end

-- Everything an upgrade piece must not overlap. The delivery path runs from the pad front to the pool rim.
local function coveObstacles(): { Shape }
	local C = Config.Cove
	local CU = Config.CoveUpgrades
	local S = Config.DecorShapes
	local wonder: { [number]: boolean } = {}
	for _, spot in Config.DecorRules.WonderSpots do
		wonder[spot] = true
	end
	local list: { Shape } = {}
	for i, anchor in C.Anchors do
		local side = if wonder[i] then S.WonderFootprint else S.MaxFootprint
		table.insert(list, rectShape(`decor{i}`, anchor, Vector3.new(side, 0, side)))
	end
	table.insert(list, rectShape("clam", C.Local.Clam, C.Clam))
	-- The sign is its post (a circle around the sign point) plus the board, which CoveBuilder.buildSign hangs on the
	-- +Z face of the post: Z from SignPostDiameter / 2 to SignPostDiameter / 2 + SignBoard.Z past the post centre.
	local postRadius = C.SignPostDiameter / 2
	table.insert(list, circleShape("signPost", C.Local.Sign, postRadius))
	local boardAt = C.Local.Sign + Vector3.new(0, 0, postRadius + C.SignBoard.Z / 2)
	table.insert(list, rectShape("signBoard", boardAt, C.SignBoard))
	table.insert(list, circleShape("spawn", C.Local.Spawn, CU.Audit.SpawnRadius))
	local rimZ = C.Local.Pool.Z + CU.Pool.Reach
	local deliveryAt = Vector3.new(C.Local.Spawn.X, 0, (rimZ + C.PadMax.Z) / 2)
	table.insert(list, rectShape("delivery", deliveryAt, Vector3.new(CU.Audit.DeliveryWidth, 0, C.PadMax.Z - rimZ)))
	return list
end

-- Worst-case cove upgrade BaseParts on every plot (summed from CoveUpgrades.PartCaps), and the fixed allowance
-- Config.Perf declares for them (independent of the caps, so a cap raise past it is caught here).
function MapAudit.coveUpgradeParts(): (number, number)
	local perPlot = 0
	for _, cap in Config.CoveUpgrades.PartCaps do
		perPlot += cap
	end
	return perPlot * #Config.Cove.Centers, Config.Perf.CoveUpgradeParts
end

function MapAudit.coveUpgrades(): { Finding }
	local out: { Finding } = {}
	local C = Config.Cove
	local CU = Config.CoveUpgrades
	local eps = W.SeamEpsilon
	local function add(piece: number, edge: string, from: number, to: number, other: string?)
		table.insert(out, {
			Kind = KIND_COVE,
			Owner = PAD_OWNER,
			Piece = piece,
			Edge = edge,
			From = from,
			To = to,
			Drop = to - from,
			Other = other,
		})
	end
	local padBounds: Rect = { MinX = C.PadMin.X, MaxX = C.PadMax.X, MinZ = C.PadMin.Z, MaxZ = C.PadMax.Z }
	local annexBounds: Rect = { MinX = C.PadMin.X, MaxX = C.PadMax.X, MinZ = C.PadMin.Z, MaxZ = C.PadMin.Z + CU.Annex.BackStrip }
	local obstacles = coveObstacles()
	for i, piece in coveUpgradePieces() do
		local shape = piece.Shape
		-- Inside the pad (annex: inside the back strip); margin < 0 = sticks out.
		local bounds = if piece.Track == "annex" then annexBounds else padBounds
		local r = shape.Rect
		if r == nil then
			local c = shape.Circle :: Circle
			r = footprint(Vector3.new(c.X, 0, c.Z), Vector3.one * 2 * c.R)
		end
		assert(r, "cove upgrade piece without a shape")
		local margin = math.min(r.MinX - bounds.MinX, bounds.MaxX - r.MaxX, r.MinZ - bounds.MinZ, bounds.MaxZ - r.MaxZ)
		if margin < -eps then
			add(i, EDGE_BOUNDS, margin, 0, `{piece.Track}/{shape.Name}`)
		end
		for _, o in obstacles do
			-- The pool is where the delivery path and the pad path lead: touching it is the point.
			if o.Name == "delivery" and (piece.Track == "pool" or piece.Track == "pad") then
				continue
			end
			if o.Name == "spawn" and piece.Track == "pad" then
				continue -- the flat path runs under the spawn point by design
			end
			local g = shapeGap(shape, o)
			if g < -eps then
				add(i, `{piece.Track}/{shape.Name}`, g, 0, o.Name)
			end
		end
	end
	local worst, allowance = MapAudit.coveUpgradeParts()
	if worst > allowance then
		table.insert(out, {
			Kind = KIND_COVE_BUDGET,
			Owner = PAD_OWNER,
			Piece = #C.Centers,
			Edge = EDGE_PARTS,
			From = worst,
			To = allowance,
			Drop = worst - allowance,
		})
	end
	return out
end

function MapAudit.run(): { Finding }
	local all: { Finding } = {}
	for _, part in
		{
			MapAudit.edges(),
			MapAudit.overlaps(),
			MapAudit.coverage(),
			MapAudit.tilt(),
			MapAudit.creases(),
			MapAudit.sweep(),
			MapAudit.pads(),
			MapAudit.coveUpgrades(),
		}
	do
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
	-- Tide sweep summary (T77): one line per zone / area / phase, outside the MaxLines findings cap.
	for _, s in MapAudit.sweepStats() do
		print(
			string.format(
				"%s tide %s#%d %s %s: crossing %.1f s, peak %.1f studs/s (limit %.1f)%s",
				LOG_PREFIX,
				s.Owner,
				s.Piece,
				s.Area,
				s.Phase,
				s.Crossing,
				s.Peak,
				s.Limit,
				if s.InBand then "" else " (below band, not checked)"
			)
		)
	end
	-- Cove upgrade part budget (T120): worst case for every plot maxed vs the Config.Perf raise.
	local worst, allowance = MapAudit.coveUpgradeParts()
	print(
		`{LOG_PREFIX} cove upgrades worst case {worst} parts for {#Config.Cove.Centers} plots (allowance {allowance}, base {Config.Perf.BaseWorldParts}, MaxWorldParts {Config.Perf.MaxWorldParts})`
	)
	if n > 0 then
		warn(`{LOG_PREFIX} {n} findings`)
	else
		print(`{LOG_PREFIX} OK: 0 findings`)
	end
	return n
end

return MapAudit
