--!strict
-- Decor prices and gates (GDD 5.7, T113). Pure functions shared by DecorService (BuyDecor) and the CovePanel decor
-- Inventory, so both always agree on the next piece's price, the row's level and its tier. T118: dye prices, palette
-- gates and the forbidden colour pairs (Config.Dye) live here for the same reason.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local RULES = Config.DecorRules

local DecorPrice = {}

-- Price of the next piece of `row` when the player already owns `owned` pieces: (price, isPearls).
-- Pearl rows: floor(Pearls * CopyGrowth ^ owned + PriceRound) (flat for RULES.NoCurveTiers, T114). Star Shell
-- rows: flat Shells. Reward-only: nil.
function DecorPrice.nextPrice(row: { [string]: any }, owned: number): (number?, boolean)
	local pearls = row.Pearls
	if type(pearls) == "number" then
		local n = if owned == owned then math.max(0, math.floor(owned)) else 0
		if RULES.NoCurveTiers[DecorPrice.tierOf(row)] then
			n = 0
		end
		return math.floor(pearls * RULES.CopyGrowth ^ n + RULES.PriceRound), true
	end
	local shells = row.Shells
	if type(shells) == "number" then
		return shells, false
	end
	return nil, false
end

-- Player level needed to buy a piece of `row`.
function DecorPrice.levelOf(row: { [string]: any }): number
	local level = row.Level
	return if type(level) == "number" then level else RULES.DefaultLevel
end

-- Tier name of `row` ("Starter" | "Fine" | "Grand" | "Wonder").
function DecorPrice.tierOf(row: { [string]: any }): string
	local tier = row.Tier
	return if type(tier) == "string" then tier else RULES.DefaultTier
end

-- Most pieces of `row` one player can own (T114): the row's MaxPieces, never above RULES.MaxPieces.
function DecorPrice.maxPiecesOf(row: { [string]: any }): number
	local cap = row.MaxPieces
	if type(cap) == "number" and cap == cap then
		return math.clamp(math.floor(cap), 1, RULES.MaxPieces)
	end
	return RULES.MaxPieces
end

-- Wonder rows (T114): one placed per cove, only on RULES.WonderSpots.
function DecorPrice.isWonder(row: { [string]: any }): boolean
	return DecorPrice.tierOf(row) == RULES.WonderTier
end

-- True when anchor `slot` has room for a Wonder.
function DecorPrice.isWonderSpot(slot: number): boolean
	return table.find(RULES.WonderSpots, slot) ~= nil
end

-- Dyes (T118) ---------------------------------------------------------------------------------------

export type Dye = { c1: number?, c2: number? }

local DYE = Config.Dye
local PALETTE = DYE.Palette

-- Reward-only rows (no Pearls, no Shells): their Color / Color2 pairs stay distinctive.
local forbiddenPairs: { [string]: boolean } = {}

local function pairKey(main: Color3, accent: Color3): string
	return main:ToHex() .. "/" .. accent:ToHex()
end

for _, row in Config.Decor do
	if type(row.Pearls) ~= "number" and type(row.Shells) ~= "number"
		and typeof(row.Color) == "Color3" and typeof(row.Color2) == "Color3" then
		forbiddenPairs[pairKey(row.Color, row.Color2)] = true
	end
end

-- True when `index` is a palette index (1..#Palette).
function DecorPrice.validDye(index: any): boolean
	return type(index) == "number" and index % 1 == 0 and index >= 1 and index <= #PALETTE
end

-- Tide Rank a palette colour needs (0 = none).
function DecorPrice.dyeRank(index: number): number
	local entry = PALETTE[index]
	local rank = if entry then entry.Rank else nil
	return if type(rank) == "number" then rank else 0
end

-- Pearls one dye change of `row` to palette `index` costs, or nil for a bad index.
function DecorPrice.dyePrice(row: { [string]: any }, index: number): number?
	if not DecorPrice.validDye(index) then
		return nil
	end
	local base = if type(row.Pearls) == "number" then row.Pearls else DYE.NoPearlBase
	local price = math.max(DYE.MinPrice, math.floor(base * DYE.PriceFrac))
	if DecorPrice.dyeRank(index) > 0 then
		price *= DYE.RareMult
	end
	return price
end

-- Main and accent colours of `row` with `dye` applied (nil / bad channels keep the row colour, nil if not Color3).
function DecorPrice.dyedColors(row: { [string]: any }, dye: Dye?): (Color3?, Color3?)
	local main: Color3? = if typeof(row.Color) == "Color3" then row.Color else nil
	local accent: Color3? = if typeof(row.Color2) == "Color3" then row.Color2 else nil
	if dye then
		if DecorPrice.validDye(dye.c1) then
			main = PALETTE[dye.c1 :: number].Color
		end
		if DecorPrice.validDye(dye.c2) then
			accent = PALETTE[dye.c2 :: number].Color
		end
	end
	return main, accent
end

-- True when `dye` would give a pearl / Star Shell `row` exactly the colour pair of a reward-only row. A row's own
-- original pair is always allowed (some buyable rows already share a pair with a reward row).
function DecorPrice.dyeForbidden(row: { [string]: any }, dye: Dye?): boolean
	if type(row.Pearls) ~= "number" and type(row.Shells) ~= "number" then
		return false
	end
	local main, accent = DecorPrice.dyedColors(row, dye)
	if main == nil or accent == nil then
		return false
	end
	local key = pairKey(main, accent)
	if typeof(row.Color) == "Color3" and typeof(row.Color2) == "Color3" and key == pairKey(row.Color, row.Color2) then
		return false
	end
	return forbiddenPairs[key] == true
end

return DecorPrice
