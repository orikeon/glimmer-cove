--!strict
-- Collection sets (GDD 5.5). A set is complete when every member species has been caught (any variant),
-- or when its rule is met (see shared/SetInfo). Each row has either Members or Rule. Pure data.

export type Reward = { Kind: string, Amount: number?, Id: string? }

-- Kind "Variant": Count different species caught in Variant. Kind "Rarity": Count different species of Rarity.
export type Rule = {
	Kind: string,
	Variant: string?,
	Rarity: string?,
	Count: number,
}

export type Set = {
	Id: string,
	Name: string,
	Members: { string }?,
	Rule: Rule?,
	Rewards: { Reward },
}

local Sets: { Set } = {
	{
		Id = "set_first_tide",
		Name = "First Tide",
		Members = { "pip", "scuttle", "dune_puff", "bobber", "foamy" },
		Rewards = { { Kind = "StarShells", Amount = 10 }, { Kind = "PearlsPerLevel", Amount = 50 } },
	},
	{
		Id = "set_low_tide",
		Name = "Low Tide Crew",
		Members = { "pip", "scuttle", "dune_puff", "coin_star", "mudskip", "pearlback", "sunny_star", "tide_baron" },
		Rewards = { { Kind = "Cosmetic", Id = "title_shell_seeker" }, { Kind = "StarShells", Amount = 15 } },
	},
	{
		Id = "set_high_tide",
		Name = "Floaters",
		Members = { "bobber", "foamy", "drifter", "jellybell", "prism_puff" },
		Rewards = { { Kind = "Cosmetic", Id = "trail_foam" } },
	},
	{
		Id = "set_night_shift",
		Name = "Night Shift",
		Members = { "glowpip", "moon_star", "glowmoss", "lantern_fin", "neon_polyp", "aurora_jelly" },
		Rewards = { { Kind = "Cosmetic", Id = "title_night_owl" }, { Kind = "Decor", Id = "lantern_blue" } },
	},
	{
		Id = "set_spring",
		Name = "Spring Tide Treasures",
		Members = { "deepfin", "abyss_puff", "grand_clam", "moonwhale" },
		Rewards = { { Kind = "Cosmetic", Id = "bubble_gold" }, { Kind = "StarShells", Amount = 30 } },
	},
	{
		Id = "set_kelp",
		Name = "Kelp Folk",
		Members = { "hopper", "leafling", "reedfin", "knotty", "kelp_sprite", "emerald_glider", "tangle_king", "kelp_elder" },
		Rewards = { { Kind = "StarShells", Amount = 25 }, { Kind = "PearlsPerLevel", Amount = 150 } },
	},
	{
		Id = "set_coral",
		Name = "Reef Friends",
		Members = {
			"bubblet", "coral_puff", "polyp", "reef_hopper", "rosy_shell", "sky_jelly", "anemone_dancer", "coral_crown",
		},
		Rewards = { { Kind = "StarShells", Amount = 25 }, { Kind = "PearlsPerLevel", Amount = 200 } },
	},
	{
		Id = "set_mangrove",
		Name = "Maze Dwellers",
		Members = {
			"root_hopper", "mud_puff", "knot_crab", "mangrove_dart", "blossom_star", "firefly_puff", "old_rootback", "maze_spirit",
		},
		Rewards = { { Kind = "StarShells", Amount = 40 }, { Kind = "PearlsPerLevel", Amount = 300 } },
	},
	{
		Id = "set_moonlit_shores",
		Name = "Moonlit Shores",
		Members = { "lunar_scuttle", "night_glider", "twilight_dancer", "abyss_star" },
		Rewards = { { Kind = "StarShells", Amount = 30 }, { Kind = "PearlsPerLevel", Amount = 200 } },
	},
	{
		Id = "set_sandy_stars",
		Name = "Sandy Stars",
		Members = { "sand_dollar", "coin_star", "sunny_star", "moon_star", "twig_star" },
		Rewards = { { Kind = "StarShells", Amount = 20 } },
	},
	{
		Id = "set_pearly_five",
		Name = "Pearly Five",
		Rule = { Kind = "Variant", Variant = "pearly", Count = 5 },
		Rewards = { { Kind = "Cosmetic", Id = "trail_pearl" } },
	},
	{
		Id = "set_moonlit_five",
		Name = "Moonlit Five",
		Rule = { Kind = "Variant", Variant = "moonlit", Count = 5 },
		Rewards = { { Kind = "Cosmetic", Id = "bubble_moon" } },
	},
	{
		Id = "set_legends",
		Name = "Legends",
		Rule = { Kind = "Rarity", Rarity = "Legendary", Count = 3 },
		Rewards = { { Kind = "Cosmetic", Id = "title_legend" }, { Kind = "Decor", Id = "fountain_gold" } },
	},
	-- Content wave 3 (GDD 14)
	{
		Id = "set_sunset_reef",
		Name = "Reef at Dusk",
		Members = { "ember_bubblet", "dusk_puff", "flare_fin", "afterglow_star", "sun_shell", "sunset_sovereign" },
		Rewards = { { Kind = "StarShells", Amount = 50 } },
	},
	{
		Id = "set_glass_flats",
		Name = "Glass Menagerie",
		Members = { "glass_pip", "mirror_shell", "frost_puff", "prism_star", "crystal_fin", "glass_emperor" },
		Rewards = { { Kind = "StarShells", Amount = 60 } },
	},
	{
		Id = "set_coral_five",
		Name = "Coral Five",
		Rule = { Kind = "Variant", Variant = "coral", Count = 5 },
		Rewards = { { Kind = "StarShells", Amount = 40 }, { Kind = "PearlsPerLevel", Amount = 300 } },
	},
}

return Sets
