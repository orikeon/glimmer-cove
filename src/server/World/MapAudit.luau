--!strict
-- Map audit (T61): a pure data check over Config.World and Config.Zones (through ZoneUtil). Lists every
-- platform edge with an exposed side, overlapping platforms, uncovered sea floor, wrongly tilted slabs and
-- creased wide twisted ramps (T74), valleys between slabs of different tilt direction (T76), and the tide
-- sweep (T77): peak waterline speed across every zone area and the tide curve band vs the slab extremes, and
-- the cove pad layout (T119): pads inside the island, apart from each other and clear of hub props.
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

-- Highest point of a slab's tilted top.
local function highestTop(s: SlabRef): number
	local _, high = topRange(s)
	return high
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

-- Tide sweep (T77) ------------------------------------------------------------------------------

-- One tide phase the sweep measures: a name, the explicit `now` it starts at, its length and whether it is
-- a Spring phase (falling into / rising out of a Spring low).
type SweepPhase = { Name: string, Start: number, Dur: number, Spring: boolean }

-- Crossing time (s) and peak waterline speed (studs/s) of one zone area in one phase.
export type SweepStat = {
	Owner: string,
	Piece: number,
	Area: string,
	Phase: string,
	Crossing: number,
	Peak: number,
	Limit: number,
}

local function isSpring(cycle: number): boolean
	return WorldClock.tide(cycle * Config.Tide.Cycle).Spring
end

-- First cycle >= 1 whose Rising starts from (or whose Falling ends in) a Spring low exactly when `spring`.
local function pickCycle(spring: boolean, falling: boolean): number
	for cycle = 1, Config.Tide.SpringEvery + 1 do
		local low = if falling then isSpring(cycle + 1) else isSpring(cycle)
		if low == spring then
			return cycle
		end
	end
	return 1
end

-- The four measured phases, built from Config.Tide (explicit `now` values for WorldClock.tide).
local function sweepPhases(): { SweepPhase }
	local T = Config.Tide
	local riseAt = T.LowDur
	local fallAt = T.LowDur + T.RiseDur + T.HighDur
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
	local out: { SweepStat } = {}
	for _, zone in Config.Zones do
		for index, area in zone.Areas do
			if area.Seabed then
				continue
			end
			local line = areaLine(area)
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
function MapAudit.sweep(): { Finding }
	local out: { Finding } = {}
	for _, s in MapAudit.sweepStats() do
		if s.Peak > s.Limit then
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
				"%s tide %s#%d %s %s: crossing %.1f s, peak %.1f studs/s (limit %.1f)",
				LOG_PREFIX,
				s.Owner,
				s.Piece,
				s.Area,
				s.Phase,
				s.Crossing,
				s.Peak,
				s.Limit
			)
		)
	end
	if n > 0 then
		warn(`{LOG_PREFIX} {n} findings`)
	else
		print(`{LOG_PREFIX} OK: 0 findings`)
	end
	return n
end

return MapAudit
