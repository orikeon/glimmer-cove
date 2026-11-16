--!strict
-- Decor prices and gates (GDD 5.7, T113). Pure functions shared by DecorService (BuyDecor) and the CovePanel decor
-- Inventory, so both always agree on the next piece's price, the row's level and its tier.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local RULES = Config.DecorRules

local DecorPrice = {}

-- Price of the next piece of `row` when the player already owns `owned` pieces: (price, isPearls).
-- Pearl rows: floor(Pearls * CopyGrowth ^ owned + PriceRound). Star Shell rows: flat Shells. Reward-only: nil.
function DecorPrice.nextPrice(row: { [string]: any }, owned: number): (number?, boolean)
	local pearls = row.Pearls
	if type(pearls) == "number" then
		local n = if owned == owned then math.max(0, math.floor(owned)) else 0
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

return DecorPrice
