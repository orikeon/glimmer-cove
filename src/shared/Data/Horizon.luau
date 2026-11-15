--!strict
-- Horizon islands layout (T92, client/Controllers/Horizon). Pure data, client-only decor.
--
-- Island X / Z are world coordinates of the island centre; piece X / Z are offsets from that centre.
-- R is a radius in studs, Top a world Y. Kinds:
--   Disc   vertical Cylinder from Config.Horizon.BaseY up to Top (default colour Sand). Wet adds a wet-sand ring
--          of radius R + WetRing up to WetTop.
--   Dome   Ball sunk so its circle at ShoreY has radius R and its top is at Top (default colour Grass).
--   Palm   palm tree standing on the highest island surface at its offset.
--   Window village window block on the surface, facing the cove.
--   Tower  far lighthouse standing on the surface at its offset, with a blinking Lamp on top.
-- Detail = true puts the piece in the Detail folder (graphics >= Config.Horizon.DetailQuality).
-- Grass pieces whose world centre lies beyond Config.Horizon.FarDistance use the Far colour.
-- Stacks: lone sea stacks (always Detail), S = size in studs.
-- Every footprint must stay outside the walls + ClearMargin and inside the Sea edge - SeaMargin (checked at build).

export type ColorKey = "Sand" | "Wet" | "Grass" | "Rock" | "Far"
export type PieceKind = "Disc" | "Dome" | "Palm" | "Window" | "Tower"

export type Piece = {
	Kind: PieceKind,
	X: number,
	Z: number,
	R: number?,
	Top: number?,
	Color: ColorKey?,
	Wet: boolean?,
	Detail: boolean?,
}

export type Island = { Id: string, X: number, Z: number, Pieces: { Piece } }
export type Stack = { X: number, Z: number, S: number }

local Islands: { Island } = {
	{
		Id = "south_atoll",
		X = 80,
		Z = 860,
		Pieces = {
			{ Kind = "Disc", X = -90, Z = 0, R = 40, Top = 7 },
			{ Kind = "Disc", X = 0, Z = 0, R = 55, Top = 8, Wet = true },
			{ Kind = "Disc", X = 95, Z = 10, R = 38, Top = 7 },
			{ Kind = "Dome", X = -20, Z = -5, R = 22, Top = 17, Color = "Grass" },
			{ Kind = "Dome", X = 40, Z = 0, R = 16, Top = 13, Color = "Grass", Detail = true },
			{ Kind = "Palm", X = -100, Z = 0, Detail = true },
			{ Kind = "Palm", X = -75, Z = 5, Detail = true },
			{ Kind = "Palm", X = -10, Z = -8, Detail = true },
			{ Kind = "Palm", X = 15, Z = 6, Detail = true },
			{ Kind = "Palm", X = 100, Z = 8, Detail = true },
		},
	},
	{
		Id = "southeast_isle",
		X = 480,
		Z = 620,
		Pieces = {
			{ Kind = "Disc", X = 0, Z = 0, R = 115, Top = 8, Wet = true },
			{ Kind = "Dome", X = -10, Z = -10, R = 90, Top = 72, Color = "Grass" },
			{ Kind = "Dome", X = 45, Z = -35, R = 34, Top = 34, Color = "Rock", Detail = true },
			-- Cove-facing beach (between the hill edge and the Disc edge, towards the playable area).
			{ Kind = "Palm", X = -102, Z = -45, Detail = true },
			{ Kind = "Palm", X = -95, Z = -56, Detail = true },
			{ Kind = "Palm", X = -37, Z = -105, Detail = true },
			{ Kind = "Window", X = -87, Z = -68, Detail = true },
			{ Kind = "Window", X = -78, Z = -76, Detail = true },
			{ Kind = "Window", X = -69, Z = -83, Detail = true },
			{ Kind = "Window", X = -59, Z = -91, Detail = true },
			{ Kind = "Window", X = -50, Z = -99, Detail = true },
		},
	},
	{
		Id = "southwest_peaks",
		X = -560,
		Z = 560,
		Pieces = {
			{ Kind = "Disc", X = 0, Z = 0, R = 125, Top = 8, Wet = true },
			{ Kind = "Dome", X = -30, Z = 10, R = 92, Top = 95, Color = "Grass" },
			{ Kind = "Dome", X = 60, Z = -25, R = 66, Top = 68, Color = "Grass" },
			{ Kind = "Dome", X = -5, Z = -60, R = 30, Top = 25, Color = "Rock", Detail = true },
		},
	},
	{
		Id = "west_mount",
		X = -820,
		Z = -60,
		Pieces = {
			{ Kind = "Disc", X = 0, Z = 0, R = 150, Top = 8, Wet = true },
			{ Kind = "Dome", X = 0, Z = 0, R = 140, Top = 140, Color = "Far" },
			{ Kind = "Dome", X = -90, Z = 40, R = 60, Top = 50, Color = "Far", Detail = true },
		},
	},
	{
		Id = "east_isle",
		X = 800,
		Z = 120,
		Pieces = {
			{ Kind = "Disc", X = 0, Z = 0, R = 92, Top = 8, Wet = true },
			{ Kind = "Dome", X = 0, Z = 0, R = 80, Top = 58, Color = "Rock" },
			{ Kind = "Dome", X = -35, Z = 20, R = 50, Top = 40, Color = "Grass", Detail = true },
		},
	},
	{
		-- Seen from the plots and from the water behind the island.
		Id = "north_far",
		X = -150,
		Z = -820,
		Pieces = {
			{ Kind = "Dome", X = -140, Z = 0, R = 80, Top = 48, Color = "Far" },
			{ Kind = "Dome", X = 0, Z = 0, R = 100, Top = 58, Color = "Far" },
			{ Kind = "Dome", X = 150, Z = 5, R = 75, Top = 45, Color = "Far" },
		},
	},
	{
		Id = "lighthouse_islet",
		X = 600,
		Z = 380,
		Pieces = {
			{ Kind = "Disc", X = 0, Z = 0, R = 30, Top = 9, Color = "Rock" },
			{ Kind = "Dome", X = 0, Z = 0, R = 24, Top = 20, Color = "Rock" },
			{ Kind = "Tower", X = 0, Z = 0 },
		},
	},
}

local Stacks: { Stack } = {
	{ X = 470, Z = 200, S = 24 },
	{ X = 500, Z = -120, S = 18 },
	{ X = -480, Z = 300, S = 28 },
	{ X = -470, Z = -200, S = 20 },
	{ X = -300, Z = 470, S = 16 },
	{ X = 260, Z = 460, S = 22 },
	{ X = 40, Z = 520, S = 14 },
	{ X = -60, Z = -420, S = 26 },
}

return {
	Islands = Islands,
	Stacks = Stacks,
}
