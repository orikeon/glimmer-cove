--!strict
-- Glim content (GDD 3.6, 4.2, 4.3, 7.1). Pure data; only lookup maps are built at the end.

export type Rarity = {
	Order: number,
	Weight: number,
	Xp: number,
	Release: number,
	Pool: number,
	Points: number,
	Color: Color3,
}

export type Look = {
	Body: Color3?,
	Reflectance: number?,
	Accent: Color3?,
	BodyDarken: number?,
	AccentNeon: boolean?,
}

export type Variant = {
	Id: string,
	Name: string,
	Chance: number?,
	Night: boolean?,
	PearlMult: number,
	Look: Look,
}

export type Trait = {
	Id: string,
	Line: string,
	PoolFactor: number?,
	ClamMinutes: number?,
	XpAdd: number?,
	LighthouseAdd: number?,
	SpeedAdd: number?,
}

export type Species = {
	Id: string,
	Name: string,
	Archetype: string,
	Rarity: string,
	Zone: string,
	Areas: { string },
	Tide: string, -- "Low" | "High" | "Any"
	Time: string, -- "Day" | "Night" | "Any"
	Color: Color3,
	Accent: Color3,
}

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local Rarity: { [string]: Rarity } = {
	Common = { Order = 1, Weight = 100, Xp = 5, Release = 6, Pool = 4, Points = 1, Color = hex("#B8C4CC") },
	Uncommon = { Order = 2, Weight = 40, Xp = 10, Release = 14, Pool = 8, Points = 2, Color = hex("#6BEA8C") },
	Rare = { Order = 3, Weight = 12, Xp = 25, Release = 40, Pool = 18, Points = 4, Color = hex("#5CB8FF") },
	Epic = { Order = 4, Weight = 3, Xp = 60, Release = 120, Pool = 40, Points = 8, Color = hex("#C77DFF") },
	Legendary = { Order = 5, Weight = 0.5, Xp = 150, Release = 400, Pool = 100, Points = 20, Color = hex("#FFC53D") },
}

local RarityOrder: { string } = { "Common", "Uncommon", "Rare", "Epic", "Legendary" }

local Variants: { [string]: Variant } = {
	normal = { Id = "normal", Name = "", PearlMult = 1, Look = {} },
	pearly = {
		Id = "pearly",
		Name = "Pearly",
		Chance = 1 / 40,
		PearlMult = 1.5,
		Look = { Body = hex("#FFF4F8"), Reflectance = 0.25 },
	},
	moonlit = {
		Id = "moonlit",
		Name = "Moonlit",
		Chance = 1 / 20,
		Night = true,
		PearlMult = 1.5,
		Look = { BodyDarken = 0.45, AccentNeon = true },
	},
	golden = {
		Id = "golden",
		Name = "Golden",
		Chance = 1 / 250,
		PearlMult = 3,
		Look = { Body = hex("#FFC53D"), Reflectance = 0.35, Accent = hex("#FFF1A8") },
	},
	-- Content wave 3 (GDD 14)
	coral = {
		Id = "coral",
		Name = "Coral",
		Chance = 1 / 60,
		PearlMult = 2,
		Look = { Body = hex("#FF8FA3"), Accent = hex("#FFFFFF") },
	},
}

-- Roll order; "@season" stands for the current season row's Variant (Data/Schedule).
local VariantOrder: { string } = { "golden", "coral", "@season", "moonlit", "pearly" }

local Traits: { [string]: Trait } = {
	Blob = { Id = "Pearler", Line = "+30% pearls", PoolFactor = 1.3 },
	Shell = { Id = "Keeper", Line = "+20 min clam", ClamMinutes = 20 },
	Puff = { Id = "Tutor", Line = "+3% XP", XpAdd = 0.03 },
	Star = { Id = "Beacon", Line = "+10% lighthouse", LighthouseAdd = 0.1 },
	Fin = { Id = "Guide", Line = "+0.4 speed", SpeedAdd = 0.4 },
}

local Bond = { Thresholds = { 1, 5, 15, 40, 100 }, BonusPerStar = 0.2 }

local function sp(
	id: string,
	name: string,
	archetype: string,
	rarity: string,
	areas: { string },
	tide: string,
	time: string,
	color: string,
	accent: string,
	zone: string?
): Species
	return {
		Id = id,
		Name = name,
		Archetype = archetype,
		Rarity = rarity,
		Zone = zone or "shell_flats",
		Areas = areas,
		Tide = tide,
		Time = time,
		Color = hex(color),
		Accent = hex(accent),
	}
end

local Species: { Species } = {
	-- Shell Flats (GDD 7.1)
	sp("pip", "Pip", "Blob", "Common", { "shore", "flats" }, "Low", "Any", "#FFD97A", "#FF9E5E"),
	sp("scuttle", "Scuttle", "Shell", "Common", { "shore", "flats" }, "Low", "Any", "#FFB38A", "#C96F4A"),
	sp("dune_puff", "Dune Puff", "Puff", "Common", { "flats" }, "Low", "Any", "#FFF1CF", "#F2C879"),
	sp("mudskip", "Mudskip", "Fin", "Uncommon", { "shore", "flats" }, "Low", "Any", "#9C8B5E", "#6FA37A"),
	sp("coin_star", "Coin Star", "Star", "Uncommon", { "flats" }, "Low", "Day", "#FFC53D", "#FFF1A8"),
	sp("pearlback", "Pearlback", "Shell", "Rare", { "flats" }, "Low", "Any", "#FFF4F8", "#FF9EC4"),
	sp("sunny_star", "Sunny Star", "Star", "Rare", { "flats" }, "Low", "Day", "#FF8A3D", "#FFE45C"),
	sp("tide_baron", "Tide Baron", "Shell", "Epic", { "flats" }, "Low", "Any", "#3D6BFF", "#FFC53D"),
	sp("bobber", "Bobber", "Blob", "Common", { "shore" }, "High", "Any", "#6FE3E1", "#FFFFFF"),
	sp("foamy", "Foamy", "Puff", "Common", { "shore" }, "High", "Any", "#FFFFFF", "#BFEFFF"),
	sp("drifter", "Drifter", "Fin", "Uncommon", { "shore" }, "High", "Any", "#2FB8A6", "#FFE45C"),
	sp("jellybell", "Jellybell", "Blob", "Rare", { "shore" }, "High", "Any", "#FF9EC4", "#C77DFF"),
	sp("prism_puff", "Prism Puff", "Puff", "Epic", { "shore" }, "High", "Day", "#C77DFF", "#6FE3E1"),
	sp("glowpip", "Glowpip", "Blob", "Uncommon", { "shore", "flats" }, "Any", "Night", "#7DFF9B", "#1F6B4A"),
	sp("moon_star", "Moon Star", "Star", "Rare", { "shore", "flats" }, "Any", "Night", "#BFD9FF", "#5C7BFF"),
	sp("deepfin", "Deepfin", "Fin", "Rare", { "shelf" }, "Low", "Any", "#23408F", "#5CE8FF"),
	sp("abyss_puff", "Abyss Puff", "Puff", "Epic", { "shelf" }, "Low", "Any", "#3B2A6B", "#FF7BD5"),
	sp("grand_clam", "Grand Clam", "Shell", "Legendary", { "shelf" }, "Low", "Any", "#7B4FD6", "#FFC53D"),
	sp("moonwhale", "Moonwhale", "Fin", "Legendary", { "shelf" }, "Low", "Night", "#1E2A6B", "#E8F6FF"),
	-- Kelp Shallows (GDD 7.1)
	sp("hopper", "Kelp Hopper", "Blob", "Common", { "grove" }, "Any", "Any", "#7ED36F", "#2B7A55", "kelp_shallows"),
	sp("leafling", "Leafling", "Puff", "Common", { "grove" }, "Any", "Any", "#B6E86F", "#5DBB63", "kelp_shallows"),
	sp("knotty", "Knotty", "Shell", "Uncommon", { "grove" }, "Any", "Any", "#8C6B4A", "#7ED36F", "kelp_shallows"),
	sp("reedfin", "Reedfin", "Fin", "Uncommon", { "grove" }, "High", "Any", "#3FA66B", "#FFE45C", "kelp_shallows"),
	sp("kelp_sprite", "Kelp Sprite", "Star", "Rare", { "grove" }, "High", "Day", "#5CFFB8", "#FFFFFF", "kelp_shallows"),
	sp("emerald_glider", "Emerald Glider", "Fin", "Rare", { "grove" }, "High", "Any", "#1FA67A", "#B6FFDF", "kelp_shallows"),
	sp("tangle_king", "Tangle King", "Puff", "Epic", { "grove" }, "High", "Any", "#2B7A55", "#FFC53D", "kelp_shallows"),
	sp("glowmoss", "Glowmoss", "Blob", "Uncommon", { "grove" }, "Any", "Night", "#9BFF6B", "#1F4A3A", "kelp_shallows"),
	sp("lantern_fin", "Lantern Fin", "Fin", "Epic", { "grove" }, "Any", "Night", "#23406B", "#FFD86B", "kelp_shallows"),
	sp("kelp_elder", "Kelp Elder", "Shell", "Legendary", { "grove" }, "High", "Any", "#1F5C45", "#B6FFDF", "kelp_shallows"),
	-- Coral Terraces (GDD 7.1)
	sp("bubblet", "Bubblet", "Blob", "Common", { "terraces" }, "Any", "Any", "#FF9EC4", "#FFFFFF", "coral_terraces"),
	sp("coral_puff", "Coral Puff", "Puff", "Common", { "terraces" }, "Any", "Any", "#FF8FA3", "#FFB067", "coral_terraces"),
	sp("polyp", "Polyp", "Star", "Uncommon", { "terraces" }, "Any", "Any", "#FFB067", "#FF6B5E", "coral_terraces"),
	sp("reef_hopper", "Reef Hopper", "Fin", "Uncommon", { "terraces" }, "Any", "Day", "#5CB8FF", "#FFE45C", "coral_terraces"),
	sp("rosy_shell", "Rosy Shell", "Shell", "Rare", { "terraces" }, "Any", "Any", "#FF7BA8", "#FFF4F8", "coral_terraces"),
	sp("sky_jelly", "Sky Jelly", "Blob", "Rare", { "terraces" }, "High", "Any", "#8CCBFF", "#FFFFFF", "coral_terraces"),
	sp("anemone_dancer", "Anemone Dancer", "Star", "Epic", { "terraces" }, "Any", "Day", "#C77DFF", "#FF9EC4", "coral_terraces"),
	sp("neon_polyp", "Neon Polyp", "Star", "Rare", { "terraces" }, "Any", "Night", "#FF5CF0", "#5CFFF0", "coral_terraces"),
	sp("aurora_jelly", "Aurora Jelly", "Blob", "Epic", { "terraces" }, "Any", "Night", "#5CFFB8", "#C77DFF", "coral_terraces"),
	sp("coral_crown", "Coral Crown", "Star", "Legendary", { "terraces" }, "Any", "Any", "#FF6B5E", "#FFC53D", "coral_terraces"),
	-- Content wave 1: Moonlit Shores (GDD 14)
	sp("sand_dollar", "Sand Dollar", "Star", "Common", { "shore", "flats" }, "Low", "Any", "#F2E3C0", "#D9B77E"),
	sp("tide_tot", "Tide Tot", "Blob", "Uncommon", { "shore" }, "High", "Any", "#8CCBFF", "#FFFFFF"),
	sp("lunar_scuttle", "Lunar Scuttle", "Shell", "Rare", { "flats" }, "Low", "Night", "#C9D6FF", "#7C6BFF"),
	sp("abyss_star", "Abyss Star", "Star", "Epic", { "shelf" }, "Low", "Any", "#2B1F5C", "#5CFFF0"),
	sp("twig_star", "Twig Star", "Star", "Common", { "grove" }, "Any", "Any", "#A8D86F", "#5DBB63", "kelp_shallows"),
	sp("dew_puff", "Dew Puff", "Puff", "Uncommon", { "grove" }, "Low", "Any", "#CFF5D0", "#7ED36F", "kelp_shallows"),
	sp("night_glider", "Night Glider", "Fin", "Rare", { "grove" }, "Any", "Night", "#1F3A5C", "#9BFF6B", "kelp_shallows"),
	sp("pebble_shell", "Pebble Shell", "Shell", "Common", { "terraces" }, "Any", "Any", "#F2B8A8", "#FF8FA3", "coral_terraces"),
	sp("sun_jelly", "Sun Jelly", "Blob", "Uncommon", { "terraces" }, "Any", "Day", "#FFE45C", "#FFB067", "coral_terraces"),
	sp("twilight_dancer", "Twilight Dancer", "Star", "Epic", { "terraces" }, "High", "Night", "#7C6BFF", "#FF9EC4", "coral_terraces"),
	-- Content wave 2: Mangrove Maze (GDD 14)
	sp("root_hopper", "Root Hopper", "Blob", "Common", { "maze" }, "Any", "Any", "#9C8B5E", "#7ED36F", "mangrove_maze"),
	sp("mud_puff", "Mud Puff", "Puff", "Common", { "maze" }, "Low", "Any", "#B79A6B", "#8C6B4A", "mangrove_maze"),
	sp("knot_crab", "Knot Crab", "Shell", "Uncommon", { "maze" }, "Any", "Any", "#C96F4A", "#FFB38A", "mangrove_maze"),
	sp("mangrove_dart", "Mangrove Dart", "Fin", "Uncommon", { "maze" }, "High", "Any", "#6FA37A", "#FFE45C", "mangrove_maze"),
	sp("blossom_star", "Blossom Star", "Star", "Rare", { "maze" }, "Any", "Day", "#FF9EC4", "#FFF4F8", "mangrove_maze"),
	sp("firefly_puff", "Firefly Puff", "Puff", "Rare", { "maze" }, "Any", "Night", "#2B3A1F", "#E8FF6B", "mangrove_maze"),
	sp("old_rootback", "Old Rootback", "Shell", "Epic", { "maze" }, "Low", "Any", "#5E4A32", "#9BFF6B", "mangrove_maze"),
	sp("maze_spirit", "Maze Spirit", "Star", "Legendary", { "maze" }, "Any", "Night", "#1F5C45", "#B6FFDF", "mangrove_maze"),
	-- Content wave 3: Sunset Reef (GDD 14)
	sp("ember_bubblet", "Ember Bubblet", "Blob", "Common", { "reef" }, "Any", "Any", "#FFB067", "#FF6B5E", "sunset_reef"),
	sp("dusk_puff", "Dusk Puff", "Puff", "Common", { "reef" }, "Any", "Any", "#FF9E5E", "#C77DFF", "sunset_reef"),
	sp("flare_fin", "Flare Fin", "Fin", "Uncommon", { "reef" }, "Any", "Day", "#FF6B5E", "#FFE45C", "sunset_reef"),
	sp("afterglow_star", "Afterglow Star", "Star", "Rare", { "reef" }, "Any", "Night", "#FF5C8A", "#FFD86B", "sunset_reef"),
	sp("sun_shell", "Sun Shell", "Shell", "Epic", { "reef" }, "High", "Any", "#FFC53D", "#FF8A3D", "sunset_reef"),
	sp("sunset_sovereign", "Sunset Sovereign", "Fin", "Legendary", { "reef" }, "Any", "Day", "#FF8A3D", "#FFF1A8", "sunset_reef"),
	-- Content wave 3: Glass Flats (GDD 14)
	sp("glass_pip", "Glass Pip", "Blob", "Common", { "glass" }, "Low", "Any", "#CFF5FF", "#8CCBFF", "glass_flats"),
	sp("mirror_shell", "Mirror Shell", "Shell", "Uncommon", { "glass" }, "Low", "Any", "#E8F6FF", "#5CB8FF", "glass_flats"),
	sp("frost_puff", "Frost Puff", "Puff", "Uncommon", { "glass" }, "High", "Any", "#FFFFFF", "#BFD9FF", "glass_flats"),
	sp("prism_star", "Prism Star", "Star", "Rare", { "glass" }, "Low", "Day", "#C77DFF", "#5CFFF0", "glass_flats"),
	sp("crystal_fin", "Crystal Fin", "Fin", "Epic", { "glass" }, "Any", "Night", "#8CCBFF", "#FFFFFF", "glass_flats"),
	sp("glass_emperor", "Glass Emperor", "Shell", "Legendary", { "glass" }, "Low", "Any", "#BFEFFF", "#FFC53D", "glass_flats"),
}

local ById: { [string]: Species } = {}
for _, row in Species do
	ById[row.Id] = row
end

return {
	Rarity = Rarity,
	RarityOrder = RarityOrder,
	Variants = Variants,
	VariantOrder = VariantOrder,
	Traits = Traits,
	Bond = Bond,
	Species = Species,
	ById = ById,
}
