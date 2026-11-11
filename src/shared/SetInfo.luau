--!strict
-- Pure collection-set progress (GDD 5.5), used by the server (ClaimSet) and the client (Journal view).
-- `glims` is the journal map ["species:variant"] = times caught. Unknown species ids are ignored.
local Shared = script.Parent
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local SetsData = require(Shared:WaitForChild("Data"):WaitForChild("Sets"))

export type SetRow = SetsData.Set

local RULE_VARIANT = "Variant"
local RULE_RARITY = "Rarity"

local SetInfo = {}

-- Distinct known species that pass `accept(speciesRow, variantId)` with at least one catch.
local function distinctSpecies(
	glims: { [string]: number },
	accept: (row: GlimInfo.SpeciesRow, variantId: string) -> boolean
): { [string]: boolean }
	local found: { [string]: boolean } = {}
	if type(glims) ~= "table" then
		return found
	end
	for key, count in glims do
		if type(key) ~= "string" or type(count) ~= "number" or count < 1 then
			continue
		end
		local speciesId, variantId = GlimInfo.split(key)
		local row = GlimInfo.species(speciesId)
		if row and accept(row, variantId) then
			found[speciesId] = true
		end
	end
	return found
end

local function countKeys(map: { [string]: boolean }): number
	local n = 0
	for _ in map do
		n += 1
	end
	return n
end

-- Returns (have, need); `have` is capped at `need`.
function SetInfo.progress(row: SetRow, glims: { [string]: number }): (number, number)
	local members = row.Members
	if members then
		local caught = distinctSpecies(glims, function()
			return true
		end)
		local have = 0
		for _, id in members do
			if caught[id] then
				have += 1
			end
		end
		return math.min(have, #members), #members
	end

	local rule = row.Rule
	if not rule then
		return 0, 0
	end
	local need = rule.Count
	local found: { [string]: boolean }
	if rule.Kind == RULE_VARIANT then
		local variant = rule.Variant
		found = distinctSpecies(glims, function(_sp: GlimInfo.SpeciesRow, variantId: string): boolean
			return variantId == variant
		end)
	elseif rule.Kind == RULE_RARITY then
		local rarity = rule.Rarity
		found = distinctSpecies(glims, function(sp: GlimInfo.SpeciesRow, _variantId: string): boolean
			return sp.Rarity == rarity
		end)
	else
		return 0, need
	end
	return math.min(countKeys(found), need), need
end

function SetInfo.complete(row: SetRow, glims: { [string]: number }): boolean
	local have, need = SetInfo.progress(row, glims)
	return need > 0 and have >= need
end

return SetInfo
