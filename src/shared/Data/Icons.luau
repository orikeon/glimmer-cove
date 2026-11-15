--!strict
-- UI icon specs (T106), exposed as Config.Icons. Pure data: icons are drawn in code by client/Lib/ItemIcon
-- (rounded tile in Color, Glyph centred). A spec can later be upgraded with an image: ItemIcon uses
-- Assets.get(`icon_<Key>`) when it is set (nil today -> the glyph). Glyphs are Unicode <= 11 emoji written as
-- \u{} escapes so Roblox renders them on every platform.
-- A row missing from a table (new content later) must not crash: callers fall back to the family / generic /
-- archetype spec (see ItemIcon.upgrade/tool/charm/decor) and Ui.colors.Accent.

export type IconSpec = { Glyph: string, Color: Color3, Key: string }

local function spec(glyph: string, color: string, key: string): IconSpec
	return { Glyph = glyph, Color = Color3.fromHex(color), Key = key }
end

local NET = "\u{1F945}"
local BELL = "\u{1F514}"
local WAND = "\u{2728}"
-- Neutral grey-blue for specs whose real colour comes from elsewhere (decor rows colour their own tile).
local NEUTRAL = "#B8CCE0"

local Icons = {
	-- Cove upgrades, by upgrade Id.
	Upgrades = {
		bucket = spec("\u{1F9FA}", "#B9814F", "upgrade_bucket"),
		scoop = spec("\u{270B}", "#FFB38A", "upgrade_scoop"),
		stride = spec("\u{1F45F}", "#6FE3E1", "upgrade_stride"),
		pool = spec("\u{1F420}", "#4FD0E0", "upgrade_pool"),
		clam = spec("\u{1F41A}", "#FFE2C2", "upgrade_clam"),
	} :: { [string]: IconSpec },

	-- Tool families: empty Tools slot background and the glyph of every tool of the family.
	Families = {
		Net = spec(NET, "#C9A66B", "family_Net"),
		Bell = spec(BELL, "#E0B04A", "family_Bell"),
		Wand = spec(WAND, "#7ED36F", "family_Wand"),
	} :: { [string]: IconSpec },

	-- Tools, by tool Id: the family glyph in the tool's own colour.
	Tools = {
		net_trusty = spec(NET, "#C9A66B", "tool_net_trusty"),
		net_swift = spec(NET, "#6FE3E1", "tool_net_swift"),
		net_heavy = spec(NET, "#7A6A58", "tool_net_heavy"),
		net_feather = spec(NET, "#F2F2F2", "tool_net_feather"),
		net_scholar = spec(NET, "#8C9BFF", "tool_net_scholar"),
		bell_brass = spec(BELL, "#E0B04A", "tool_bell_brass"),
		bell_wide = spec(BELL, "#4FD0E0", "tool_bell_wide"),
		bell_long = spec(BELL, "#C77DFF", "tool_bell_long"),
		bell_echo = spec(BELL, "#7C6BFF", "tool_bell_echo"),
		bell_quick = spec(BELL, "#FF9E5E", "tool_bell_quick"),
		wand_reed = spec(WAND, "#7ED36F", "tool_wand_reed"),
		wand_gust = spec(WAND, "#BFEFFF", "tool_wand_gust"),
		wand_breeze = spec(WAND, "#9BE7C4", "tool_wand_breeze"),
		wand_storm = spec(WAND, "#5B6B8C", "tool_wand_storm"),
		wand_feather = spec(WAND, "#FFF4F8", "tool_wand_feather"),
	} :: { [string]: IconSpec },

	-- Empty charm slot (and the fallback for an unknown charm).
	CharmGeneric = spec("\u{1F9FF}", "#8C9BFF", "charm_generic"),

	-- Charms, by charm Id (the Id already carries the charm_ prefix, so it is the Key).
	Charms = {
		charm_tidewalker = spec("\u{1F45F}", "#6FE3E1", "charm_tidewalker"),
		charm_pockets = spec("\u{1F392}", "#B9814F", "charm_pockets"),
		charm_scholar = spec("\u{1F4D6}", "#8C9BFF", "charm_scholar"),
		charm_pearldiver = spec("\u{1F30A}", "#4FA3E0", "charm_pearldiver"),
		charm_nightowl = spec("\u{1F989}", "#23406B", "charm_nightowl"),
		charm_caretaker = spec("\u{1F932}", "#FF8FA3", "charm_caretaker"),
		charm_beacon = spec("\u{1F4A1}", "#FFD86B", "charm_beacon"),
		charm_buddy = spec("\u{1F91D}", "#FFB38A", "charm_buddy"),
		charm_moonwalker = spec("\u{1F319}", "#BFD9FF", "charm_moonwalker"),
		charm_hoarder = spec("\u{1F4B0}", "#FFC53D", "charm_hoarder"),
		charm_explorer = spec("\u{1F9ED}", "#2FB8A6", "charm_explorer"),
		charm_gardener = spec("\u{1F331}", "#7ED36F", "charm_gardener"),
		charm_lamplight = spec("\u{1F3EE}", "#FF9E5E", "charm_lamplight"),
	} :: { [string]: IconSpec },

	-- Decor, glyph per Archetype. Color is a neutral placeholder: the decor row's own Color / Color2 colour the tile.
	DecorArchetypes = {
		Lantern = spec("\u{1F3EE}", NEUTRAL, "decor_Lantern"),
		Flag = spec("\u{1F6A9}", NEUTRAL, "decor_Flag"),
		Palm = spec("\u{1F334}", NEUTRAL, "decor_Palm"),
		Bench = spec("\u{1F4BA}", NEUTRAL, "decor_Bench"),
		Buoy = spec("\u{2693}", NEUTRAL, "decor_Buoy"),
		Sandcastle = spec("\u{1F3F0}", NEUTRAL, "decor_Sandcastle"),
		Arch = spec("\u{1F308}", NEUTRAL, "decor_Arch"),
		Fountain = spec("\u{26F2}", NEUTRAL, "decor_Fountain"),
	} :: { [string]: IconSpec },

	-- Empty Style slots.
	StyleSlots = {
		Title = spec("\u{1F4DB}", NEUTRAL, "style_Title"),
		Trail = spec("\u{1F4AB}", NEUTRAL, "style_Trail"),
		Bubble = spec("\u{1F52E}", NEUTRAL, "style_Bubble"),
	} :: { [string]: IconSpec },

	Lock = spec("\u{1F512}", NEUTRAL, "lock"),
	EmptyPlus = spec("\u{2B}", NEUTRAL, "empty_plus"),
}

return Icons
