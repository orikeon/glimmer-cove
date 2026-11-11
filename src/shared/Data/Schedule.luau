--!strict
-- Weekday themes (GDD 6.5) and season rows (GDD 6.4). Pure data.

export type Mods = {
	Xp: number?,
	Pearls: number?,
	Lighthouse: number?,
	RarityWeight: { [string]: number }?,
	ArchetypeWeight: { [string]: number }?,
	VariantChance: { [string]: number }?,
}

export type Weekday = { Name: string, Line: string, Mods: Mods }

export type Reward = { Kind: string, Amount: number?, Id: string? }

export type SeasonVariant = {
	Id: string,
	Name: string,
	Chance: number,
	PearlMult: number,
	Look: { Body: Color3, Accent: Color3 },
}

export type Season = {
	Id: string,
	Name: string,
	Color: Color3,
	Color2: Color3,
	Variant: SeasonVariant,
	Mods: Mods,
	Free: { Reward },
	Premium: { Reward },
}

local function pearls(amount: number): Reward
	return { Kind = "PearlsPerLevel", Amount = amount }
end

local function shells(amount: number): Reward
	return { Kind = "StarShells", Amount = amount }
end

local function cosmetic(id: string): Reward
	return { Kind = "Cosmetic", Id = id }
end

local function decor(id: string): Reward
	return { Kind = "Decor", Id = id }
end

-- Order: Monday (index 1) to Sunday (index 7), matching WorldClock.weekday() + 1.
local Weekdays: { Weekday } = {
	{ Name = "Shell Monday", Line = "Shell Glims are everywhere today.", Mods = { ArchetypeWeight = { Shell = 3 } } },
	{ Name = "Twin Tides", Line = "25% more pearls today.", Mods = { Pearls = 1.25 } },
	{ Name = "Star Shower", Line = "Star Glims are everywhere today.", Mods = { ArchetypeWeight = { Star = 3 } } },
	{ Name = "Deep Thursday", Line = "Rare Glims show up twice as often.", Mods = { RarityWeight = { Rare = 2 } } },
	{ Name = "Lantern Friday", Line = "The lighthouse fills twice as fast.", Mods = { Lighthouse = 2 } },
	{ Name = "Pearly Saturday", Line = "Pearly Glims are twice as likely.", Mods = { VariantChance = { pearly = 2 } } },
	{ Name = "Sunday Stroll", Line = "25% more XP today.", Mods = { Xp = 1.25 } },
}

local sunsetColor = Color3.fromHex("#FF9E5E")
local sunsetColor2 = Color3.fromHex("#FFD86B")
local lanternColor = Color3.fromHex("#7C6BFF")
local lanternColor2 = Color3.fromHex("#FFE9A8")
local carnivalColor = Color3.fromHex("#FF8FA3")
local carnivalColor2 = Color3.fromHex("#5CFFF0")
local pearlMoonColor = Color3.fromHex("#BFD9FF")
local pearlMoonColor2 = Color3.fromHex("#FFF4F8")
local tideFairColor = Color3.fromHex("#2FB8A6")
local tideFairColor2 = Color3.fromHex("#FFE45C")
local starHarvestColor = Color3.fromHex("#FFC53D")
local starHarvestColor2 = Color3.fromHex("#C77DFF")

local Seasons: { Season } = {
	{
		Id = "sunset",
		Name = "Sunset Festival",
		Color = sunsetColor,
		Color2 = sunsetColor2,
		Variant = {
			Id = "sunset",
			Name = "Sunset",
			Chance = 1 / 30,
			PearlMult = 2,
			Look = { Body = sunsetColor, Accent = sunsetColor2 },
		},
		Mods = {},
		Free = {
			pearls(40),
			shells(10),
			cosmetic("trail_sunset"),
			pearls(60),
			decor("sunset_flag"),
			shells(15),
			cosmetic("title_sunchaser"),
			pearls(100),
			shells(25),
			decor("sunset_arch"),
		},
		Premium = {
			cosmetic("bubble_sunset"),
			shells(20),
			decor("sunset_lantern"),
			pearls(80),
			cosmetic("trail_sunset_gold"),
			shells(30),
			decor("sunset_palm"),
			pearls(150),
			cosmetic("title_festival_star"),
			decor("sunset_fountain"),
		},
	},
	{
		Id = "lantern",
		Name = "Lantern Nights",
		Color = lanternColor,
		Color2 = lanternColor2,
		Variant = {
			Id = "lantern",
			Name = "Lantern",
			Chance = 1 / 30,
			PearlMult = 2,
			Look = { Body = lanternColor, Accent = lanternColor2 },
		},
		Mods = { VariantChance = { moonlit = 2 } },
		Free = {
			pearls(40),
			shells(10),
			cosmetic("trail_lantern"),
			pearls(60),
			decor("lantern_flag"),
			shells(15),
			cosmetic("title_lamplighter"),
			pearls(100),
			shells(25),
			decor("lantern_arch"),
		},
		Premium = {
			cosmetic("bubble_lantern"),
			shells(20),
			decor("lantern_lamp"),
			pearls(80),
			cosmetic("trail_lantern_gold"),
			shells(30),
			decor("lantern_bench"),
			pearls(150),
			cosmetic("title_night_guide"),
			decor("lantern_fountain"),
		},
	},
	{
		Id = "coral_carnival",
		Name = "Coral Carnival",
		Color = carnivalColor,
		Color2 = carnivalColor2,
		Variant = {
			Id = "carnival",
			Name = "Carnival",
			Chance = 1 / 30,
			PearlMult = 2,
			Look = { Body = carnivalColor, Accent = carnivalColor2 },
		},
		Mods = { ArchetypeWeight = { Puff = 2 } },
		Free = {
			pearls(40),
			shells(10),
			cosmetic("trail_carnival"),
			pearls(60),
			decor("carnival_flag"),
			shells(15),
			cosmetic("title_carnival"),
			pearls(100),
			shells(25),
			decor("carnival_arch"),
		},
		Premium = {
			cosmetic("bubble_carnival"),
			shells(20),
			decor("carnival_lantern"),
			pearls(80),
			cosmetic("trail_carnival_gold"),
			shells(30),
			decor("carnival_palm"),
			pearls(150),
			cosmetic("title_carnival_star"),
			decor("carnival_fountain"),
		},
	},
	{
		Id = "pearl_moon",
		Name = "Pearl Moon",
		Color = pearlMoonColor,
		Color2 = pearlMoonColor2,
		Variant = {
			Id = "moonpearl",
			Name = "Moonpearl",
			Chance = 1 / 30,
			PearlMult = 2,
			Look = { Body = pearlMoonColor, Accent = pearlMoonColor2 },
		},
		Mods = { VariantChance = { pearly = 1.5 } },
		Free = {
			pearls(40),
			shells(10),
			cosmetic("trail_moonpearl"),
			pearls(60),
			decor("moon_flag"),
			shells(15),
			cosmetic("title_moonwatcher"),
			pearls(100),
			shells(25),
			decor("moon_arch"),
		},
		Premium = {
			cosmetic("bubble_moonpearl"),
			shells(20),
			decor("moon_lantern"),
			pearls(80),
			cosmetic("trail_moonpearl_gold"),
			shells(30),
			decor("moon_bench"),
			pearls(150),
			cosmetic("title_pearl_guardian"),
			decor("moon_fountain"),
		},
	},
	-- Content wave 3 (GDD 14)
	{
		Id = "tide_fair",
		Name = "Tide Fair",
		Color = tideFairColor,
		Color2 = tideFairColor2,
		Variant = {
			Id = "fair",
			Name = "Fairground",
			Chance = 1 / 30,
			PearlMult = 2,
			Look = { Body = tideFairColor, Accent = tideFairColor2 },
		},
		Mods = { Xp = 1.1 },
		Free = {
			pearls(40),
			shells(10),
			cosmetic("trail_fair"),
			pearls(60),
			decor("fair_flag"),
			shells(15),
			cosmetic("title_fairgoer"),
			pearls(100),
			shells(25),
			decor("fair_arch"),
		},
		Premium = {
			cosmetic("bubble_fair"),
			shells(20),
			decor("fair_lantern"),
			pearls(80),
			cosmetic("trail_fair_gold"),
			shells(30),
			decor("fair_palm"),
			pearls(150),
			cosmetic("title_ringmaster"),
			decor("fair_fountain"),
		},
	},
	{
		Id = "star_harvest",
		Name = "Star Harvest",
		Color = starHarvestColor,
		Color2 = starHarvestColor2,
		Variant = {
			Id = "harvest",
			Name = "Harvest",
			Chance = 1 / 30,
			PearlMult = 2,
			Look = { Body = starHarvestColor, Accent = starHarvestColor2 },
		},
		Mods = { ArchetypeWeight = { Star = 2 } },
		Free = {
			pearls(40),
			shells(10),
			cosmetic("trail_harvest"),
			pearls(60),
			decor("harvest_flag"),
			shells(15),
			cosmetic("title_harvester"),
			pearls(100),
			shells(25),
			decor("harvest_arch"),
		},
		Premium = {
			cosmetic("bubble_harvest"),
			shells(20),
			decor("harvest_lantern"),
			pearls(80),
			cosmetic("trail_harvest_gold"),
			shells(30),
			decor("harvest_bench"),
			pearls(150),
			cosmetic("title_star_gatherer"),
			decor("harvest_fountain"),
		},
	},
}

return {
	Weekdays = Weekdays,
	Seasons = Seasons,
}
