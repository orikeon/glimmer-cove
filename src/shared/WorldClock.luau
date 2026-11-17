--!strict
-- Pure world clock (GDD 3.1). Every function takes an optional `now` (Unix seconds)
-- and defaults to the shared server time, so all servers and clients agree.
local Config = require(script.Parent:WaitForChild("Config"))
local Schedule = require(script.Parent:WaitForChild("Data"):WaitForChild("Schedule"))

-- Calendar constants (not tuning): seconds per UTC day, days per week, hours on a clock face,
-- and the weekday offset of the Unix epoch (1970-01-01 was a Thursday, Monday = 0 -> +3).
local SECONDS_PER_DAY = 86400
local DAYS_PER_WEEK = 7
local HOURS_PER_DAY = 24
local EPOCH_WEEKDAY_OFFSET = 3

export type TidePhase = "Low" | "Rising" | "High" | "Falling"
export type TideGroup = "Low" | "High"

export type TideState = {
	Phase: TidePhase,
	Group: TideGroup,
	Cycle: number,
	Spring: boolean,
	EndsAt: number,
	Progress: number,
	Level: number,
	NextSpringAt: number,
}

export type SeasonState = {
	Number: number,
	Row: Schedule.Season,
	EndsAt: number,
}

local WorldClock = {}

function WorldClock.now(): number
	return workspace:GetServerTimeNow()
end

local function resolve(now: number?): number
	return if now ~= nil then now else WorldClock.now()
end

-- Trapezoid-velocity ease (T77): accelerates over the first Config.Tide.Curve.EaseFrac of x, runs at constant
-- speed, decelerates over the last EaseFrac. Clamped, monotonic, C1, ease(0) = 0, ease(1) = 1; linear when
-- EaseFrac is 0. Replaces the old S-curve, so the level still starts and stops softly at High / Low.
function WorldClock.ease(x: number): number
	local c = math.clamp(x, 0, 1)
	local f = math.clamp(Config.Tide.Curve.EaseFrac, 0, 1 / 2)
	if f <= 0 then
		return c
	end
	local v = 1 / (1 - f) -- peak speed, so the area under the trapezoid is 1
	if c < f then
		return v * c * c / (2 * f)
	elseif c > 1 - f then
		local r = 1 - c
		return 1 - v * r * r / (2 * f)
	end
	return v * (c - f / 2)
end

-- Height weight (T77): 1 inside the plateau band, OutsideWeight more than Blend studs outside it, linear between.
local function bandWeight(y: number): number
	local C = Config.Tide.Curve
	local outside = math.max(C.BandBottom - y, y - C.BandTop, 0)
	if outside <= 0 then
		return 1
	end
	local t = if C.Blend > 0 then math.min(outside / C.Blend, 1) else 1
	return 1 + (C.OutsideWeight - 1) * t
end

type LevelTable = { Heights: { number }, Weights: { number } }

-- Memoised cumulative-weight tables per (from, to) level pair (only the normal and Spring pairs exist).
local levelTables: { [string]: LevelTable } = {}

-- Cumulative weight W over Samples equal height steps from `from` to `to`, normalised to 0..1. Falls back to
-- equal weights when every step weighs 0 (OutsideWeight 0 and the whole range outside the band).
local function levelTable(from: number, to: number): LevelTable
	local key = string.format("%.17g|%.17g", from, to)
	local cached = levelTables[key]
	if cached then
		return cached
	end
	local steps = math.max(1, math.floor(Config.Tide.Curve.Samples))
	local heights: { number } = table.create(steps + 1)
	local weights: { number } = table.create(steps + 1)
	local stepSize = math.abs(to - from) / steps
	local total = 0
	heights[1], weights[1] = from, 0
	for i = 1, steps do
		local lo = from + (to - from) * (i - 1) / steps
		local hi = from + (to - from) * i / steps
		total += bandWeight((lo + hi) / 2) * stepSize
		heights[i + 1], weights[i + 1] = hi, total
	end
	for i = 1, steps + 1 do
		weights[i] = if total > 0 then weights[i] / total else (i - 1) / steps
	end
	heights[steps + 1], weights[steps + 1] = to, 1
	local built: LevelTable = { Heights = heights, Weights = weights }
	levelTables[key] = built
	return built
end

-- Water level of a Rising / Falling phase (T77) at time progress 0..1: the height where the normalised
-- cumulative band weight equals ease(progress), linear between table samples. Exactly `from` at 0 and `to`
-- at 1, monotonic and continuous; the level crosses the plateau band slower and the rest faster.
function WorldClock.tideLevel(from: number, to: number, progress: number): number
	if progress <= 0 or from == to then
		return from
	elseif progress >= 1 then
		return to
	end
	local tbl = levelTable(from, to)
	local heights, weights = tbl.Heights, tbl.Weights
	local e = WorldClock.ease(progress)
	-- Last index whose cumulative weight is <= e (binary search; weights are non-decreasing, weights[1] = 0).
	local lo, hi = 1, #weights
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if weights[mid] <= e then
			lo = mid
		else
			hi = mid
		end
	end
	local w0, w1 = weights[lo], weights[hi]
	if w1 <= w0 then
		return heights[lo]
	end
	return heights[lo] + (heights[hi] - heights[lo]) * (e - w0) / (w1 - w0)
end

-- Whether tide cycle `cycle` (floor(now / Config.Tide.Cycle)) ends in a Spring low.
function WorldClock.isSpringCycle(cycle: number): boolean
	return cycle % Config.Tide.SpringEvery == 0
end

local isSpringCycle = WorldClock.isSpringCycle

local function lowLevel(cycle: number): number
	return if isSpringCycle(cycle) then Config.Tide.LevelSpring else Config.Tide.LevelLow
end

-- Phase boundaries in seconds from a cycle's start: Rising start, High start, Falling start, Falling end.
function WorldClock.phaseOffsets(): (number, number, number, number)
	local T = Config.Tide
	local riseStart = T.LowDur
	local highStart = riseStart + T.RiseDur
	local fallStart = highStart + T.HighDur
	return riseStart, highStart, fallStart, fallStart + T.FallDur
end

-- The whole tide state at `n` as multiple returns (no table): Phase, Cycle, Spring, EndsAt, Progress, Level,
-- NextSpringAt. Group is derived from Phase by the callers below.
local function compute(n: number): (TidePhase, number, boolean, number, number, number, number)
	local T = Config.Tide
	local cycle = math.floor(n / T.Cycle)
	local cycleStart = cycle * T.Cycle
	local t = n - cycleStart

	local riseStart, highStart, fallStart, fallEnd = WorldClock.phaseOffsets()

	local phase: TidePhase
	local phaseStart: number
	local phaseEnd: number
	local level: number

	if t < riseStart then
		phase, phaseStart, phaseEnd = "Low", 0, riseStart
	elseif t < highStart then
		phase, phaseStart, phaseEnd = "Rising", riseStart, highStart
	elseif t < fallStart then
		phase, phaseStart, phaseEnd = "High", highStart, fallStart
	else
		phase, phaseStart, phaseEnd = "Falling", fallStart, fallEnd
	end

	local span = phaseEnd - phaseStart
	local progress = if span > 0 then math.clamp((t - phaseStart) / span, 0, 1) else 0

	if phase == "Low" then
		level = lowLevel(cycle)
	elseif phase == "High" then
		level = T.LevelHigh
	elseif phase == "Rising" then
		level = WorldClock.tideLevel(lowLevel(cycle), T.LevelHigh, progress)
	else
		level = WorldClock.tideLevel(T.LevelHigh, lowLevel(cycle + 1), progress)
	end

	local spring = isSpringCycle(cycle)
	local nextSpringAt: number
	if spring and phase == "Low" then
		nextSpringAt = cycleStart
	else
		local nextCycle = cycle + (T.SpringEvery - cycle % T.SpringEvery)
		nextSpringAt = nextCycle * T.Cycle
	end

	return phase, cycle, spring, cycleStart + phaseEnd, progress, level, nextSpringAt
end

function WorldClock.tide(now: number?): TideState
	local phase, cycle, spring, endsAt, progress, level, nextSpringAt = compute(resolve(now))
	return {
		Phase = phase,
		Group = if phase == "Low" then "Low" else "High",
		Cycle = cycle,
		Spring = spring,
		EndsAt = endsAt,
		Progress = progress,
		Level = level,
		NextSpringAt = nextSpringAt,
	}
end

-- Same as WorldClock.tide, but overwrites every field of `out` instead of allocating (per-frame callers).
function WorldClock.tideInto(out: TideState, now: number?): TideState
	local phase, cycle, spring, endsAt, progress, level, nextSpringAt = compute(resolve(now))
	out.Phase = phase
	out.Group = if phase == "Low" then "Low" else "High"
	out.Cycle = cycle
	out.Spring = spring
	out.EndsAt = endsAt
	out.Progress = progress
	out.Level = level
	out.NextSpringAt = nextSpringAt
	return out
end

function WorldClock.springActive(now: number?): boolean
	local tide = WorldClock.tide(now)
	return tide.Spring and tide.Phase == "Low"
end

function WorldClock.isNight(now: number?): boolean
	local D = Config.Day
	return resolve(now) % D.Cycle >= D.DayDur
end

function WorldClock.clockTime(now: number?): number
	local D = Config.Day
	local d = resolve(now) % D.Cycle
	local daySpan = D.ClockEnd - D.ClockStart
	if d < D.DayDur then
		return D.ClockStart + (d / D.DayDur) * daySpan
	end
	local nightSpan = HOURS_PER_DAY - daySpan
	local nightDur = D.Cycle - D.DayDur
	local hours = D.ClockEnd + ((d - D.DayDur) / nightDur) * nightSpan
	return hours % HOURS_PER_DAY
end

function WorldClock.dayIndex(now: number?): number
	return math.floor(resolve(now) / SECONDS_PER_DAY)
end

function WorldClock.weekday(now: number?): number
	return (WorldClock.dayIndex(now) + EPOCH_WEEKDAY_OFFSET) % DAYS_PER_WEEK
end

function WorldClock.weekIndex(now: number?): number
	return math.floor((WorldClock.dayIndex(now) + EPOCH_WEEKDAY_OFFSET) / DAYS_PER_WEEK)
end

function WorldClock.dayEndsAt(now: number?): number
	return (WorldClock.dayIndex(now) + 1) * SECONDS_PER_DAY
end

function WorldClock.season(now: number?): SeasonState
	local S = Config.Season
	local n = resolve(now)
	local number = math.floor((n - S.Epoch) / S.Length)
	local seasons = Config.Seasons
	return {
		Number = number,
		Row = seasons[(number % #seasons) + 1],
		EndsAt = S.Epoch + (number + 1) * S.Length,
	}
end

return WorldClock
