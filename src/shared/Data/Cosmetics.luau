--!strict
-- Cosmetic rows (GDD 5.6): titles, trails and bubble colours. Price (Star Shells) = buyable in the Style tab;
-- rows without Price are reward-only and show Source. Pure data.
-- Tide Market rows (T121): Pearls = pearl price, no Price (never bought with Star Shells, never sold for Robux);
-- only buyable through BuyMarket on their weekday (Data/Market).

export type Row = {
	Id: string,
	Slot: string,
	Name: string,
	Color: Color3,
	Color2: Color3?,
	Price: number?,
	Pearls: number?,
	Source: string,
}

local MARKET_SOURCE = "Tide Market"

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local function title(id: string, name: string, color: string, source: string): Row
	return { Id = id, Slot = "Title", Name = name, Color = hex(color), Source = source }
end

local function trail(id: string, name: string, color: string, color2: string, price: number?, source: string): Row
	return { Id = id, Slot = "Trail", Name = name, Color = hex(color), Color2 = hex(color2), Price = price, Source = source }
end

local function bubble(id: string, name: string, color: string, price: number?, source: string): Row
	return { Id = id, Slot = "Bubble", Name = name, Color = hex(color), Price = price, Source = source }
end

-- Tide Market row (T121): any slot, pearl price only.
local function market(row: Row, pearls: number): Row
	row.Pearls = pearls
	row.Source = MARKET_SOURCE
	return row
end

local Cosmetics: { Row } = {
	title("title_regular", "Regular", "#FFD86B", "Streak, week 1"),
	title("title_tidewalker", "Tidewalker", "#6FE3E1", "Level 10"),
	title("title_shell_seeker", "Shell Seeker", "#FFB38A", "Set: Low Tide Crew"),
	title("title_night_owl", "Night Owl", "#8C9BFF", "Set: Night Shift"),
	title("title_legend", "Legend of the Cove", "#FFC53D", "Set: Legends"),
	title("title_scooper", "Scooper", "#F4D9A0", "Net Mastery 3"),
	title("title_charmer", "Charmer", "#7ED36F", "Bell Mastery 3"),
	title("title_bubbler", "Bubbler", "#FF9EC4", "Wand Mastery 3"),
	title("title_caretaker", "Caretaker", "#4FD0E0", "Care Mastery 3"),
	title("title_keeper", "Keeper", "#FFD86B", "Keeper pass"),
	title("title_supporter", "Supporter", "#FF8FA3", "Sparkle Trails pass"),
	title("title_sunchaser", "Sunchaser", "#FF9E5E", "Sunset Festival"),
	title("title_festival_star", "Festival Star", "#FFD86B", "Sunset Festival premium"),
	title("title_lamplighter", "Lamplighter", "#7C6BFF", "Lantern Nights"),
	title("title_night_guide", "Night Guide", "#FFE9A8", "Lantern Nights premium"),
	title("title_carnival", "Carnival Captain", "#FF8FA3", "Coral Carnival"),
	title("title_carnival_star", "Parade Star", "#5CFFF0", "Coral Carnival premium"),
	title("title_moonwatcher", "Moonwatcher", "#BFD9FF", "Pearl Moon"),
	title("title_pearl_guardian", "Pearl Guardian", "#FFF4F8", "Pearl Moon premium"),
	title("title_fairgoer", "Fairgoer", "#2FB8A6", "Tide Fair"),
	title("title_ringmaster", "Ringmaster", "#FFE45C", "Tide Fair premium"),
	title("title_harvester", "Harvester", "#FFC53D", "Star Harvest"),
	title("title_star_gatherer", "Star Gatherer", "#C77DFF", "Star Harvest premium"),
	title("title_tide_master", "Tide Master", "#3EC6D8", "Tide Rank 15"),
	title("title_tide_legend", "Tide Legend", "#FFD86B", "Tide Rank 25"),
	title("title_lightkeeper", "Lightkeeper", "#FFE9A8", "Donate 500 lighthouse points"),
	title("title_curator", "Curator", "#C9CFD6", "10 Glim statues"),
	title("title_grand_curator", "Grand Curator", "#F4F1EC", "25 Glim statues"),
	title("title_museum", "Museum Keeper", "#FFC53D", "50 Glim statues"),

	trail("trail_sea", "Sea Breeze", "#3EC6D8", "#FFFFFF", 40, ""),
	trail("trail_coral", "Coral Ribbon", "#FF8FA3", "#FFB067", 40, ""),
	trail("trail_foam", "Sea Foam", "#FFFFFF", "#BFEFFF", nil, "Set: Floaters"),
	trail("trail_pearl", "Pearl Shine", "#FFF4F8", "#FF9EC4", nil, "Set: Pearly Five"),
	trail("trail_net", "Sandy Steps", "#F4D9A0", "#FFB38A", nil, "Net Mastery 5"),
	trail("trail_bell", "Kelp Whisper", "#7ED36F", "#2B7A55", nil, "Bell Mastery 5"),
	trail("trail_wand", "Bubble Stream", "#FF9EC4", "#8CCBFF", nil, "Wand Mastery 5"),
	trail("trail_care", "Pool Ripple", "#4FD0E0", "#FFFFFF", nil, "Care Mastery 5"),
	trail("trail_sparkle_pink", "Pink Sparkle", "#FF7BD5", "#FFFFFF", nil, "Sparkle Trails pass"),
	trail("trail_sparkle_blue", "Blue Sparkle", "#5CB8FF", "#FFFFFF", nil, "Sparkle Trails pass"),
	trail("trail_sparkle_gold", "Gold Sparkle", "#FFC53D", "#FFF1A8", nil, "Sparkle Trails pass"),
	trail("trail_sunset", "Sunset Glow", "#FF9E5E", "#FFD86B", nil, "Sunset Festival"),
	trail("trail_sunset_gold", "Golden Hour", "#FFC53D", "#FF9E5E", nil, "Sunset Festival premium"),
	trail("trail_lantern", "Lantern Light", "#7C6BFF", "#FFE9A8", nil, "Lantern Nights"),
	trail("trail_lantern_gold", "Midnight Gold", "#FFE9A8", "#7C6BFF", nil, "Lantern Nights premium"),
	trail("trail_carnival", "Carnival Ribbon", "#FF8FA3", "#5CFFF0", nil, "Coral Carnival"),
	trail("trail_carnival_gold", "Carnival Gold", "#FFC53D", "#FF8FA3", nil, "Coral Carnival premium"),
	trail("trail_moonpearl", "Moonpearl Glow", "#BFD9FF", "#FFF4F8", nil, "Pearl Moon"),
	trail("trail_moonpearl_gold", "Moonpearl Gold", "#FFC53D", "#BFD9FF", nil, "Pearl Moon premium"),
	trail("trail_fair", "Fair Streamer", "#2FB8A6", "#FFE45C", nil, "Tide Fair"),
	trail("trail_fair_gold", "Fair Gold", "#FFC53D", "#2FB8A6", nil, "Tide Fair premium"),
	trail("trail_harvest", "Harvest Light", "#FFC53D", "#C77DFF", nil, "Star Harvest"),
	trail("trail_harvest_gold", "Harvest Gold", "#FFF1A8", "#FFC53D", nil, "Star Harvest premium"),
	trail("trail_tide", "Tide Current", "#1F8FB8", "#9BF0FF", nil, "Tide Rank 5"),
	trail("trail_tide_gold", "Golden Tide", "#FFD86B", "#1F8FB8", nil, "Tide Rank 20"),

	bubble("bubble_mint", "Mint", "#9BFFD0", 30, ""),
	bubble("bubble_rose", "Rose", "#FF9EC4", 30, ""),
	bubble("bubble_gold", "Gold", "#FFC53D", nil, "Set: Spring Tide Treasures"),
	bubble("bubble_moon", "Moon", "#BFD9FF", nil, "Set: Moonlit Five"),
	bubble("bubble_sunset", "Sunset", "#FF9E5E", nil, "Sunset Festival premium"),
	bubble("bubble_lantern", "Lantern", "#7C6BFF", nil, "Lantern Nights premium"),
	bubble("bubble_carnival", "Carnival", "#FF8FA3", nil, "Coral Carnival premium"),
	bubble("bubble_moonpearl", "Moonpearl", "#BFD9FF", nil, "Pearl Moon premium"),
	bubble("bubble_fair", "Fairground", "#2FB8A6", nil, "Tide Fair premium"),
	bubble("bubble_harvest", "Harvest", "#FFC53D", nil, "Star Harvest premium"),
	bubble("bubble_tide", "Tide", "#2AA7D6", nil, "Tide Rank 10"),
	bubble("bubble_premium","Premium", "#E8F6FF", nil, "Roblox Premium"),

	-- Tide Market (T121): pearls only, on their weekdays (Data/Market).
	market(trail("trail_market_lagoon", "Lagoon Glass", "#3EC6D8", "#9FF0D0", nil, ""), 15000),
	market(trail("trail_market_tidefoam", "Tidefoam Lace", "#E8FBFF", "#2FB8A6", nil, ""), 25000),
	market(trail("trail_market_ember", "Ember Current", "#FF6B5E", "#FFC53D", nil, ""), 40000),
	market(trail("trail_market_aurora", "Aurora Ribbon", "#7CFFCB", "#C77DFF", nil, ""), 60000),
	market(trail("trail_market_dusk", "Dusk Veil", "#23406B", "#BFA8FF", nil, ""), 80000),
	market(trail("trail_market_opal", "Opal Wake", "#FFF4F8", "#8CCBFF", nil, ""), 150000),
	market(bubble("bubble_market_seaglass", "Sea Glass", "#9FE3F5", nil, ""), 10000),
	market(bubble("bubble_market_coral", "Coral Pop", "#FF7F6B", nil, ""), 20000),
	market(bubble("bubble_market_violet", "Violet", "#A98BFF", nil, ""), 35000),
	market(bubble("bubble_market_opal", "Opal", "#F7EFFF", nil, ""), 100000),
	market(title("title_market_trader", "Tide Trader", "#2FB8A6", ""), 30000),
	market(title("title_market_driftwood", "Driftwood Collector", "#B9814F", ""), 50000),
	market(title("title_market_patron", "Market Patron", "#FFD86B", ""), 100000),
	market(title("title_market_baron", "Pearl Baron", "#F4F1EC", ""), 150000),
}

return Cosmetics
