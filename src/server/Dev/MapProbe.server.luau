--!strict
-- Map ray probe (T67), Studio only: checks the BUILT world against the design with real rays.
--   SURFACE: a downward ray grid over the sea floor bounds must hit every point (no hole) at
--            ZoneUtil.groundY (no exposed base, no step the data does not know).
--   ZFIGHT:  at every hit, a second cast that ignores the hit part must not find a parallel face within
--            ZFightGap (top faces and, in the void pass, side faces).
--   VOID:    under every platform edge that drops, horizontal rays from just outside must meet a wall
--            right at the edge plane (nothing see-through under any edge).
-- Raycasts only against parts tagged Config.World.PieceTag. Nothing requires this script; it changes nothing
-- in the world except the momentary per-ray query toggle on the first hit part, always restored.
local RunService = game:GetService("RunService")

-- Gate first: outside Studio nothing else runs (no WaitForChild, no require).
if not RunService:IsStudio() then
	return
end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local W = Config.World
local A = W.Audit

-- Second gate: with the probe disabled, return before any other WaitForChild or require.
if not A.ProbeEnabled then
	return
end

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local MapAudit = require(script.Parent.Parent:WaitForChild("World"):WaitForChild("MapAudit"))

local LOG_PREFIX = "[MapProbe]"
local WORLD_FOLDER = "World"
local KIND_HOLE = "Hole"
local KIND_SURFACE = "Surface"
local KIND_VOID = "Void"
local KIND_ZFIGHT = "ZFight"

type Counts = { [string]: number }

local lines: { string } = {}
local counts: Counts = { [KIND_HOLE] = 0, [KIND_SURFACE] = 0, [KIND_VOID] = 0, [KIND_ZFIGHT] = 0 }
local rays = 0
local params = RaycastParams.new()

local function finding(kind: string, text: string)
	counts[kind] += 1
	table.insert(lines, `{LOG_PREFIX} {kind} {text}`)
end

local sinceYield = 0

-- Every ray (including second casts) counts; the yield only happens here, never inside castBehind.
local function cast(origin: Vector3, direction: Vector3): RaycastResult?
	rays += 1
	sinceYield += 1
	if sinceYield >= A.YieldEvery then
		sinceYield = 0
		task.wait()
	end
	return Workspace:Raycast(origin, direction, params)
end

-- Second cast along the same ray with the first hit part left out of spatial queries, restored even when
-- the cast errors. No yield happens between the toggle and the restore. Only CanQuery is toggled.
-- NOTE: if the engine still reports the same part (e.g. it keeps CanCollide parts queryable), that second
-- hit is treated as "nothing behind" so it can never produce a false ZFight; the Studio run confirms it.
local function castBehind(origin: Vector3, direction: Vector3, first: RaycastResult): RaycastResult?
	local part = first.Instance
	local canQuery = part.CanQuery
	part.CanQuery = false
	rays += 1
	sinceYield += 1
	local ok, result = pcall(function(): RaycastResult?
		return Workspace:Raycast(origin, direction, params)
	end)
	part.CanQuery = canQuery
	if not ok then
		warn(`{LOG_PREFIX} second cast failed: {result}`)
		return nil
	end
	if result and result.Instance == part then
		return nil
	end
	return result
end

local function checkZFight(origin: Vector3, direction: Vector3, first: RaycastResult, where: string)
	local second = castBehind(origin, direction, first)
	if not second then
		return
	end
	local gap = (second.Position - first.Position).Magnitude
	if gap < A.ZFightGap and first.Normal:Dot(second.Normal) >= A.ZFightDot then
		finding(
			KIND_ZFIGHT,
			`{where} {first.Instance:GetFullName()} / {second.Instance:GetFullName()} gap {string.format("%.3f", gap)}`
		)
	end
end

local function matchesDesign(x: number, z: number, y: number): boolean
	local tol, skip = A.Tolerance, A.EdgeSkip
	local candidates = {
		Vector2.new(x, z),
		Vector2.new(x + skip, z),
		Vector2.new(x - skip, z),
		Vector2.new(x, z + skip),
		Vector2.new(x, z - skip),
	}
	for _, p in candidates do
		if math.abs(ZoneUtil.groundY(p.X, p.Y) - y) <= tol then
			return true
		end
	end
	return false
end

local function surfacePass()
	local s = W.SeaFloor
	local down = Vector3.new(0, -A.RayLength, 0)
	local x = s.MinX + A.GridOffset
	while x <= s.MaxX do
		local z = s.MinZ + A.GridOffset
		while z <= s.MaxZ do
			local origin = Vector3.new(x, A.RayTop, z)
			local hit = cast(origin, down)
			local at = `x {string.format("%.2f", x)} z {string.format("%.2f", z)}`
			if not hit then
				finding(KIND_HOLE, at)
			else
				local got = hit.Position.Y
				if not matchesDesign(x, z, got) then
					local expected = ZoneUtil.groundY(x, z)
					finding(
						KIND_SURFACE,
						`{at} expected {string.format("%.2f", expected)} got {string.format("%.2f", got)} {hit.Instance:GetFullName()}`
					)
				end
				checkZFight(origin, down, hit, `top {at}`)
			end
			z += A.ProbeGrid
		end
		x += A.ProbeGrid
	end
end

local function voidPass()
	local reach = A.VoidStart + A.VoidDepth
	for _, sample in MapAudit.edgeSamples() do
		local top, bottom = sample.Inner.Y, sample.Outer.Y
		if top - bottom <= A.Tolerance then
			continue
		end
		local n = sample.Normal
		-- Edge point: halfway between the inner and outer sample points (they straddle the edge plane).
		local edgeX = (sample.Inner.X + sample.Outer.X) / 2
		local edgeZ = (sample.Inner.Z + sample.Outer.Z) / 2
		local direction = -n * reach
		local y = bottom + A.VoidStep / 2
		while y <= top - A.VoidStep / 2 do
			local origin = Vector3.new(edgeX + n.X * A.VoidStart, y, edgeZ + n.Z * A.VoidStart)
			local where =
				`{sample.Owner}#{sample.Piece} edge {sample.Edge} along {string.format("%.1f", sample.Along)} y {string.format("%.2f", y)}`
			local hit = cast(origin, direction)
			if not hit then
				finding(KIND_VOID, where)
			else
				checkZFight(origin, direction, hit, `side {where}`)
			end
			y += A.VoidStep
		end
	end
end

local function report()
	for i = 1, math.min(#lines, A.MaxLines) do
		warn(lines[i])
	end
	local summary =
		`{LOG_PREFIX} holes {counts[KIND_HOLE]}, surface {counts[KIND_SURFACE]}, void {counts[KIND_VOID]}, zfight {counts[KIND_ZFIGHT]} ({rays} rays)`
	if #lines > 0 then
		warn(summary)
	else
		print(summary)
	end
	MapAudit.report()
end

Workspace:WaitForChild(WORLD_FOLDER)
task.wait(A.ProbeDelay)

params.FilterType = Enum.RaycastFilterType.Include
params.FilterDescendantsInstances = CollectionService:GetTagged(W.PieceTag)

local ok, err = pcall(function()
	surfacePass()
	voidPass()
end)
if not ok then
	warn(`{LOG_PREFIX} probe failed: {err}`)
end
report()
