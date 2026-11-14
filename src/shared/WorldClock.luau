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

-- Tide level curve (T75) ------------------------------------------------------------------------

-- Trapezoid-velocity ease: accelerates over the first Curve.EaseFrac, constant speed, decelerates over the
-- last EaseFrac. Clamped, monotonic, C1, ease(0) = 0, ease(1) = 1, slope 0 at both ends; linear when 0.
function WorldClock.ease(x: number): number
	local c = math.clamp(x, 0, 1)
	local f = math.clamp(Config.Tide.Curve.EaseFrac, 0, 1 / 2)
	if f <= 0 then
		return c
	end
	local vmax = 1 / (1 - f)
	if c < f then
		return vmax * c * c / (2 * f)
	elseif c > 1 - f then
		local r = 1 - c
		return 1 - vmax * r * r / (2 * f)
	end
	return vmax * (c - f / 2)
end

-- Time weight of one height: 1 inside the plateau band, OutsideWeight beyond Blend studs outside, linear between.
local function heightWeight(y: number): number
	local C = Config.Tide.Curve
	local outside = math.max(y - C.BandTop, C.BandBottom - y, 0)
	if outside <= 0 then
		return 1
	end
	if C.Blend <= 0 or outside >= C.Blend then
		return C.OutsideWeight
	end
	return 1 + (C.OutsideWeight - 1) * (outside / C.Blend)
end

-- Normalised cumulative weight over Curve.Samples equal height steps from `from` to `to`, memoised per pair.
local weightTables: { [string]: { number } } = {}

local function weightTable(from: number, to: number): { number }
	local key = `{from}:{to}`
	local cached = weightTables[key]
	if cached then
		return cached
	end
	local n = math.max(math.floor(Config.Tide.Curve.Samples), 1)
	local w: { number } = table.create(n + 1, 0)
	local prev = heightWeight(from)
	for i = 1, n do
		local cur = heightWeight(from + (to - from) * i / n)
		w[i + 1] = w[i] + (prev + cur) / 2
		prev = cur
	end
	local total = w[n + 1]
	for i = 1, n + 1 do
		-- All weights 0 (OutsideWeight 0 and the whole phase outside the band): fall back to a linear table.
		w[i] = if total > 0 then w[i] / total else (i - 1) / n
	end
	weightTables[key] = w
	return w
end

-- Water level at `progress` (0..1, time-based) of a phase from level `from` to level `to`: the height where the
-- normalised cumulative weight equals ease(progress). Exactly `from` at 0 and `to` at 1; monotonic, continuous.
function WorldClock.tideLevel(from: number, to: number, progress: number): number
	local e = WorldClock.ease(progress)
	if e <= 0 then
		return from
	elseif e >= 1 then
		return to
	end
	local w = weightTable(from, to)
	local n = #w - 1
	-- First sample index whose cumulative weight reaches e (binary search, w is non-decreasing).
	local lo, hi = 1, n + 1
	while lo < hi do
		local mid = (lo + hi) // 2
		if w[mid] >= e then
			hi = mid
		else
			lo = mid + 1
		end
	end
	local i = math.max(lo - 1, 1)
	local w0, w1 = w[i], w[i + 1]
	local frac = if w1 > w0 then (e - w0) / (w1 - w0) else 1
	return from + (to - from) * (i - 1 + frac) / n
end

local function isSpringCycle(cycle: number): boolean
	return cycle % Config.Tide.SpringEvery == 0
end

local function lowLevel(cycle: number): number
	return if isSpringCycle(cycle) then Config.Tide.LevelSpring else Config.Tide.LevelLow
end

function WorldClock.tide(now: number?): TideState
	local T = Config.Tide
	local n = resolve(now)
	local cycle = math.floor(n / T.Cycle)
	local cycleStart = cycle * T.Cycle
	local t = n - cycleStart

	local riseStart = T.LowDur
	local highStart = riseStart + T.RiseDur
	local fallStart = highStart + T.HighDur
	local fallEnd = fallStart + T.FallDur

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

	return {
		Phase = phase,
		Group = if phase == "Low" then "Low" else "High",
		Cycle = cycle,
		Spring = spring,
		EndsAt = cycleStart + phaseEnd,
		Progress = progress,
		Level = level,
		NextSpringAt = nextSpringAt,
	}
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
