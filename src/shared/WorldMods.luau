--!strict
-- Merged world multipliers (GDD 3.2): weekday theme * season row * Glow Hour.
-- Every system reads this instead of knowing about events.
local Shared = script.Parent
local Config = require(Shared:WaitForChild("Config"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local Schedule = require(Shared:WaitForChild("Data"):WaitForChild("Schedule"))

export type WorldModsTable = {
	Xp: number,
	Pearls: number,
	Lighthouse: number,
	RarityWeight: { [string]: number },
	ArchetypeWeight: { [string]: number },
	VariantChance: { [string]: number },
}

local GLOW_ATTRIBUTE = "GlowUntil"

local WorldMods = {}

local function mergeMap(into: { [string]: number }, from: { [string]: number }?)
	if from == nil then
		return
	end
	for key, mult in from do
		into[key] = (into[key] or 1) * mult
	end
end

local function apply(mods: WorldModsTable, source: Schedule.Mods?)
	if source == nil then
		return
	end
	mods.Xp *= source.Xp or 1
	mods.Pearls *= source.Pearls or 1
	mods.Lighthouse *= source.Lighthouse or 1
	mergeMap(mods.RarityWeight, source.RarityWeight)
	mergeMap(mods.ArchetypeWeight, source.ArchetypeWeight)
	mergeMap(mods.VariantChance, source.VariantChance)
end

function WorldMods.glowActive(now: number?): boolean
	local n = if now ~= nil then now else WorldClock.now()
	local glowUntil = workspace:GetAttribute(GLOW_ATTRIBUTE)
	return typeof(glowUntil) == "number" and glowUntil > n
end

function WorldMods.get(now: number?): WorldModsTable
	local n = if now ~= nil then now else WorldClock.now()
	local mods: WorldModsTable = {
		Xp = 1,
		Pearls = 1,
		Lighthouse = 1,
		RarityWeight = {},
		ArchetypeWeight = {},
		VariantChance = {},
	}

	local weekdayRow = Config.Weekdays[WorldClock.weekday(n) + 1]
	if weekdayRow then
		apply(mods, weekdayRow.Mods)
	end

	local season = WorldClock.season(n)
	if season.Row then
		apply(mods, season.Row.Mods)
	end

	-- Glow Hour only touches Xp and Pearls, never odds.
	if WorldMods.glowActive(n) then
		mods.Xp *= Config.Glow.XpMult
		mods.Pearls *= Config.Glow.PearlMult
	end

	return mods
end

function WorldMods.weight(mods: WorldModsTable, rarity: string, archetype: string): number
	return (mods.RarityWeight[rarity] or 1) * (mods.ArchetypeWeight[archetype] or 1)
end

function WorldMods.variantChance(mods: WorldModsTable, variantId: string): number
	return mods.VariantChance[variantId] or 1
end

return WorldMods
