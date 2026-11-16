--!strict
-- Cove upgrade tracks (T120, pearl sink). Pure data, exposed as Config.CoveUpgradeTracks.
-- Each track is an ordered list of levels: a player buys them in order (Pearls each) and may show any owned level,
-- or the track's default look (level id ""). Purely visual: no level changes a Derived stat, the pool rate, the
-- delivery radius or the resident placement. Geometry / colours of every level live in Config.CoveUpgrades.
-- Glyph / Color: the UI preview icon of the level (client/Lib/ItemIcon glyph tile; Unicode <= 11 emoji, as in
-- Data/Icons).

export type Level = {
	Id: string,
	Name: string,
	Pearls: number,
	Line: string,
	Glyph: string,
	Color: Color3,
}

export type Track = {
	Id: string,
	Name: string,
	DefaultName: string, -- the look shown with no level (level id "")
	DefaultLine: string,
	DefaultGlyph: string,
	DefaultColor: Color3,
	Levels: { Level },
}

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local Tracks: { Track } = {
	{
		Id = "fence",
		Name = "Fence",
		DefaultName = "Open pad",
		DefaultLine = "No fence round the pad",
		DefaultGlyph = "\u{2B1C}",
		DefaultColor = hex("#B8CCE0"),
		Levels = {
			{ Id = "rope_posts", Name = "Rope posts", Pearls = 30000, Line = "Driftwood posts strung with rope", Glyph = "\u{1F517}", Color = hex("#B9814F") },
			{ Id = "woven_fence", Name = "Woven fence", Pearls = 80000, Line = "Panels of woven palm reed", Glyph = "\u{1F9FA}", Color = hex("#D9B77E") },
			{ Id = "coral_wall", Name = "Coral wall", Pearls = 200000, Line = "A low wall of pink coral stone", Glyph = "\u{1F9F1}", Color = hex("#FF8FA3") },
			{ Id = "pearl_rail", Name = "Pearl rail", Pearls = 500000, Line = "Pearl-white rail with lamps lit at night", Glyph = "\u{1F3EE}", Color = hex("#F5F0FF") },
		},
	},
	{
		Id = "pool",
		Name = "Pool shape",
		DefaultName = "Round pool",
		DefaultLine = "The classic sandy round pool",
		DefaultGlyph = "\u{26AA}",
		DefaultColor = hex("#4FD0E0"),
		Levels = {
			{ Id = "clover", Name = "Clover pool", Pearls = 100000, Line = "Four-lobed pool with shell inlays", Glyph = "\u{1F340}", Color = hex("#7ED36F") },
			{ Id = "cascade", Name = "Cascade pool", Pearls = 300000, Line = "Two tiers and a little waterfall", Glyph = "\u{1F30A}", Color = hex("#6FE3E1") },
			{ Id = "grand_fountain_pool", Name = "Grand fountain pool", Pearls = 800000, Line = "Central fountain and an arch over the back", Glyph = "\u{26F2}", Color = hex("#FFD86B") },
		},
	},
	{
		Id = "annex",
		Name = "Annex",
		DefaultName = "No annex",
		DefaultLine = "Nothing behind the pool",
		DefaultGlyph = "\u{2B1C}",
		DefaultColor = hex("#B8CCE0"),
		Levels = {
			{ Id = "beach_hut", Name = "Beach hut", Pearls = 150000, Line = "A cosy plank hut with a porch", Glyph = "\u{1F3E0}", Color = hex("#E0B04A") },
			{ Id = "lookout_tower", Name = "Lookout tower", Pearls = 300000, Line = "Tall stilts and a flag over the cove", Glyph = "\u{1F5FC}", Color = hex("#C9A66B") },
			{ Id = "glim_greenhouse", Name = "Glim greenhouse", Pearls = 600000, Line = "Glass house of glowing sea plants", Glyph = "\u{1F33F}", Color = hex("#9BE7C4") },
			{ Id = "boat_shed", Name = "Boat shed", Pearls = 1000000, Line = "A shed with a little boat (decor only)", Glyph = "\u{26F5}", Color = hex("#8C9BFF") },
		},
	},
	{
		Id = "pad",
		Name = "Pad style",
		DefaultName = "Plain sand",
		DefaultLine = "Sandy pad, no path",
		DefaultGlyph = "\u{1F3D6}",
		DefaultColor = hex("#F4D9A0"),
		Levels = {
			{ Id = "planks", Name = "Plank deck", Pearls = 50000, Line = "Plank pad and a stone path to the pool", Glyph = "\u{1F333}", Color = hex("#B9814F") },
			{ Id = "shell_mosaic", Name = "Shell mosaic", Pearls = 150000, Line = "Pale shell mosaic and a pearl path", Glyph = "\u{1F41A}", Color = hex("#FFE2C2") },
			{ Id = "gold_sand", Name = "Gold sand", Pearls = 300000, Line = "Golden sand and a sunset path", Glyph = "\u{2728}", Color = hex("#FFC94A") },
		},
	},
	{
		Id = "clam",
		Name = "Clam style",
		DefaultName = "Classic clam",
		DefaultLine = "The lilac shell clam",
		DefaultGlyph = "\u{1F41A}",
		DefaultColor = hex("#E9DCFF"),
		Levels = {
			{ Id = "clam_pearl", Name = "Pearl clam", Pearls = 50000, Line = "Shimmering pearl-white shell", Glyph = "\u{26AA}", Color = hex("#F5F0FF") },
			{ Id = "clam_moon", Name = "Moon clam", Pearls = 120000, Line = "Silver-blue shell of moonlight", Glyph = "\u{1F319}", Color = hex("#9FB8FF") },
			{ Id = "clam_gold", Name = "Gold clam", Pearls = 300000, Line = "Polished golden shell", Glyph = "\u{1F31F}", Color = hex("#FFC94A") },
		},
	},
}

return Tracks
