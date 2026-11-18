--!strict
-- Promo codes (T165). Pure data, no requires. Read through Config.Promos.Codes, never directly.
-- Rows are keyed by the code, written in UPPERCASE with only A-Z and 0-9 (players may type any case; the server
-- trims spaces and uppercases before the lookup). A code is redeemed once per player (per universe: Staging and
-- Live each have their own DataStore). Codes are not tied to store ids: a pass granted here works even where the
-- pass Id / StagingId is 0, ownership is kept in the profile (promoPasses).
--
-- Row = {
--   Rewards: { Reward }?   -- EconomyService kinds, same shape as Config.Streak.Days entries:
--                          -- { Kind = "Pearls" | "PearlsPerLevel" | "StarShells" | "Stars" | "Xp" | "Cosmetic"
--                          --   | "Decor" | "Charm" | "Tool", Amount = number?, Id = string? }
--   Passes: { string }?    -- Config.Store.Passes Key list (e.g. "big_bucket"); granted for good, like a bought pass
--   Products: { string }?  -- Config.Store.Products Key list (boosts, e.g. "tide_snack"); each applied once on redeem
--   CheckIn: {             -- own daily check-in strip, shown next to the login streak in Goals -> Today
--     Days: number,        --   number of check-ins; one per UTC day (WorldClock.dayIndex); missed days never
--                          --   break it, it just waits; finished (and hidden) after Days claims
--     Rewards: { Reward }, --   granted on every check-in
--     Title: string,       --   strip title
--   }?
--   Welcome: boolean?      -- offered once to every profile that has not redeemed it (PromoWelcome card, T166);
--                          -- the first enabled, unexpired Welcome row in alphabetical code order is used
--   Expires: number?       -- os.time() after which redeeming says the code expired (redeemed strips keep working)
--   Enabled: boolean?      -- false = the code is treated as unknown
-- }
--
-- Unknown pass / product keys are warned once when the server starts and skipped.
--
-- Example (commented out, not active):
--   EXAMPLE = {
--     Rewards = { { Kind = "Pearls", Amount = 500 }, { Kind = "StarShells", Amount = 25 } },
--     Passes = { "big_bucket" },
--     Products = { "tide_snack" },
--     CheckIn = { Days = 5, Title = "Example gift", Rewards = { { Kind = "PearlsPerLevel", Amount = 20 } } },
--     Welcome = false,
--     Expires = 1798761600, -- 2027-01-01 00:00 UTC
--   },

export type Reward = { Kind: string, Amount: number?, Id: string? }

export type CheckIn = { Days: number, Rewards: { Reward }, Title: string }

export type Row = {
	Rewards: { Reward }?,
	Passes: { string }?,
	Products: { string }?,
	CheckIn: CheckIn?,
	Welcome: boolean?,
	Expires: number?,
	Enabled: boolean?,
}

local Codes: { [string]: Row } = {
	-- Launch code (T166): 7 daily check-ins of 10 Star Shells, offered to new players by the welcome card.
	-- No Expires for now; Reign can add one (os.time() in UTC, e.g. Expires = 1798761600 for 2027-01-01) to stop
	-- new redeems and the welcome card. Strips already redeemed keep working after it.
	RELEASE = {
		CheckIn = { Days = 7, Title = "Launch week gift", Rewards = { { Kind = "StarShells", Amount = 10 } } },
		Welcome = true,
	},
}

return {
	Codes = Codes,
}
