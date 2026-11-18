--!strict
-- Saved profile shape (GDD 12.9). new() builds fresh tables on every call.

export type Profile = { [string]: any }

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local ProfileTemplate = {}

-- Cove upgrades (T120): owned = { [trackId] = highest owned level index, 0 = none }, shown = { [trackId] = level
-- id or "" (default look) }, one key per Config.CoveUpgradeTracks row.
local function newCove(): { owned: { [string]: number }, shown: { [string]: string } }
	local owned: { [string]: number } = {}
	local shown: { [string]: string } = {}
	for _, track in Config.CoveUpgradeTracks do
		owned[track.Id] = 0
		shown[track.Id] = ""
	end
	return { owned = owned, shown = shown }
end

function ProfileTemplate.new(): Profile
	return {
		v = 1,
		pearls = 0,
		shells = 0,
		xp = 0,
		level = 1,
		upgrades = { bucket = 0, scoop = 0, stride = 0, pool = 0, clam = 0 },
		tideRank = 0, -- T115: cosmetic rank bought after every upgrade is maxed; no stat effect
		glims = {}, -- ["species:variant"] = times caught
		residents = {}, -- array of keys, "" = empty
		pets = { "", "" }, -- T157: pet slots (1 = left, 2 = right), array of keys, "" = empty
		pendingPearls = 0,
		lastAccrue = 0,
		lastSeen = 0,
		rested = 0,
		tools = {
			Owned = { net_trusty = true },
			Equipped = { Net = "net_trusty", Bell = "bell_brass", Wand = "wand_reed" },
		},
		charms = { Owned = {}, Equipped = { "", "" } },
		presets = {}, -- array of { Tools = {...}, Charms = {...} }
		mastery = { Net = 0, Bell = 0, Wand = 0, Care = 0 },
		masteryRank = { Net = 0, Bell = 0, Wand = 0, Care = 0 },
		sets = {}, -- [setId] = true when claimed
		cosmetics = { Owned = {}, Equipped = { Title = "", Trail = "", Bubble = "" } },
		-- Owned: [decorId] = pieces owned (T108; DecorService.decorOf migrates the old [decorId] = true shape).
		-- Dyes (T118): [tostring(spot)] = { c1 = paletteIndex?, c2 = paletteIndex? } (Config.Dye), cleared on item change.
		decor = { Owned = {}, Slots = { "", "", "", "", "", "", "", "" }, Dyes = {} },
		cove = newCove(), -- T120 cove upgrades (PlotService)
		statues = {}, -- T116: ["species:variant"] = true per commissioned Glim statue (placed via decor Slots)
		quests = { day = 0, daily = {}, trio = false, week = 0, weekly = { id = "", p = 0, c = false } }, -- daily: { id, p, c }
		streak = { count = 0, lastDay = 0, weeks = 0 },
		season = { number = -1, stars = 0, free = {}, premium = {}, hasPremium = false },
		social = { day = 0, gifts = {}, splashes = {} }, -- userId strings -> true for today
		boosts = { pearlUntil = 0 },
		stats = { catches = 0, delivered = 0, lit = 0, donations = 0 }, -- donations: lighthouse points bought with pearls (T117)
		purchases = {}, -- [purchaseId] = unix time, every processed receipt (never pruned)
		-- T165 promo codes (PromoService validates the shapes on load): promos [CODE] = os.time() of redeem;
		-- promoPasses [passKey] = true (owned through a code, MonetizationService); promoCheckIns [CODE] = { count, lastDay }.
		promos = {},
		promoPasses = {},
		promoCheckIns = {},
		promoWelcomeSeen = false, -- T166: the welcome code card was answered (Redeem or Later); shown at most once
		abilityCharges = {}, -- [family] = charges (float) at chargesAt; a missing family = full (T80)
		chargesAt = 0, -- workspace:GetServerTimeNow() of the last settle; 0 = never
		tutorial = false,
		telemetry = { steps = {}, sessions = 0, firstSeen = 0 }, -- steps: [tostring(step)] = true once logged
		-- Player volume sliders 0..1 (T54). Old profiles get it (and any missing field) from DataService's deepFill.
		Settings = { Master = Config.Settings.Default, Ambience = Config.Settings.Default },
	}
end

return ProfileTemplate
