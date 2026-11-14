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

local function smoothstep(x: number): number
	local c = math.clamp(x, 0, 1)
	return c * c * (3 - 2 * c)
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
		local from = lowLevel(cycle)
		level = from + (T.LevelHigh - from) * smoothstep(progress)
	else
		local to = lowLevel(cycle + 1)
		level = T.LevelHigh + (to - T.LevelHigh) * smoothstep(progress)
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
