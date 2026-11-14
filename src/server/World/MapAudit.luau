--!strict
-- Map audit (T61): a pure data check over Config.World and Config.Zones (through ZoneUtil). Lists every
-- platform edge with an exposed side, overlapping platforms, uncovered sea floor, wrongly tilted slabs and
-- creased wide twisted ramps (T74), and the tide waterline speed across every spawn area (T75).
-- Creates no Instances and never yields. Rule (GDD 8): +Z is the open sea, every slab descends towards +Z.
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
-- GDD 8: +Z is the open sea, so every slab must descend towards +Z (Seaward nil = default "+Z").
local REQUIRED_SEAWARD = "+Z"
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
-- Tide sweep (T75).
local KIND_SWEEP = "sweep"
local KIND_BAND = "band"
local TIDE_OWNER = "tide"
local EDGE_BAND_TOP = "BandTop"
local EDGE_BAND_BOTTOM = "BandBottom"
local PHASE_FALLING = "Falling"
local PHASE_RISING = "Rising"
local PHASE_SPRING_FALLING = "SpringFalling"
local PHASE_SPRING_RISING = "SpringRising"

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

function MapAudit.tilt(): { Finding }
	local out: { Finding } = {}
	for _, zone in Config.Zones do
		for index, piece in zone.Pieces do
			if piece.Kind ~= SLAB then
				continue
			end
			local seaward = piece.Seaward
			if seaward ~= nil and seaward ~= REQUIRED_SEAWARD then
				table.insert(out, {
					Kind = KIND_TILT,
					Owner = zone.Id,
					Piece = index,
					Edge = seaward,
					From = 0,
					To = 0,
					Drop = 0,
				})
			end
		end
	end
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

-- Tide sweep (T75) ------------------------------------------------------------------------------

-- One sweep result: the waterline crossing one spawn area during one tide phase.
export type SweepStat = {
	Zone: string,
	Area: number,
	AreaId: string,
	Phase: string,
	Spring: boolean,
	Crossing: number, -- seconds the line is partly dry
	Peak: number, -- highest waterline speed (studs/s) over Audit.TideWindow
	Limit: number,
}

type SweepPhase = { Name: string, Spring: boolean, Start: number, Dur: number }

-- The four checked phases at explicit `now` values (cycle c is Spring when c % SpringEvery == 0; Rising goes
-- from lowLevel(c), Falling to lowLevel(c + 1)).
local function sweepPhases(): { SweepPhase }
	local T = Config.Tide
	local every = T.SpringEvery
	local riseAt = T.LowDur
	local fallAt = T.LowDur + T.RiseDur + T.HighDur
	return {
		{ Name = PHASE_FALLING, Spring = false, Start = every * T.Cycle + fallAt, Dur = T.FallDur },
		{ Name = PHASE_RISING, Spring = false, Start = (every + 1) * T.Cycle + riseAt, Dur = T.RiseDur },
		{ Name = PHASE_SPRING_FALLING, Spring = true, Start = (2 * every - 1) * T.Cycle + fallAt, Dur = T.FallDur },
		{ Name = PHASE_SPRING_RISING, Spring = true, Start = 2 * every * T.Cycle + riseAt, Dur = T.RiseDur },
	}
end

-- Water levels of one phase every TideStep seconds, from one TideWindow before its start to one after its end
-- (the level is constant outside the phase, so edge windows see the slow start / stop too).
local function phaseLevels(phase: SweepPhase): ({ number }, number)
	local audit = W.Audit
	local step, window = audit.TideStep, audit.TideWindow
	local first = phase.Start - window
	local count = math.floor((phase.Dur + 2 * window) / step)
	local levels: { number } = {}
	for i = 0, count do
		table.insert(levels, WorldClock.tide(first + i * step).Level)
	end
	return levels, math.max(math.floor(window / step + W.SeamEpsilon), 1)
end

-- Every area result of every phase, in zone / area / phase order. Pure: WorldClock.tide at explicit times,
-- ZoneUtil.groundY only.
function MapAudit.sweepStats(): { SweepStat }
	local out: { SweepStat } = {}
	local audit = W.Audit
	local sample, step = audit.Sample, audit.TideStep
	local phases = sweepPhases()
	local levelsOf: { { number } } = {}
	local lag = 1
	for i, phase in phases do
		levelsOf[i], lag = phaseLevels(phase)
	end
	local window = lag * step
	for _, zone in Config.Zones do
		for index, area in zone.Areas do
			if area.Seabed then
				continue
			end
			local x = (area.MinX + area.MaxX) / 2
			local heights: { number } = {}
			local points = math.floor((area.MaxZ - area.MinZ) / sample + W.SeamEpsilon)
			for k = 0, points do
				table.insert(heights, (ZoneUtil.groundY(x, area.MinZ + k * sample)))
			end
			for i, phase in phases do
				local dry: { number } = {}
				local lo, hi = math.huge, -math.huge
				for _, level in levelsOf[i] do
					local n = 0
					for _, y in heights do
						if y > level then
							n += 1
						end
					end
					local d = n * sample
					table.insert(dry, d)
					lo, hi = math.min(lo, d), math.max(hi, d)
				end
				local partly, peak = 0, 0
				for t, d in dry do
					if d > lo and d < hi then
						partly += 1
					end
					local later = dry[t + lag]
					if later then
						peak = math.max(peak, math.abs(later - d) / window)
					end
				end
				table.insert(out, {
					Zone = zone.Id,
					Area = index,
					AreaId = area.Id,
					Phase = phase.Name,
					Spring = phase.Spring,
					Crossing = partly * step,
					Peak = peak,
					Limit = if phase.Spring then audit.TideSpringMaxSpeed else audit.TideMaxSpeed,
				})
			end
		end
	end
	return out
end

-- Highest / lowest top of every zone slab, at the slab corners.
local function slabExtremes(): (number, number)
	local top, bottom = -math.huge, math.huge
	for _, zone in Config.Zones do
		for _, piece in zone.Pieces do
			local minX, maxX, minZ, maxZ = piece.MinX, piece.MaxX, piece.MinZ, piece.MaxZ
			if piece.Kind ~= SLAB or not (minX and maxX and minZ and maxZ) then
				continue
			end
			for _, x in { minX, maxX } do
				for _, z in { minZ, maxZ } do
					local y = ZoneUtil.slabTop(piece, x, z)
					top, bottom = math.max(top, y), math.min(bottom, y)
				end
			end
		end
	end
	return top, bottom
end

-- Waterline speed across every non-Seabed spawn area (T75): finding per area / phase whose peak speed exceeds
-- its limit (From = crossing seconds, To = peak studs/s, Drop = limit), plus a 'band' finding when the tide
-- curve band (Config.Tide.Curve) no longer matches the slab extremes (From = Config, To = slabs, Drop = diff).
function MapAudit.sweep(): { Finding }
	local out: { Finding } = {}
	for _, s in MapAudit.sweepStats() do
		if s.Peak > s.Limit then
			table.insert(out, {
				Kind = KIND_SWEEP,
				Owner = s.Zone,
				Piece = s.Area,
				Edge = s.Phase,
				From = s.Crossing,
				To = s.Peak,
				Drop = s.Limit,
			})
		end
	end
	local curve = Config.Tide.Curve
	local top, bottom = slabExtremes()
	local checks: { { Name: string, Configured: number, Measured: number } } = {
		{ Name = EDGE_BAND_TOP, Configured = curve.BandTop, Measured = top },
		{ Name = EDGE_BAND_BOTTOM, Configured = curve.BandBottom, Measured = bottom },
	}
	for _, check in checks do
		local diff = math.abs(check.Configured - check.Measured)
		if diff > W.Audit.Tolerance then
			table.insert(out, {
				Kind = KIND_BAND,
				Owner = TIDE_OWNER,
				Piece = 0,
				Edge = check.Name,
				From = check.Configured,
				To = check.Measured,
				Drop = diff,
			})
		end
	end
	return out
end

function MapAudit.run(): { Finding }
	local all: { Finding } = {}
	for _, part in {
		MapAudit.edges(),
		MapAudit.overlaps(),
		MapAudit.coverage(),
		MapAudit.tilt(),
		MapAudit.creases(),
		MapAudit.sweep(),
	} do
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
	-- Tide sweep summary (T75): one line per zone / area / phase, outside the MaxLines findings cap.
	for _, s in MapAudit.sweepStats() do
		print(
			string.format(
				"%s tide %s#%d(%s) %s crossing %.1f s peak %.1f / %.1f stud/s",
				LOG_PREFIX,
				s.Zone,
				s.Area,
				s.AreaId,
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
