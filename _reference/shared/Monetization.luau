--!strict
-- Monetization ids (shared by server and client). Tuning numbers live in Config.Monetization.
-- An id of 0 means "disabled": the shop still shows the card (Buy button reads "Coming soon", disabled)
-- and MarketplaceService is never called with it.
-- Fill the ids in after creating the gamepass / developer product on the Creator Dashboard.
local Monetization = {
	Passes = { DoubleShards = 2075014930 },
	Products = { TankBoost = 3730181870 },
}

function Monetization.passEnabled(): boolean
	return Monetization.Passes.DoubleShards ~= 0
end

function Monetization.productEnabled(): boolean
	return Monetization.Products.TankBoost ~= 0
end

function Monetization.anyEnabled(): boolean
	return Monetization.passEnabled() or Monetization.productEnabled()
end

return Monetization
