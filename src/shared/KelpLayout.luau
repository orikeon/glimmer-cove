--!strict
-- Kelp thicket / maze layout (T82, DECISIONS 2026-11-14). Pure: no Instances, no yields, no workspace access.
-- forZone(zone) returns the zone's kelp stalks, memoised per zone table, from ONE Random.new(Params.Seed) in a
-- fixed call order, so the server builder (ZoneBuilder "Kelp") and the spawner (SpawnService near-kelp Glims)
-- see exactly the same stalks. Only zones with Archetype "Kelp" have stalks.
--
-- Order: a) hedges (seeded random walks, the maze walls), b) clumps (uniform in a disc), c) singles (uniform),
-- until Params.Stalks. Every stalk lies in the zone's first area inset by EdgeInset; a candidate closer than
-- MinGap to an accepted stalk is retried up to PlaceAttempts times, then dropped (the count may end lower).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ZonesData = require(Shared:WaitForChild("Data"):WaitForChild("Zones"))

type Zone = ZonesData.Zone

export type Stalk = {
	X: number,
	Z: number,
	Shape: string,
	Scale: number,
	SizeMult: Vector3, -- multiplier on the mesh's X, Y, Z (proportions)
	Yaw: number, -- radians
	Lean: number, -- radians, tipped about the foot
	LeanYaw: number, -- radians, direction of the lean
	Tinted: boolean, -- built untextured in Tint
	Tint: Color3?,
	Detail: boolean, -- hidden on low graphics (never a hedge stalk)
}

type ShapeEntry = { Name: string, Weight: number }

local K = Config.World.Kelp
local KELP = "Kelp"
local TWO_PI = 2 * math.pi
local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)

local KelpLayout = {}

local cache: { [Zone]: { Stalk } } = {}

local function count(value: any): number
	return if type(value) == "number" and value > 0 then math.floor(value) else 0
end

-- Inclusive integer { Min, Max } from Params; (0, 0) when missing or invalid.
local function intRange(value: any): (number, number)
	if type(value) ~= "table" or type(value.Min) ~= "number" or type(value.Max) ~= "number" then
		return 0, 0
	end
	local lo = math.max(math.floor(math.min(value.Min, value.Max)), 0)
	local hi = math.max(math.floor(math.max(value.Min, value.Max)), 0)
	return lo, hi
end

-- Shapes with a positive weight, sorted by name so the pick never depends on table iteration order.
local function shapeList(weights: any): ({ ShapeEntry }, number)
	local source: { [string]: number } = if type(weights) == "table" then weights else K.ShapeWeights
	local list: { ShapeEntry } = {}
	local total = 0
	for name, weight in source do
		if type(name) == "string" and K.Shapes[name] ~= nil and type(weight) == "number" and weight > 0 then
			table.insert(list, { Name = name, Weight = weight })
			total += weight
		end
	end
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)
	return list, total
end

local function palette(params: { [string]: any }): { Color3 }
	local colors: { Color3 } = {}
	if typeof(params.Color) == "Color3" then
		table.insert(colors, params.Color)
	end
	if typeof(params.Color2) == "Color3" then
		table.insert(colors, params.Color2)
	end
	return if #colors > 0 then colors else K.Palette
end

local function generate(zone: Zone, out: { Stalk })
	local area = zone.Areas[1]
	if not area then
		return
	end
	local params = zone.Params :: { [string]: any }
	local total = count(params.Stalks)
	local inset = K.EdgeInset
	local minX, maxX = area.MinX + inset, area.MaxX - inset
	local minZ, maxZ = area.MinZ + inset, area.MaxZ - inset
	if total == 0 or minX > maxX or minZ > maxZ then
		return
	end
	local rng = Random.new(if type(params.Seed) == "number" then params.Seed else 0)
	local shapes, weightTotal = shapeList(params.ShapeWeights)
	if #shapes == 0 then
		shapes, weightTotal = shapeList(nil)
	end
	local colors = palette(params)
	local gap2 = K.MinGap * K.MinGap
	local maxLean = math.rad(K.LeanMaxDeg)

	local function inside(x: number, z: number): boolean
		return x >= minX and x <= maxX and z >= minZ and z <= maxZ
	end

	local function free(x: number, z: number): boolean
		for _, s in out do
			local dx, dz = s.X - x, s.Z - z
			if dx * dx + dz * dz < gap2 then
				return false
			end
		end
		return true
	end

	local function full(): boolean
		return #out >= total
	end

	local function uniform(): (number, number)
		return rng:NextNumber(minX, maxX), rng:NextNumber(minZ, maxZ)
	end

	local function pickShape(): string
		local u = rng:NextNumber(0, weightTotal)
		for _, entry in shapes do
			u -= entry.Weight
			if u <= 0 then
				return entry.Name
			end
		end
		return shapes[#shapes].Name
	end

	-- Per-stalk rng calls in a fixed order (every value drawn every time, whatever the outcome).
	local function add(x: number, z: number, hedge: boolean)
		local shape = pickShape()
		local scale = rng:NextNumber(K.Scale.Min, K.Scale.Max)
		local yaw = rng:NextNumber(0, TWO_PI)
		local lean = rng:NextNumber(0, maxLean)
		local leanYaw = rng:NextNumber(0, TWO_PI)
		local tinted = rng:NextNumber() < K.TintShare
		local base = colors[rng:NextInteger(1, #colors)]
		local jitter = rng:NextNumber(-K.TintJitter, K.TintJitter)
		local tint = if jitter >= 0 then base:Lerp(WHITE, jitter) else base:Lerp(BLACK, -jitter)
		local detail = rng:NextNumber() < K.DetailShare
		table.insert(
			out,
			table.freeze({
				X = x,
				Z = z,
				Shape = shape,
				Scale = scale,
				SizeMult = K.Shapes[shape],
				Yaw = yaw,
				Lean = lean,
				LeanYaw = leanYaw,
				Tinted = tinted,
				Tint = if tinted then tint else nil,
				-- Hedges are the maze walls: they stay on low graphics.
				Detail = detail and not hedge,
			})
		)
	end

	-- First try plus up to PlaceAttempts retries; returns the last candidate either way.
	local function place(candidate: () -> (number, number), hedge: boolean): (boolean, number, number)
		local x, z = 0, 0
		for _ = 0, K.PlaceAttempts do
			x, z = candidate()
			if inside(x, z) and free(x, z) then
				add(x, z, hedge)
				return true, x, z
			end
		end
		return false, x, z
	end

	-- a) Hedges: random walks of HedgeLength stalks, HedgeStep apart, heading += uniform(-HedgeTurn, HedgeTurn).
	-- A step leaving the inset area turns by pi and is tried once more, else the hedge ends. A step too close to
	-- another stalk is retried with a new turn; when every retry fails the walker still advances (no stalk there).
	local hedgeMin, hedgeMax = intRange(params.HedgeLength)
	for _ = 1, count(params.Hedges) do
		if full() then
			break
		end
		local _, x, z = place(uniform, true)
		local heading = rng:NextNumber(0, TWO_PI)
		local length = rng:NextInteger(hedgeMin, hedgeMax)
		for _ = 2, length do
			if full() then
				break
			end
			local ended = false
			local nx, nz, nh = x, z, heading
			for _ = 0, K.PlaceAttempts do
				nh = heading + rng:NextNumber(-K.HedgeTurn, K.HedgeTurn)
				nx, nz = x + math.cos(nh) * K.HedgeStep, z + math.sin(nh) * K.HedgeStep
				if not inside(nx, nz) then
					nh += math.pi
					nx, nz = x + math.cos(nh) * K.HedgeStep, z + math.sin(nh) * K.HedgeStep
					if not inside(nx, nz) then
						ended = true
						break
					end
				end
				if free(nx, nz) then
					add(nx, nz, true)
					break
				end
			end
			if ended then
				break
			end
			x, z, heading = nx, nz, nh
		end
	end

	-- b) Clumps: ClumpSize stalks uniform in a disc of ClumpRadius around a uniform centre.
	local clumpMin, clumpMax = intRange(params.ClumpSize)
	for _ = 1, count(params.Clumps) do
		if full() then
			break
		end
		local cx, cz = uniform()
		local size = rng:NextInteger(clumpMin, clumpMax)
		local function inDisc(): (number, number)
			local r = K.ClumpRadius * math.sqrt(rng:NextNumber())
			local a = rng:NextNumber(0, TWO_PI)
			return cx + math.cos(a) * r, cz + math.sin(a) * r
		end
		for _ = 1, size do
			if full() then
				break
			end
			place(inDisc, false)
		end
	end

	-- c) Singles: one placement (with retries) per missing stalk, so a crowded area cannot loop forever.
	for _ = #out + 1, total do
		place(uniform, false)
	end
end

-- The zone's stalks (memoised per zone table; {} for zones whose Archetype is not "Kelp"). Do not mutate.
function KelpLayout.forZone(zone: Zone): { Stalk }
	local cached = cache[zone]
	if cached then
		return cached
	end
	local out: { Stalk } = {}
	if zone.Archetype == KELP then
		generate(zone, out)
	end
	table.freeze(out)
	cache[zone] = out
	return out
end

return KelpLayout
