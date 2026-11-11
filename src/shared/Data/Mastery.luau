--!strict
-- Mastery (GDD 5.4): tracks Net, Bell, Wand (1 point per catch with that family) and Care (1 point per delivery
-- and per clam collection). Thresholds are total points per rank; Rewards[rank] is granted on reaching that rank.
-- CarePerRank: pool production bonus per Care rank. Pure data.

export type Reward = { Kind: string, Amount: number?, Id: string? }

export type Track = {
	Name: string,
	Rewards: { Reward },
}

export type Mastery = {
	Thresholds: { number },
	CarePerRank: number,
	Tracks: { [string]: Track },
	Order: { string },
}

-- The same reward shape for every track; only the title (rank 3) and trail (rank 5) differ.
local function rewards(title: string, trail: string): { Reward }
	return {
		{ Kind = "Stars", Amount = 5 },
		{ Kind = "PearlsPerLevel", Amount = 40 },
		{ Kind = "Cosmetic", Id = title },
		{ Kind = "Stars", Amount = 10 },
		{ Kind = "Cosmetic", Id = trail },
		{ Kind = "PearlsPerLevel", Amount = 100 },
		{ Kind = "StarShells", Amount = 20 },
		{ Kind = "Stars", Amount = 15 },
		{ Kind = "PearlsPerLevel", Amount = 200 },
		{ Kind = "StarShells", Amount = 50 },
	}
end

local Mastery: Mastery = {
	Thresholds = { 10, 30, 75, 150, 300, 600, 1000, 1500, 2500, 4000 },
	CarePerRank = 0.01,
	Tracks = {
		Net = { Name = "Net Mastery", Rewards = rewards("title_scooper", "trail_net") },
		Bell = { Name = "Bell Mastery", Rewards = rewards("title_charmer", "trail_bell") },
		Wand = { Name = "Wand Mastery", Rewards = rewards("title_bubbler", "trail_wand") },
		Care = { Name = "Care Mastery", Rewards = rewards("title_caretaker", "trail_care") },
	},
	Order = { "Net", "Bell", "Wand", "Care" },
}

return Mastery
