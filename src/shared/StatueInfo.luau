--!strict
-- Glim statues (T116). Pure functions shared by DecorService (CommissionStatue / SetDecor), the CovePanel decor
-- Inventory, CoveVisuals and the Journal, so server and UI always agree on price, slot ids and statue look.
-- A statue key is a glim key "species:variant"; in a decor slot it is stored as Config.Statues.SlotPrefix .. key.
local Shared = script.Parent
local Config = require(Shared:WaitForChild("Config"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))

local S = Config.Statues
local PREFIX: string = S.SlotPrefix
local PREFIX_LEN = #PREFIX

export type Look = { Material: string, Color: Color3 }

-- Variant ids of every season row (Data/Schedule): these use SeasonFactor / SeasonLook.
local seasonVariants: { [string]: boolean } = {}
for _, season in Config.Seasons do
	local v = season.Variant
	if v and type(v.Id) == "string" then
		seasonVariants[v.Id] = true
	end
end

local StatueInfo = {}

function StatueInfo.isSeasonVariant(variantId: string): boolean
	return seasonVariants[variantId] == true and S.VariantFactor[variantId] == nil
end

-- Variant price factor: VariantFactor row, else SeasonFactor for a season variant, else VariantDefault.
function StatueInfo.variantFactor(variantId: string): number
	local own = S.VariantFactor[variantId]
	if type(own) == "number" then
		return own
	end
	if StatueInfo.isSeasonVariant(variantId) then
		return S.SeasonFactor
	end
	return S.VariantDefault
end

-- Commission price of the statue for glim `key`: floor(Base * rarity factor * variant factor); nil for an
-- unknown key or rarity.
function StatueInfo.price(key: string): number?
	if type(key) ~= "string" or not GlimInfo.valid(key) then
		return nil
	end
	local speciesId, variantId = GlimInfo.split(key)
	local sp = GlimInfo.species(speciesId)
	local rarityFactor = if sp then S.RarityFactor[sp.Rarity] else nil
	if type(rarityFactor) ~= "number" then
		return nil
	end
	return math.floor(S.Base * rarityFactor * StatueInfo.variantFactor(variantId))
end

-- Statue material and colour for a variant: Looks row, else SeasonLook, else DefaultLook.
function StatueInfo.look(variantId: string): Look
	local own = S.Looks[variantId]
	if own then
		return own
	end
	if StatueInfo.isSeasonVariant(variantId) then
		return S.SeasonLook
	end
	return S.DefaultLook
end

-- Decor slot value for the statue of `key`.
function StatueInfo.slotId(key: string): string
	return PREFIX .. key
end

function StatueInfo.isSlotId(id: any): boolean
	return type(id) == "string" and string.sub(id, 1, PREFIX_LEN) == PREFIX
end

-- Glim key of a statue slot value, or nil when `id` is not a statue slot or names an unknown glim.
function StatueInfo.keyOf(id: any): string?
	if not StatueInfo.isSlotId(id) then
		return nil
	end
	local key = string.sub(id, PREFIX_LEN + 1)
	if key == "" or not GlimInfo.valid(key) then
		return nil
	end
	return key
end

-- Number of owned statues in a statues map ({ [key] = true }).
function StatueInfo.count(statues: { [any]: any }): number
	local n = 0
	for key, value in statues do
		if type(key) == "string" and value == true then
			n += 1
		end
	end
	return n
end

return StatueInfo
