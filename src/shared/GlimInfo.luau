--!strict
-- Pure Glim lookups and derived numbers (GDD 3.3, 3.5, 3.6, 4.2, 4.3). No Instances, no yields in the functions.
local Shared = script.Parent
local Config = require(Shared:WaitForChild("Config"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local GlimsData = require(Shared:WaitForChild("Data"):WaitForChild("Glims"))

export type SpeciesRow = GlimsData.Species
export type VariantRow = GlimsData.Variant
export type RarityRow = GlimsData.Rarity
export type TraitRow = GlimsData.Trait

local DEFAULT_VARIANT = "normal"
local SEPARATOR = ":"
local MAX_STARS = 5

local GlimInfo = {}

-- Variant lookup: base variants win, then each season row's Variant (same field set: Id, Name, Chance, PearlMult, Look).
local variantMap: { [string]: VariantRow } = {}
for id, row in Config.Glims.Variants do
	variantMap[id] = row
end
for _, season in Config.Seasons do
	local v = season.Variant
	if v and variantMap[v.Id] == nil then
		variantMap[v.Id] = (v :: any) :: VariantRow
	end
end

function GlimInfo.key(speciesId: string, variantId: string): string
	return speciesId .. SEPARATOR .. variantId
end

function GlimInfo.split(key: string): (string, string)
	local at = string.find(key, SEPARATOR, 1, true)
	if at == nil then
		return key, DEFAULT_VARIANT
	end
	local speciesId = string.sub(key, 1, at - 1)
	local variantId = string.sub(key, at + 1)
	if variantId == "" then
		variantId = DEFAULT_VARIANT
	end
	return speciesId, variantId
end

function GlimInfo.species(id: string): SpeciesRow?
	return Config.Glims.ById[id]
end

function GlimInfo.variant(id: string): VariantRow?
	return variantMap[id]
end

function GlimInfo.valid(key: string): boolean
	local speciesId, variantId = GlimInfo.split(key)
	return GlimInfo.species(speciesId) ~= nil and GlimInfo.variant(variantId) ~= nil
end

function GlimInfo.displayName(key: string): string
	local speciesId, variantId = GlimInfo.split(key)
	local sp = GlimInfo.species(speciesId)
	local baseName = if sp then sp.Name else speciesId
	local v = GlimInfo.variant(variantId)
	if variantId == DEFAULT_VARIANT or v == nil or v.Name == "" then
		return baseName
	end
	return v.Name .. " " .. baseName
end

function GlimInfo.rarityRow(speciesId: string): RarityRow?
	local sp = GlimInfo.species(speciesId)
	if sp == nil then
		return nil
	end
	return Config.Glims.Rarity[sp.Rarity]
end

-- Rarity colour of the species; `fallback` when the species (or its rarity row) is unknown.
-- Single implementation shared by NodeVisuals, CovePanel and JournalPanel (T137).
function GlimInfo.rarityColor(speciesId: string, fallback: Color3): Color3
	local rarity = GlimInfo.rarityRow(speciesId)
	return if rarity then rarity.Color else fallback
end

function GlimInfo.stars(count: number): number
	if count < 1 then
		return 0
	end
	local reached = 0
	for _, threshold in Config.Glims.Bond.Thresholds do
		if count >= threshold then
			reached += 1
		end
	end
	return math.min(reached, MAX_STARS)
end

function GlimInfo.trait(speciesId: string): TraitRow?
	local sp = GlimInfo.species(speciesId)
	if sp == nil then
		return nil
	end
	return Config.Glims.Traits[sp.Archetype]
end

-- Pearls per minute for one resident (GDD 3.6), before Derived.PoolMult and WorldMods.Pearls.
function GlimInfo.poolRate(key: string, count: number): number
	if count < 1 then
		return 0
	end
	local speciesId, variantId = GlimInfo.split(key)
	local rarity = GlimInfo.rarityRow(speciesId)
	local v = GlimInfo.variant(variantId)
	if rarity == nil or v == nil then
		return 0
	end
	local t = GlimInfo.trait(speciesId)
	local traitFactor = if t and t.PoolFactor then t.PoolFactor else 1
	local bondFactor = 1 + Config.Glims.Bond.BonusPerStar * (GlimInfo.stars(count) - 1)
	return rarity.Pool * v.PearlMult * traitFactor * bondFactor
end

-- Base release pearls (GDD 3.5), before zone/area/tool multipliers.
function GlimInfo.releasePearls(key: string): number
	local speciesId, variantId = GlimInfo.split(key)
	local rarity = GlimInfo.rarityRow(speciesId)
	local v = GlimInfo.variant(variantId)
	if rarity == nil or v == nil then
		return 0
	end
	return rarity.Release * v.PearlMult
end

function GlimInfo.points(speciesId: string): number
	local rarity = GlimInfo.rarityRow(speciesId)
	return if rarity then rarity.Points else 0
end

-- e.g. "Shell Flats, low tide, night"; parts that are "Any" are left out.
function GlimInfo.hint(speciesId: string): string
	local sp = GlimInfo.species(speciesId)
	if sp == nil then
		return ""
	end
	local parts: { string } = {}
	local zone = ZoneUtil.byId(sp.Zone)
	table.insert(parts, if zone then zone.Name else sp.Zone)
	if sp.Tide ~= "Any" then
		table.insert(parts, string.lower(sp.Tide) .. " tide")
	end
	if sp.Time ~= "Any" then
		table.insert(parts, string.lower(sp.Time))
	end
	return table.concat(parts, ", ")
end

return GlimInfo
