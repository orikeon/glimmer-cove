--!strict
-- Species and variant rolls (GDD 3.3, 4.3). Server only; odds change only through WorldMods.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))
local GlimsData = require(Shared:WaitForChild("Data"):WaitForChild("Glims"))
local ZonesData = require(Shared:WaitForChild("Data"):WaitForChild("Zones"))

export type SpeciesRow = GlimsData.Species
type ZoneRow = ZonesData.Zone
type AreaRow = ZonesData.Area

local SEASON_MARKER = "@season"
local DEFAULT_VARIANT = "normal"
local GLOW_TIER = "Glow"
local GLOW_MIN_ORDER = 3 -- Rare or better (GDD 3.4)
local ANY = "Any"
local NIGHT = "Night"
local DAY = "Day"

local rng = Random.new()

local Roll = {}

local function hasArea(row: SpeciesRow, areaId: string): boolean
	for _, id in row.Areas do
		if id == areaId then
			return true
		end
	end
	return false
end

function Roll.candidates(zone: ZoneRow, area: AreaRow): { SpeciesRow }
	local group = WorldClock.tide().Group
	local timeOfDay = if WorldClock.isNight() then NIGHT else DAY
	local out: { SpeciesRow } = {}
	for _, row in Config.Glims.Species do
		if row.Zone ~= zone.Id or not hasArea(row, area.Id) then
			continue
		end
		if row.Tide ~= ANY and row.Tide ~= group then
			continue
		end
		if row.Time ~= ANY and row.Time ~= timeOfDay then
			continue
		end
		table.insert(out, row)
	end
	return out
end

local function rarityOrder(row: SpeciesRow): number
	local rarity = Config.Glims.Rarity[row.Rarity]
	return if rarity then rarity.Order else 0
end

function Roll.species(zone: ZoneRow, area: AreaRow, tier: string): SpeciesRow?
	local pool = Roll.candidates(zone, area)
	if tier == GLOW_TIER then
		local rare: { SpeciesRow } = {}
		for _, row in pool do
			if rarityOrder(row) >= GLOW_MIN_ORDER then
				table.insert(rare, row)
			end
		end
		if #rare > 0 then
			pool = rare
		end
	end
	if #pool == 0 then
		return nil
	end

	local mods = WorldMods.get()
	local weights: { number } = {}
	local total = 0
	for i, row in pool do
		local rarity = Config.Glims.Rarity[row.Rarity]
		local w = if rarity then rarity.Weight * WorldMods.weight(mods, row.Rarity, row.Archetype) else 0
		w = math.max(0, w)
		weights[i] = w
		total += w
	end
	if total <= 0 then
		-- All weights zeroed by data: fall back to a uniform pick so a node never yields nothing.
		return pool[rng:NextInteger(1, #pool)]
	end

	local pick = rng:NextNumber() * total
	for i, row in pool do
		pick -= weights[i]
		if pick < 0 then
			return row
		end
	end
	return pool[#pool]
end

function Roll.variant(_speciesRow: SpeciesRow): string
	local mods = WorldMods.get()
	local night = WorldClock.isNight()
	for _, entry in Config.Glims.VariantOrder do
		local id: string
		local chance: number?
		local nightOnly = false
		if entry == SEASON_MARKER then
			local row = WorldClock.season().Row
			local v = if row then row.Variant else nil
			if v == nil then
				continue
			end
			id, chance = v.Id, v.Chance
		else
			local v = Config.Glims.Variants[entry]
			if v == nil then
				continue
			end
			id, chance, nightOnly = v.Id, v.Chance, v.Night == true
		end
		if chance == nil or (nightOnly and not night) then
			continue
		end
		if rng:NextNumber() < chance * WorldMods.variantChance(mods, id) then
			return id
		end
	end
	return DEFAULT_VARIANT
end

return Roll
