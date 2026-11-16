--!strict
-- Cove decor rows (GDD 5.7). Archetype names a primitive builder in server/World/DecorBuilder; Color is the
-- main colour, Color2 the accent. Pearls / Shells = buyable price; rows without a price are reward-only and
-- show Source. Tier ("Starter" | "Fine" | "Grand" | "Wonder", default Config.DecorRules.DefaultTier) and Level
-- (player level needed to buy, default Config.DecorRules.DefaultLevel) are optional (T113); read them through
-- shared/DecorPrice. Pearls is the price of the first piece; later pieces follow DecorPrice.nextPrice. MaxPieces
-- (optional, T114) lowers Config.DecorRules.MaxPieces for one row. Pure data.
-- Grand rows (T114) reuse an archetype, built larger with a glow accent; Wonder rows use their own archetypes
-- (Lighthouse, Carousel, Gazebo), one piece each, at most one placed per cove.

export type Row = {
	Id: string,
	Name: string,
	Archetype: string,
	Color: Color3,
	Color2: Color3,
	Pearls: number?,
	Shells: number?,
	Source: string?,
	Tier: string?,
	Level: number?,
	MaxPieces: number?,
}

-- Fine tier pearl decor (T113): needs this player level.
local FINE_TIER = "Fine"
local FINE_LEVEL = 12
-- Grand tier (T114): level per row. Wonder tier: level and piece cap shared by every Wonder.
local GRAND_TIER = "Grand"
local WONDER_TIER = "Wonder"
local WONDER_LEVEL = 20
local WONDER_MAX_PIECES = 1

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local function pearls(id: string, name: string, archetype: string, color: string, color2: string, price: number): Row
	return { Id = id, Name = name, Archetype = archetype, Color = hex(color), Color2 = hex(color2), Pearls = price }
end

local function fine(id: string, name: string, archetype: string, color: string, color2: string, price: number): Row
	local row = pearls(id, name, archetype, color, color2, price)
	row.Tier = FINE_TIER
	row.Level = FINE_LEVEL
	return row
end

local function grand(id: string, name: string, archetype: string, color: string, color2: string, price: number, level: number): Row
	local row = pearls(id, name, archetype, color, color2, price)
	row.Tier = GRAND_TIER
	row.Level = level
	return row
end

local function wonder(id: string, name: string, archetype: string, color: string, color2: string, price: number): Row
	local row = pearls(id, name, archetype, color, color2, price)
	row.Tier = WONDER_TIER
	row.Level = WONDER_LEVEL
	row.MaxPieces = WONDER_MAX_PIECES
	return row
end

-- Tide Market row (T121): a Fine row whose Source names the market.
local MARKET_SOURCE = "Tide Market"
local function market(id: string, name: string, archetype: string, color: string, color2: string, price: number): Row
	local row = fine(id, name, archetype, color, color2, price)
	row.Source = MARKET_SOURCE
	return row
end

local function shells(id: string, name: string, archetype: string, color: string, color2: string, price: number): Row
	return { Id = id, Name = name, Archetype = archetype, Color = hex(color), Color2 = hex(color2), Shells = price }
end

local function reward(id: string, name: string, archetype: string, color: string, color2: string, source: string): Row
	return { Id = id, Name = name, Archetype = archetype, Color = hex(color), Color2 = hex(color2), Source = source }
end

local Decor: { Row } = {
	pearls("lantern_warm", "Warm Lantern", "Lantern", "#B9814F", "#FFD86B", 200),
	pearls("flag_red", "Red Flag", "Flag", "#FFF6E5", "#FF6B5E", 150),
	pearls("flag_teal", "Teal Flag", "Flag", "#FFF6E5", "#2FB8A6", 150),
	pearls("palm_small", "Little Palm", "Palm", "#B9814F", "#5DBB63", 300),
	pearls("bench_drift", "Driftwood Bench", "Bench", "#B9814F", "#8D8478", 250),
	pearls("buoy_stripe", "Striped Buoy", "Buoy", "#FF6B5E", "#FFF6E5", 200),
	pearls("sandcastle", "Sandcastle", "Sandcastle", "#F4D9A0", "#FF6B5E", 500),
	pearls("shell_arch", "Shell Arch", "Arch", "#FFE2C2", "#FFB98A", 1500),
	pearls("fountain_shell", "Shell Fountain", "Fountain", "#FFE2C2", "#4FD0E0", 6000),
	fine("mangrove_bench", "Root Bench", "Bench", "#5E4A32", "#7ED36F", 6000),
	fine("firefly_lantern", "Firefly Lantern", "Lantern", "#5E4A32", "#E8FF6B", 8000),
	fine("root_arch", "Root Arch", "Arch", "#5E4A32", "#7ED36F", 12000),
	fine("moss_buoy", "Moss Buoy", "Buoy", "#6FA37A", "#FFF6E5", 5000),
	-- Grand (T114): Sunset Reef stone / glow and Glass Flats sand / glass palettes (Data/Zones).
	grand("reef_lamp", "Reef Lantern", "Lantern", "#F2A58C", "#FF9E5E", 20000, 16),
	grand("tidepool_bench", "Tidepool Bench", "Bench", "#F2A58C", "#CFE8F2", 25000, 16),
	grand("glass_buoy", "Glass Buoy", "Buoy", "#9FE3F5", "#CFE8F2", 30000, 16),
	grand("coral_palm", "Coral Palm", "Palm", "#F2A58C", "#FF9E5E", 40000, 16),
	grand("reef_arch", "Reef Arch", "Arch", "#F2A58C", "#9FE3F5", 50000, 20),
	grand("grand_fountain", "Grand Fountain", "Fountain", "#CFE8F2", "#9FE3F5", 60000, 20),
	-- Wonder (T114): one per player, one placed per cove, only on roomy spots.
	wonder("wonder_lighthouse", "Mini Lighthouse", "Lighthouse", "#FFF6E5", "#FF6B5E", 150000),
	wonder("wonder_carousel", "Tide Carousel", "Carousel", "#FFF4F8", "#FFD86B", 250000),
	wonder("wonder_gazebo", "Pearl Gazebo", "Gazebo", "#FFF4F8", "#BFD9FF", 400000),
	-- Tide Market (T121): Fine recolours, bought only through BuyMarket on their weekdays (Data/Market); normal
	-- piece rules and the copy curve apply.
	market("market_lantern", "Tide Lantern", "Lantern", "#2E6FD8", "#9FF0D0", 10000),
	market("market_flag", "Market Flag", "Flag", "#FFF6E5", "#2E6FD8", 15000),
	market("market_bench", "Sea Glass Bench", "Bench", "#9FE3F5", "#2FB8A6", 20000),
	market("market_palm", "Twilight Palm", "Palm", "#5E4A32", "#BFA8FF", 30000),
	market("market_arch", "Opal Arch", "Arch", "#FFF4F8", "#8CCBFF", 60000),
	market("market_fountain", "Tide Fountain", "Fountain", "#2E6FD8", "#9FF0D0", 100000),

	shells("arch_coral", "Coral Arch", "Arch", "#FF8FA3", "#FFB067", 60),
	shells("fountain_pearl", "Pearl Fountain", "Fountain", "#FFF4F8", "#8CCBFF", 80),

	reward("lantern_blue", "Night Lantern", "Lantern", "#23406B", "#8CCBFF", "Set: Night Shift"),
	reward("fountain_gold", "Golden Fountain", "Fountain", "#FFC53D", "#FFF1A8", "Set: Legends"),
	reward("golden_lantern", "Golden Lantern", "Lantern", "#FFC53D", "#FFF1A8", "Keeper pass"),
	reward("fest_flag", "Festival Flag", "Flag", "#FFF6E5", "#C77DFF", "Festival Decor pass"),
	reward("fest_lantern", "Festival Lantern", "Lantern", "#C77DFF", "#FF7BD5", "Festival Decor pass"),
	reward("fest_arch", "Festival Arch", "Arch", "#C77DFF", "#FFD86B", "Festival Decor pass"),
	reward("fest_palm", "Festival Palm", "Palm", "#B9814F", "#FF7BD5", "Festival Decor pass"),
	reward("fest_bench", "Festival Bench", "Bench", "#C77DFF", "#FFD86B", "Festival Decor pass"),
	reward("fest_buoy", "Festival Buoy", "Buoy", "#FF7BD5", "#FFF6E5", "Festival Decor pass"),
	reward("sunset_flag", "Sunset Flag", "Flag", "#FFF6E5", "#FF9E5E", "Sunset Festival"),
	reward("sunset_arch", "Sunset Arch", "Arch", "#FF9E5E", "#FFD86B", "Sunset Festival"),
	reward("sunset_lantern", "Sunset Lantern", "Lantern", "#B9814F", "#FF9E5E", "Sunset Festival premium"),
	reward("sunset_palm", "Sunset Palm", "Palm", "#B9814F", "#FF9E5E", "Sunset Festival premium"),
	reward("sunset_fountain", "Sunset Fountain", "Fountain", "#FF9E5E", "#FFD86B", "Sunset Festival premium"),
	reward("lantern_flag", "Lantern Flag", "Flag", "#FFF6E5", "#7C6BFF", "Lantern Nights"),
	reward("lantern_arch", "Lantern Arch", "Arch", "#7C6BFF", "#FFE9A8", "Lantern Nights"),
	reward("lantern_lamp", "Starry Lamp", "Lantern", "#23406B", "#FFE9A8", "Lantern Nights premium"),
	reward("lantern_bench", "Night Bench", "Bench", "#7C6BFF", "#FFE9A8", "Lantern Nights premium"),
	reward("lantern_fountain", "Lantern Fountain", "Fountain", "#7C6BFF", "#FFE9A8", "Lantern Nights premium"),
	reward("carnival_flag", "Carnival Flag", "Flag", "#FFF6E5", "#FF8FA3", "Coral Carnival"),
	reward("carnival_arch", "Carnival Arch", "Arch", "#FF8FA3", "#5CFFF0", "Coral Carnival"),
	reward("carnival_lantern", "Carnival Lantern", "Lantern", "#B9814F", "#5CFFF0", "Coral Carnival premium"),
	reward("carnival_palm", "Carnival Palm", "Palm", "#B9814F", "#FF8FA3", "Coral Carnival premium"),
	reward("carnival_fountain", "Carnival Fountain", "Fountain", "#FF8FA3", "#5CFFF0", "Coral Carnival premium"),
	reward("moon_flag", "Moon Flag", "Flag", "#FFF6E5", "#BFD9FF", "Pearl Moon"),
	reward("moon_arch", "Moon Arch", "Arch", "#BFD9FF", "#FFF4F8", "Pearl Moon"),
	reward("moon_lantern", "Moon Lantern", "Lantern", "#23406B", "#BFD9FF", "Pearl Moon premium"),
	reward("moon_bench", "Moon Bench", "Bench", "#BFD9FF", "#FFF4F8", "Pearl Moon premium"),
	reward("moon_fountain", "Moon Fountain", "Fountain", "#BFD9FF", "#FFF4F8", "Pearl Moon premium"),
	reward("fair_flag", "Fair Flag", "Flag", "#FFF6E5", "#2FB8A6", "Tide Fair"),
	reward("fair_arch", "Fair Arch", "Arch", "#2FB8A6", "#FFE45C", "Tide Fair"),
	reward("fair_lantern", "Fair Lantern", "Lantern", "#B9814F", "#FFE45C", "Tide Fair premium"),
	reward("fair_palm", "Fair Palm", "Palm", "#B9814F", "#2FB8A6", "Tide Fair premium"),
	reward("fair_fountain", "Fair Fountain", "Fountain", "#2FB8A6", "#FFE45C", "Tide Fair premium"),
	reward("harvest_flag", "Harvest Flag", "Flag", "#FFF6E5", "#FFC53D", "Star Harvest"),
	reward("harvest_arch", "Harvest Arch", "Arch", "#FFC53D", "#C77DFF", "Star Harvest"),
	reward("harvest_lantern", "Harvest Lantern", "Lantern", "#B9814F", "#FFC53D", "Star Harvest premium"),
	reward("harvest_bench", "Harvest Bench", "Bench", "#FFC53D", "#C77DFF", "Star Harvest premium"),
	reward("harvest_fountain", "Harvest Fountain", "Fountain", "#FFC53D", "#C77DFF", "Star Harvest premium"),
}

return Decor
