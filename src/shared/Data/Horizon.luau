--!strict
-- Horizon islands layout (T92, rebuilt on meshes in T95; client/Controllers/Horizon). Pure data, client-only decor.
--
-- Piece: one MeshFactory.build model of Mesh, centred at world (X, Z), fitted uniformly into the target box Size
-- (W x H x D in the piece's own frame before Yaw), turned Yaw degrees about Y. Every piece rides the tide: its bottom
-- sits Config.Horizon.Sink studs below WorldClock.tide().Level, so nothing ever shows under the water.
--   Far      untextured, every MeshPart in Config.Horizon.Colors.Far (pale haze silhouette).
--   Ground   primitive fallback block colour when the mesh has no ids (default Sand; the ridge is Grass or Far).
--   Palms / Windows  Detail-tier props snapped onto the mesh surface by a downward ray. Spot U / V are fractions
--            (-1..1) of the built box half width (X) / half depth (Z) in the piece frame (before Yaw); a missed ray
--            skips the prop. Windows face the cove.
--   Tower    far lighthouse (Base tier) snapped at the piece centre, with the blinking Lamp on top.
-- Stacks: lone sea stacks (Detail tier), beach_rock fitted into Config.Horizon.Stack.Size * S, deterministic yaw.
-- Every built footprint must stay outside the walls + ClearMargin, inside the Sea edge - SeaMargin and Ship.Clearance
-- away from the boat circle (checked on the built bounding boxes).

export type ColorKey = "Sand" | "Grass" | "Rock" | "Far"
export type Spot = { U: number, V: number }

export type Piece = {
	Mesh: string,
	X: number,
	Z: number,
	Size: Vector3,
	Yaw: number,
	Far: boolean?,
	Ground: ColorKey?,
	Palms: { Spot }?,
	Windows: { Spot }?,
	Tower: boolean?,
}

export type Island = { Id: string, Pieces: { Piece } }
export type Stack = { X: number, Z: number, S: number }

local Islands: { Island } = {
	{
		Id = "south_atoll",
		Pieces = {
			{
				Mesh = "horizon_atoll",
				X = 80,
				Z = 830,
				Size = Vector3.new(260, 14, 70),
				Yaw = 0,
				Palms = {
					{ U = -0.6, V = 0 },
					{ U = -0.2, V = 0.1 },
					{ U = 0.2, V = -0.1 },
					{ U = 0.6, V = 0 },
				},
			},
		},
	},
	{
		Id = "southeast_isle",
		Pieces = {
			{
				-- Piece -Z faces the cove at yaw 30: palms and the village sit on that beach.
				Mesh = "horizon_island_green",
				X = 480,
				Z = 620,
				Size = Vector3.new(200, 45, 160),
				Yaw = 30,
				Palms = {
					{ U = -0.55, V = -0.7 },
					{ U = -0.05, V = -0.8 },
					{ U = 0.45, V = -0.7 },
				},
				Windows = {
					{ U = -0.3, V = -0.55 },
					{ U = -0.15, V = -0.6 },
					{ U = 0, V = -0.62 },
					{ U = 0.15, V = -0.6 },
					{ U = 0.3, V = -0.55 },
				},
			},
		},
	},
	{
		Id = "southwest_peaks",
		Pieces = {
			{ Mesh = "horizon_island_peaks", X = -600, Z = 600, Size = Vector3.new(240, 80, 190), Yaw = -20, Ground = "Rock" },
		},
	},
	{
		Id = "west_mount",
		Pieces = {
			{ Mesh = "horizon_island_peaks", X = -810, Z = -40, Size = Vector3.new(240, 95, 200), Yaw = 80, Far = true },
		},
	},
	{
		Id = "east_isle",
		Pieces = {
			{ Mesh = "horizon_island_green", X = 800, Z = 120, Size = Vector3.new(160, 36, 128), Yaw = -110 },
		},
	},
	{
		-- Seen from the plots and from the water behind the island.
		Id = "north_far",
		Pieces = {
			{ Mesh = "horizon_island_peaks", X = -200, Z = -790, Size = Vector3.new(260, 60, 210), Yaw = 90, Far = true },
			{ Mesh = "horizon_island_green", X = 60, Z = -780, Size = Vector3.new(180, 40, 144), Yaw = 0, Far = true },
		},
	},
	{
		Id = "lighthouse_islet",
		Pieces = {
			{ Mesh = "horizon_islet", X = 600, Z = 380, Size = Vector3.new(60, 30, 50), Yaw = 0, Ground = "Rock", Tower = true },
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
