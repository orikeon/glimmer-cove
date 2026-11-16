--!strict
-- Tide Market weekly schedule (T121). Days[i] = the 4 item refs on sale on UTC weekday i - 1 (Monday = index 1,
-- the same clock as the weekday themes, GDD 6.5 / WorldClock.weekday). Every item is on 1-2 fixed weekdays, so it
-- always returns next week. Item rows (prices, colours) live in Data/Cosmetics and Data/Decor (Source "Tide Market",
-- Pearls only). Pure data.

export type ItemRef = { Kind: string, Id: string }

local function c(id: string): ItemRef
	return { Kind = "Cosmetic", Id = id }
end

local function d(id: string): ItemRef
	return { Kind = "Decor", Id = id }
end

local Days: { { ItemRef } } = {
	-- Monday
	{ c("trail_market_lagoon"), c("bubble_market_seaglass"), c("title_market_trader"), d("market_lantern") },
	-- Tuesday
	{ c("trail_market_tidefoam"), c("bubble_market_coral"), c("title_market_driftwood"), d("market_flag") },
	-- Wednesday
	{ c("trail_market_ember"), c("bubble_market_violet"), c("title_market_patron"), d("market_bench") },
	-- Thursday
	{ c("trail_market_aurora"), c("bubble_market_opal"), c("title_market_baron"), d("market_palm") },
	-- Friday
	{ c("trail_market_dusk"), c("bubble_market_seaglass"), c("title_market_trader"), d("market_arch") },
	-- Saturday
	{ c("trail_market_opal"), c("bubble_market_coral"), c("title_market_driftwood"), d("market_fountain") },
	-- Sunday
	{ c("trail_market_lagoon"), c("bubble_market_violet"), d("market_lantern"), d("market_palm") },
}

return Days
