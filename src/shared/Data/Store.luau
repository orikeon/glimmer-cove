--!strict
-- Store rows (GDD 13). Prices are in Robux. Id = 0 disables a row: the card shows "Coming soon" and
-- MarketplaceService / AdService are never called with it. Contents are the exact strings shown to the
-- player before any prompt. Grants are fixed rewards (EconomyService kinds); nothing here is random or
-- touches spawn or variant odds (GDD 15 rule 3). Pure data.
-- T164: game passes / developer products belong to one universe. Id = the LIVE universe id. StagingId (optional,
-- missing = 0) = the id of the same pass/product created in the Staging universe. Do not read these rows directly:
-- Config.Store resolves each row's Id for the current environment (Env.Universe Live -> Id, else StagingId or 0).
-- To give Staging test passes: create them in the Staging experience and fill StagingId on the matching row.

export type Reward = { Kind: string, Id: string?, Amount: number? }

export type Row = {
	Key: string,
	Id: number, -- Live universe id (0 = disabled)
	StagingId: number?, -- Staging universe id (missing = 0 = disabled in Staging / unpublished Studio)
	Price: number,
	Name: string,
	Line: string,
	Contents: { string },
	Grants: { Reward }?,
}

local function cosmetic(id: string): Reward
	return { Kind = "Cosmetic", Id = id }
end

local function decor(id: string): Reward
	return { Kind = "Decor", Id = id }
end

local Passes: { Row } = {
	{
		Key = "keeper",
		Id = 2094183096,
		Price = 799,
		Name = "Keeper's Lantern",
		Line = "Your clam keeps itself while you play",
		Contents = {
			"Clam collects itself every minute",
			"Clam holds twice as much",
			"Title: Keeper",
			"Decor: Golden Lantern",
		},
		Grants = { cosmetic("title_keeper"), decor("golden_lantern") },
	},
	{
		Key = "big_bucket",
		Id = 2093529053,
		Price = 149,
		Name = "Big Bucket",
		Line = "Fewer walks home",
		Contents = { "+3 bucket space" },
	},
	{
		Key = "loadout_pro",
		Id = 2093553043,
		Price = 99,
		Name = "Loadout Pro",
		Line = "More saved gear presets",
		Contents = { "+3 loadout presets" },
	},
	{
		Key = "festival_decor",
		Id = 2094465036,
		Price = 129,
		Name = "Festival Decor Pack",
		Line = "Six festive pieces for your cove",
		Contents = {
			"Festival Flag",
			"Festival Lantern",
			"Festival Arch",
			"Festival Palm",
			"Festival Bench",
			"Festival Buoy",
		},
		Grants = {
			decor("fest_flag"),
			decor("fest_lantern"),
			decor("fest_arch"),
			decor("fest_palm"),
			decor("fest_bench"),
			decor("fest_buoy"),
		},
	},
	{
		Key = "sparkle_trails",
		Id = 2092923027,
		Price = 79,
		Name = "Sparkle Trails",
		Line = "Three sparkly trails and a thank-you title",
		Contents = {
			"Pink Sparkle",
			"Blue Sparkle",
			"Gold Sparkle",
			"Title: Supporter",
		},
		Grants = {
			cosmetic("trail_sparkle_pink"),
			cosmetic("trail_sparkle_blue"),
			cosmetic("trail_sparkle_gold"),
			cosmetic("title_supporter"),
		},
	},
	-- T157 pet slots (Config.Pets.PassKeys): each owned row unlocks one pet slot, no Grants.
	{
		Key = "pet_slot_1",
		Id = 2092893079,
		Price = 99,
		Name = "Pet Perch (Left)",
		Line = "Carry a Glim on your shoulder",
		Contents = { "Unlocks a pet slot", "A pet gives double its usual bonus" },
	},
	{
		Key = "pet_slot_2",
		Id = 2094003091,
		Price = 149,
		Name = "Pet Perch (Right)",
		Line = "Carry a Glim on your shoulder",
		Contents = { "Unlocks a pet slot", "A pet gives double its usual bonus" },
	},
}

local Products: { Row } = {
	{
		Key = "tide_snack",
		Id = 3733024036,
		Price = 9,
		Name = "Tide Snack",
		Line = "A quick pool speed-up (time stacks)",
		Contents = { "Pool pearls x2 for 10 minutes" },
	},
	{
		Key = "glow_bell",
		Id = 3733024078,
		Price = 49,
		Name = "Glow Bell",
		Line = "A gift to everyone in the server",
		Contents = { "Glow Hour for the whole server: double XP and pearls for 3 minutes" },
	},
	{
		Key = "star_pouch",
		Id = 3733024146,
		Price = 59,
		Name = "Star Shell Pouch",
		Line = "Star Shells for cosmetics and decor",
		Contents = { "60 Star Shells" },
	},
	{
		Key = "season_premium",
		Id = 3733024189,
		Price = 249,
		Name = "Season Premium Track",
		Line = "The premium track of the current season",
		Contents = { "Unlocks the 10 premium rewards of the current season" },
	},
}

return {
	Passes = Passes,
	Products = Products,
}
