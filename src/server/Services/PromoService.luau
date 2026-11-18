--!strict
-- Promo codes (T165). Codes live in Data/Promos (Config.Promos.Codes). RedeemPromo (RemoteFunction) redeems a code
-- once per profile and grants its Rewards, Passes (MonetizationService.grantPromoPass), Products
-- (MonetizationService.applyProductEffect) and opens its own CheckIn strip. ClaimPromoCheckIn claims one strip
-- check-in per UTC day (WorldClock.dayIndex); missed days never reset a strip, it is finished after Days claims.
-- Profile fields: promos [CODE] = os.time() of redeem, promoCheckIns [CODE] = { count, lastDay } (promoPasses is
-- owned by MonetizationService). State "promos": { Redeemed = { [CODE] = true }, CheckIns = { ... } }.
-- T166 welcome card: profile.promoWelcomeSeen; State "promoWelcome" = the Welcome code (first enabled, unexpired row
-- with Welcome = true, alphabetical) while it is not redeemed and the card was not answered, else false.
-- PromoWelcomeSeen (no args) marks the card answered.
-- Temporary (unsaved) profiles are refused: nothing is granted that cannot be saved.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local RewardText = require(Shared:WaitForChild("RewardText"))

local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local Util = require(ServerRoot:WaitForChild("Util"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local MonetizationService = require(script.Parent:WaitForChild("MonetizationService"))

type Profile = { [string]: any }
type Reward = EconomyService.Reward
type CheckIn = { Days: number, Rewards: { Reward }, Title: string }
type Code = {
	Rewards: { Reward }?,
	Passes: { string }?,
	Products: { string }?,
	CheckIn: CheckIn?,
	Welcome: boolean?,
	Expires: number?,
	Enabled: boolean?,
}
type CheckInState = { count: number, lastDay: number }
type Reply = { Ok: boolean, Text: string }

local PR = Config.Promos
local TEXT = PR.Text
local CODES = (PR.Codes :: any) :: { [string]: Code }
local SOURCE = PR.Source
local STATE_KEY = "promos"
local WELCOME_STATE_KEY = "promoWelcome"
local WELCOME_RATE_KEY = "PromoWelcomeSeen"
local REDEEM_RATE_KEY = "RedeemPromo"
local CLAIM_RATE_KEY = "ClaimPromoCheckIn"
local CODE_PATTERN = "^[A-Z0-9]+$"

local PromoService = {}

-- Per code: the valid Store keys (unknown keys are warned once at start and skipped).
local validPasses: { [string]: { string } } = {}
local validProducts: { [string]: { string } } = {}
local passNames: { [string]: string } = {}
local productNames: { [string]: string } = {}

-- Day index the "promos" state was last synced for, per player.
local syncedDay: { [Player]: number } = {}

local finite = Util.finite
local levelOf = Util.finiteLevelOf
local toast = Util.toaster("PromoService")

local function reply(ok: boolean, text: string): Reply
	return { Ok = ok, Text = text }
end

-- Trimmed, uppercased code, or nil when the value cannot be a code (type, length, charset).
local function normalize(raw: any): string?
	if type(raw) ~= "string" or #raw > PR.MaxInputLength then
		return nil
	end
	local code = string.upper((raw:gsub("^%s+", ""):gsub("%s+$", "")))
	if #code < 1 or #code > PR.MaxLength or not string.match(code, CODE_PATTERN) then
		return nil
	end
	return code
end

-- Code row when it exists and is not disabled.
local function codeRow(code: string): Code?
	local row = CODES[code]
	if type(row) ~= "table" or row.Enabled == false then
		return nil
	end
	return row
end

-- CheckIn of a row when it is well-formed (Days a positive whole number, Rewards a table).
local function checkInOf(row: Code?): CheckIn?
	local ci = if row then row.CheckIn else nil
	if type(ci) ~= "table" or not Util.isInt(ci.Days, 1) or type(ci.Rewards) ~= "table" then
		return nil
	end
	return ci
end

-- Profile tables, repaired in place -----------------------------------------------------------------

local function tableField(profile: Profile, field: string): { [any]: any }
	local t = profile[field]
	if type(t) ~= "table" then
		t = {}
		profile[field] = t
	end
	return t
end

local function redeemedOf(profile: Profile): { [string]: number }
	return tableField(profile, "promos") :: any
end

local function checkInsOf(profile: Profile): { [string]: CheckInState }
	return tableField(profile, "promoCheckIns") :: any
end

-- Validates the promo fields of a loaded profile; drops entries of the wrong shape.
local function repair(profile: Profile)
	local redeemed = redeemedOf(profile)
	for code, at in redeemed do
		if type(code) ~= "string" or not finite(at) then
			redeemed[code] = nil
		end
	end
	local passes = tableField(profile, "promoPasses")
	for key, value in passes do
		if type(key) ~= "string" or value ~= true then
			passes[key] = nil
		end
	end
	if type(profile.promoWelcomeSeen) ~= "boolean" then
		profile.promoWelcomeSeen = false
	end
	local checkIns = checkInsOf(profile)
	for code, entry in checkIns do
		if type(code) ~= "string" or type(entry) ~= "table" then
			checkIns[code] = nil
		else
			entry.count = if finite(entry.count) then math.max(0, math.floor(entry.count)) else 0
			entry.lastDay = if finite(entry.lastDay) then math.floor(entry.lastDay) else 0
		end
	end
end

-- Granted-list text ---------------------------------------------------------------------------------

local function grantedText(code: string, row: Code, level: number): string
	local parts: { string } = {}
	if type(row.Rewards) == "table" and #row.Rewards > 0 then
		table.insert(parts, RewardText.list(row.Rewards, level))
	end
	for _, key in validPasses[code] or {} do
		table.insert(parts, passNames[key])
	end
	for _, key in validProducts[code] or {} do
		table.insert(parts, productNames[key])
	end
	local ci = checkInOf(row)
	if ci then
		table.insert(parts, string.format(TEXT.CheckInItem, ci.Title, ci.Days))
	end
	if #parts == 0 then
		return TEXT.SuccessPlain
	end
	return string.format(TEXT.Success, table.concat(parts, TEXT.ListSeparator))
end

-- Redeem --------------------------------------------------------------------------------------------

local function sync(player: Player)
	syncedDay[player] = WorldClock.dayIndex()
	StateService.sync(player, STATE_KEY, WELCOME_STATE_KEY)
end

-- Runs one grant step; an error is warned and never stops the remaining steps (the code is already marked).
local function step(what: string, fn: () -> ())
	local ok, err = pcall(fn)
	if not ok then
		warn(`[PromoService] {what} failed: {tostring(err)}`)
	end
end

local function redeem(player: Player, raw: any): Reply
	if not RateLimit.check(player, REDEEM_RATE_KEY, PR.RedeemInterval) then
		return reply(false, TEXT.TooFast)
	end
	local code = normalize(raw)
	local row = if code then codeRow(code) else nil
	if not code or not row then
		return reply(false, TEXT.Unknown)
	end
	local profile = DataService.get(player)
	if not profile or DataService.isTemporary(player) then
		return reply(false, TEXT.NotSaved)
	end
	local redeemed = redeemedOf(profile)
	if redeemed[code] ~= nil then
		return reply(false, TEXT.AlreadyUsed)
	end
	if finite(row.Expires) and os.time() > (row.Expires :: number) then
		return reply(false, TEXT.Expired)
	end
	-- Mark before granting, with no yield since the AlreadyUsed check: a second call finds the mark.
	redeemed[code] = os.time()

	if type(row.Rewards) == "table" then
		local rewards: { Reward } = row.Rewards
		step(`rewards {code}`, function()
			EconomyService.grantAll(player, rewards, SOURCE)
		end)
	end
	for _, key in validPasses[code] or {} do
		step(`pass {key}`, function()
			MonetizationService.grantPromoPass(player, key)
		end)
	end
	for _, key in validProducts[code] or {} do
		step(`product {key}`, function()
			MonetizationService.applyProductEffect(player, key)
		end)
	end
	if checkInOf(row) then
		checkInsOf(profile)[code] = { count = 0, lastDay = 0 }
	end

	local text = grantedText(code, row, levelOf(profile))
	sync(player)
	DataService.save(player) -- yields; the mark and grants are already in the profile (autosave covers a failure)
	return reply(true, text)
end

local function onRedeem(player: Player, ...: any): Reply
	if select("#", ...) ~= 1 then
		return reply(false, TEXT.Unknown)
	end
	local ok, result = pcall(redeem, player, (...))
	if not ok then
		warn(`[PromoService] redeem failed for {player.Name}: {tostring(result)}`)
		return reply(false, TEXT.Unknown)
	end
	return result
end

-- Check-ins -----------------------------------------------------------------------------------------

-- Nothing yields between the claim checks and the count/lastDay mark, so a second call in the same frame fails.
local function onClaim(player: Player, ...: any)
	if select("#", ...) ~= 1 then
		return
	end
	if not RateLimit.check(player, CLAIM_RATE_KEY, PR.RedeemInterval) then
		return
	end
	local code = normalize((...))
	if not code then
		return
	end
	local profile = DataService.get(player)
	if not profile or redeemedOf(profile)[code] == nil then
		return
	end
	local ci = checkInOf(CODES[code])
	if not ci then
		return
	end
	local checkIns = checkInsOf(profile)
	local entry = checkIns[code]
	if type(entry) ~= "table" then
		-- Redeemed before the code got a CheckIn: start the strip now.
		entry = { count = 0, lastDay = 0 }
		checkIns[code] = entry
	end
	local today = WorldClock.dayIndex()
	if entry.count >= ci.Days or entry.lastDay == today then
		return
	end
	entry.count += 1
	entry.lastDay = today

	EconomyService.grantAll(player, ci.Rewards, SOURCE)
	toast(player, string.format(TEXT.CheckInClaimed, entry.count, ci.Days), "good")
	sync(player)
end

-- State ---------------------------------------------------------------------------------------------

local function provide(_player: Player, profile: Profile): any
	local level = levelOf(profile)
	local today = WorldClock.dayIndex()
	local redeemedOut: { [string]: boolean } = {}
	local codes: { string } = {}
	for code in redeemedOf(profile) do
		if type(code) == "string" then
			redeemedOut[code] = true
			table.insert(codes, code)
		end
	end
	table.sort(codes)

	local checkIns = checkInsOf(profile)
	local strips: { any } = {}
	for _, code in codes do
		local ci = checkInOf(CODES[code])
		local entry = checkIns[code]
		local count = if type(entry) == "table" and finite(entry.count) then entry.count else 0
		local lastDay = if type(entry) == "table" and finite(entry.lastDay) then entry.lastDay else 0
		if ci and count < ci.Days then
			table.insert(strips, {
				Code = code,
				Title = ci.Title,
				Count = count,
				Days = ci.Days,
				CanClaim = lastDay ~= today,
				Rewards = RewardText.list(ci.Rewards, level),
			})
		end
	end
	return { Redeemed = redeemedOut, CheckIns = strips }
end

-- The Welcome code offered by the card: first enabled, unexpired row with Welcome = true (alphabetical), or nil.
local function welcomeCode(): string?
	local codes: { string } = {}
	for code, row in CODES do
		if type(code) == "string" and type(row) == "table" and row.Welcome == true then
			table.insert(codes, code)
		end
	end
	table.sort(codes)
	local now = os.time()
	for _, code in codes do
		local row = codeRow(code)
		if row and not (finite(row.Expires) and now > (row.Expires :: number)) then
			return code
		end
	end
	return nil
end

-- NOTE: "no card" is sent as false, not nil: StateService leaves nil values out of a patch, so a nil would never
-- reach a client that already holds the code (e.g. redeemed from the Store before the card showed).
local function provideWelcome(_player: Player, profile: Profile): any
	if profile.promoWelcomeSeen == true then
		return false
	end
	local code = welcomeCode()
	if code == nil or redeemedOf(profile)[code] ~= nil then
		return false
	end
	return code
end

-- PromoWelcomeSeen: the card was answered (Redeem or Later); it never shows again for this profile.
local function onWelcomeSeen(player: Player, ...: any)
	if select("#", ...) ~= 0 then
		return
	end
	if not RateLimit.check(player, WELCOME_RATE_KEY, PR.WelcomeSeenInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile or profile.promoWelcomeSeen == true then
		return
	end
	profile.promoWelcomeSeen = true
	StateService.sync(player, WELCOME_STATE_KEY)
end

-- Lifecycle -----------------------------------------------------------------------------------------

local function onLoaded(player: Player, profile: Profile)
	if player.Parent ~= Players then
		return
	end
	repair(profile)
	sync(player)
end

-- Re-syncs "promos" at the UTC day rollover so CanClaim flips without a rejoin (LoginService dayLoop pattern).
local function dayLoop()
	while true do
		task.wait(Config.Streak.SyncInterval)
		local today = WorldClock.dayIndex()
		for _, player in Players:GetPlayers() do
			if DataService.get(player) and syncedDay[player] ~= today then
				sync(player)
			end
		end
	end
end

-- Resolves every code's pass / product keys against Config.Store once; unknown keys are warned and skipped.
local function indexCodes()
	local passRows: { [string]: string } = {}
	for _, row in Config.Store.Passes do
		passRows[row.Key] = row.Name
	end
	local productRows: { [string]: string } = {}
	for _, row in Config.Store.Products do
		productRows[row.Key] = row.Name
	end
	local function resolve(code: string, keys: any, names: { [string]: string }, out: { [string]: string }, what: string): { string }
		local list: { string } = {}
		if type(keys) ~= "table" then
			return list
		end
		for _, key in keys do
			local name = if type(key) == "string" then names[key] else nil
			if name then
				out[key] = name
				table.insert(list, key)
			else
				warn(`[PromoService] code {code}: unknown {what} key "{tostring(key)}", skipped`)
			end
		end
		return list
	end
	for code, row in CODES do
		if type(code) ~= "string" or not string.match(code, CODE_PATTERN) or #code > PR.MaxLength then
			warn(`[PromoService] code "{tostring(code)}" is not UPPERCASE A-Z0-9 within MaxLength and can never be redeemed`)
		end
		if type(row) == "table" and type(code) == "string" then
			validPasses[code] = resolve(code, row.Passes, passRows, passNames, "pass")
			validProducts[code] = resolve(code, row.Products, productRows, productNames, "product")
			if row.CheckIn ~= nil and not checkInOf(row) then
				warn(`[PromoService] code {code}: CheckIn needs Days >= 1 and a Rewards table, ignored`)
			end
		end
	end
end

function PromoService.init()
	indexCodes()
	StateService.provide(STATE_KEY, provide)
	StateService.provide(WELCOME_STATE_KEY, provideWelcome)
end

function PromoService.start()
	Remotes.func("RedeemPromo").OnServerInvoke = onRedeem
	Remotes.event("ClaimPromoCheckIn").OnServerEvent:Connect(onClaim)
	Remotes.event("PromoWelcomeSeen").OnServerEvent:Connect(onWelcomeSeen)
	DataService.onLoaded(onLoaded)
	Players.PlayerRemoving:Connect(function(player: Player)
		syncedDay[player] = nil
	end)
	task.spawn(dayLoop)
end

return PromoService
