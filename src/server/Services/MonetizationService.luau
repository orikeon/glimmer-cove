--!strict
-- Monetization (GDD 13, 15): game passes, developer products, the Roblox Premium perk and the optional
-- rewarded ad. Rows live in Config.Store; an Id of 0 disables a row and MarketplaceService / AdService are
-- never called with it. Every effect is fixed and deterministic: no odds, nothing random (GDD 15 rule 3).
-- Pass and Premium perks reach gameplay only through the "passes" StatService source and EconomyService grants.
local AdService = game:GetService("AdService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local Util = require(ServerRoot:WaitForChild("Util"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local CoveService = require(script.Parent:WaitForChild("CoveService"))
local PetService = require(script.Parent:WaitForChild("PetService"))
local LighthouseService = require(script.Parent:WaitForChild("LighthouseService"))
local SeasonService = require(script.Parent:WaitForChild("SeasonService"))

type Profile = { [string]: any }
type Row = { Key: string, Id: number, Price: number, Name: string, Line: string, Contents: { string }, Grants: { EconomyService.Reward }? }

local M = Config.Monetization
local ADS = M.RewardedAds
local PASSES = (Config.Store.Passes :: any) :: { Row }
local PRODUCTS = (Config.Store.Products :: any) :: { Row }

local SOURCE_PASS = "pass"
local SOURCE_PREMIUM = "premium"
local SOURCE_STORE = "store"
local GLOW_REASON = "bell"
local AD_RATE_KEY = "ad"

local KEY_KEEPER = "keeper"
local KEY_BIG_BUCKET = "big_bucket"
local KEY_LOADOUT_PRO = "loadout_pro"
local KEY_SNACK = "tide_snack"
local KEY_BELL = "glow_bell"
local KEY_POUCH = "star_pouch"
local KEY_SEASON = "season_premium"

-- Profile field of the reported analytics currency (Config.Telemetry.CurrencyByField entry equal to Currency).
local PEARLS_FIELD: string? = nil
for field, currency in Config.Telemetry.CurrencyByField :: { [string]: string } do
	if currency == Config.Telemetry.Currency then
		PEARLS_FIELD = field
		break
	end
end

-- Store funnel telemetry (T52). Required lazily and pcall-protected so an analytics failure can never stop
-- purchases from loading or granting; calls are pcall-wrapped and never yield (TelemetryService detaches them).
type Telemetry = {
	storePrompt: (Player, string) -> (),
	storePurchased: (Player, string, number?) -> (),
}
local telemetry: Telemetry? = nil
local telemetryFailed = false

local function getTelemetry(): Telemetry?
	if telemetry or telemetryFailed then
		return telemetry
	end
	local moduleScript = script.Parent:FindFirstChild("TelemetryService")
	if not moduleScript or not moduleScript:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, moduleScript)
	if ok and type(result) == "table" and type((result :: any).storePrompt) == "function"
		and type((result :: any).storePurchased) == "function" then
		telemetry = result :: any
	else
		telemetryFailed = true
		warn(`[MonetizationService] telemetry unavailable: {tostring(result)}`)
	end
	return telemetry
end

local function reportPrompt(player: Player, sku: string)
	local service = getTelemetry()
	if not service then
		return
	end
	local ok, err = pcall(service.storePrompt, player, sku)
	if not ok then
		warn(`[MonetizationService] telemetry failed: {tostring(err)}`)
	end
end

-- pearls: pearls the grant added (for the IAP economy Source; ignored when 0).
local function reportPurchased(player: Player, sku: string, pearls: number)
	local service = getTelemetry()
	if not service then
		return
	end
	local ok, err = pcall(service.storePurchased, player, sku, pearls)
	if not ok then
		warn(`[MonetizationService] telemetry failed: {tostring(err)}`)
	end
end

local MonetizationService = {}

local owned: { [Player]: { [string]: boolean } } = {} -- session cache of owned pass keys
local loadedPlayers: { [Player]: boolean } = {}
local inFlight: { [string]: boolean } = {} -- PurchaseIds currently being processed
-- Telemetry only: os.clock() when a rewarded ad was started for the player. A ProductKey receipt that arrives
-- within ADS.PendingWindow is the ad reward and stays out of the Store funnel; real Store buys of the same
-- product are still reported.
local pendingAd: { [Player]: number } = {}

local function adPending(player: Player): boolean
	local started = pendingAd[player]
	if started == nil then
		return false
	end
	if os.clock() - started > ADS.PendingWindow then
		pendingAd[player] = nil
		return false
	end
	return true
end

-- Helpers -------------------------------------------------------------------------------------------

local toast = Util.toaster("MonetizationService")

-- Marketplace ids and UserIds are checked with Util.isInt(id, 1) (a positive whole number), so a disabled
-- row's Id 0 is never valid.
local function rowByKey(rows: { Row }, key: string): Row?
	for _, row in rows do
		if row.Key == key then
			return row
		end
	end
	return nil
end

-- Only enabled rows (Id ~= 0) can ever match: a valid id is never 0.
local function rowById(rows: { Row }, id: any): Row?
	if not Util.isInt(id, 1) then
		return nil
	end
	for _, row in rows do
		if row.Id == id then
			return row
		end
	end
	return nil
end

local function ownedOf(player: Player): { [string]: boolean }
	local t = owned[player]
	if not t then
		t = {}
		owned[player] = t
	end
	return t
end

local function pearlsOf(player: Player): number
	local field = PEARLS_FIELD
	local profile = DataService.get(player)
	local value = if profile and field then profile[field] else nil
	return if type(value) == "number" then value else 0
end

local function isPremium(player: Player): boolean
	return player.MembershipType == Enum.MembershipType.Premium
end

local function adProductId(): number
	local row = rowByKey(PRODUCTS, ADS.ProductKey)
	return if row and Util.isInt(row.Id, 1) then row.Id else 0
end

local function adsEnabled(): boolean
	return ADS.Enabled == true and adProductId() ~= 0
end

-- Stats changed: recompute (syncs "stats"), push pool rate/cap and the pass state.
local function applyChange(player: Player)
	if player.Parent ~= Players or not DataService.get(player) then
		return
	end
	StatService.recompute(player)
	CoveService.refresh(player)
	PetService.refresh(player) -- T157: pet slot count follows the pet passes
	StateService.sync(player, "passes")
end

-- Passes --------------------------------------------------------------------------------------------

local function grantPass(player: Player, row: Row)
	ownedOf(player)[row.Key] = true
	if loadedPlayers[player] then
		EconomyService.grantAll(player, row.Grants or {}, SOURCE_PASS)
	end
end

-- Returns true/false when the check succeeded, nil when every attempt failed or the player left. Yields.
local function checkOwnership(player: Player, row: Row): boolean?
	for attempt = 1, M.OwnershipRetries do
		local ok, result = pcall(function(): any
			return MarketplaceService:UserOwnsGamePassAsync(player.UserId, row.Id)
		end)
		if ok then
			return result == true
		end
		warn(`[MonetizationService] ownership check {row.Key} {attempt}/{M.OwnershipRetries} failed for {player.Name}: {tostring(result)}`)
		if player.Parent ~= Players then
			return nil
		end
		if attempt < M.OwnershipRetries then
			task.wait(M.OwnershipBackoff * M.OwnershipBackoffFactor ^ (attempt - 1))
			if player.Parent ~= Players then
				return nil
			end
		end
	end
	return nil
end

local function checkAllPasses(player: Player)
	local changed = false
	for _, row in PASSES do
		if not Util.isInt(row.Id, 1) then
			continue -- disabled: never call MarketplaceService with id 0
		end
		if ownedOf(player)[row.Key] then
			continue -- already applied (e.g. bought during the check)
		end
		local result = checkOwnership(player, row)
		if player.Parent ~= Players then
			return
		end
		if result == true and not ownedOf(player)[row.Key] then
			grantPass(player, row)
			changed = true
		end
	end
	if changed then
		applyChange(player)
	end
end

-- NOTE: pass and product prompts are opened by the client (StorePanel), so the server cannot log 'PromptShown'
-- right before them. It is logged at the first server-side signal of a prompt instead: its Finished event.
local function onPassPurchaseFinished(player: Player, passId: number, wasPurchased: boolean)
	if player.Parent ~= Players then
		return
	end
	local row = rowById(PASSES, passId)
	if row then
		reportPrompt(player, row.Key)
	end
	if not wasPurchased or not row then
		return
	end
	if ownedOf(player)[row.Key] then
		reportPurchased(player, row.Key, 0)
		return
	end
	local before = pearlsOf(player)
	grantPass(player, row)
	applyChange(player)
	reportPurchased(player, row.Key, pearlsOf(player) - before)
end

-- Telemetry only: grants happen in processReceipt. See the NOTE above onPassPurchaseFinished.
local function onProductPromptFinished(userId: number, productId: number, _isPurchased: boolean)
	if not Util.isInt(userId, 1) then
		return
	end
	local player = Players:GetPlayerByUserId(userId)
	local row = rowById(PRODUCTS, productId)
	if player and row and not (row.Key == ADS.ProductKey and adPending(player)) then
		reportPrompt(player, row.Key)
	end
end

function MonetizationService.hasPass(player: Player, key: string): boolean
	local t = owned[player]
	return t ~= nil and t[key] == true
end

-- T165 promo codes: owns the Store pass with this Key through the profile (any Id, including 0: MarketplaceService
-- is never asked about it). Records profile.promoPasses[key] so onLoaded restores it after a rejoin. No-op when the
-- pass is already owned. Returns false for an unknown key or a missing profile.
function MonetizationService.grantPromoPass(player: Player, key: string): boolean
	local row = rowByKey(PASSES, key)
	local profile = DataService.get(player)
	if not row or not profile then
		return false
	end
	if ownedOf(player)[key] then
		return true
	end
	if type(profile.promoPasses) ~= "table" then
		profile.promoPasses = {}
	end
	profile.promoPasses[key] = true
	grantPass(player, row)
	applyChange(player)
	return true
end

-- Premium -------------------------------------------------------------------------------------------

local function grantPremiumPerk(player: Player)
	if isPremium(player) and loadedPlayers[player] then
		EconomyService.grant(player, { Kind = "Cosmetic", Id = M.PremiumBubble }, SOURCE_PREMIUM)
	end
end

local function onMembershipChanged(player: Player)
	if not loadedPlayers[player] then
		return -- onLoaded handles it
	end
	grantPremiumPerk(player)
	applyChange(player)
end

-- Load / leave --------------------------------------------------------------------------------------

-- DataService runs onLoaded callbacks in their own thread, so the yielding ownership checks stay off the main thread.
local function onLoaded(player: Player, profile: Profile)
	if player.Parent ~= Players then
		return
	end
	loadedPlayers[player] = true
	-- T165: passes owned through a promo code count as owned before the Roblox checks (which then skip them);
	-- their Grants are applied by the preOwned loop below like any pass owned before the load.
	local promoPasses = profile.promoPasses
	if type(promoPasses) == "table" then
		for key, value in promoPasses do
			if value == true and type(key) == "string" and rowByKey(PASSES, key) then
				ownedOf(player)[key] = true
			end
		end
	end
	-- Passes bought before the profile finished loading: apply their grants now.
	local preOwned = false
	for _, row in PASSES do
		if ownedOf(player)[row.Key] then
			EconomyService.grantAll(player, row.Grants or {}, SOURCE_PASS)
			preOwned = true
		end
	end
	grantPremiumPerk(player)
	if preOwned or isPremium(player) then
		applyChange(player)
	else
		StateService.sync(player, "passes")
	end
	checkAllPasses(player)
end

local function onPlayerRemoving(player: Player)
	owned[player] = nil
	loadedPlayers[player] = nil
	pendingAd[player] = nil
end

-- Products ------------------------------------------------------------------------------------------

-- Applies the fixed effect of one product. Returns false for a key this service does not know.
local function grantProduct(player: Player, profile: Profile, row: Row): boolean
	local key = row.Key
	if key == KEY_SNACK then
		-- Close the un-boosted stretch at the old rate first, then accrue again to publish the boosted rate.
		CoveService.accrue(player)
		local boosts = profile.boosts
		if type(boosts) ~= "table" then
			boosts = { pearlUntil = 0 }
			profile.boosts = boosts
		end
		local current = if type(boosts.pearlUntil) == "number" then boosts.pearlUntil else 0
		boosts.pearlUntil = math.max(os.time(), current) + M.SnackSeconds
		CoveService.accrue(player)
		StateService.sync(player, "boosts")
		return true
	elseif key == KEY_BELL then
		LighthouseService.startGlow(M.BellSeconds, GLOW_REASON)
		local banner = M.BellBanner
		local name = player.DisplayName
		local title = banner.Title:gsub("{name}", function()
			return name
		end)
		local ok, err = pcall(function()
			Remotes.event("Banner"):FireAllClients({
				Title = title,
				Text = banner.Text,
				Color = banner.Color,
				Duration = banner.Duration,
			})
		end)
		if not ok then
			warn(`[MonetizationService] banner failed: {tostring(err)}`)
		end
		return true
	elseif key == KEY_POUCH then
		EconomyService.addShells(player, M.PouchShells, SOURCE_STORE)
		return true
	elseif key == KEY_SEASON then
		SeasonService.setPremium(player)
		return true
	end
	return false
end

-- T165 promo codes: applies the effect of the Store product with this Key once, through grantProduct. Not a
-- purchase: no receipt record, no telemetry. Returns false for an unknown key or a missing profile.
function MonetizationService.applyProductEffect(player: Player, key: string): boolean
	local row = rowByKey(PRODUCTS, key)
	local profile = DataService.get(player)
	if not row or not profile then
		return false
	end
	return grantProduct(player, profile, row)
end

-- Idempotent through profile.purchases: a PurchaseId is granted once and its record is never pruned, because
-- Roblox redelivers an unconfirmed receipt with no upper time bound (records are ~50 bytes each).
-- PurchaseGranted is returned only after the record and the effect are saved; until then Roblox redelivers.
local function processReceipt(info: { [string]: any }): Enum.ProductPurchaseDecision
	local notYet = Enum.ProductPurchaseDecision.NotProcessedYet
	local claimed: string? = nil -- PurchaseId this call holds in inFlight
	local ok, decision = pcall(function(): Enum.ProductPurchaseDecision
		if type(info) ~= "table" then
			return notYet
		end
		local row = rowById(PRODUCTS, info.ProductId)
		if not row then
			return notYet
		end
		if not Util.isInt(info.PlayerId, 1) or info.PurchaseId == nil then
			return notYet
		end
		local player = Players:GetPlayerByUserId(info.PlayerId)
		if not player or player.Parent ~= Players then
			return notYet -- Roblox retries when the player is back in a server
		end
		local profile = DataService.get(player)
		if not profile or DataService.isTemporary(player) then
			return notYet -- never grant what cannot be saved
		end
		if type(profile.purchases) ~= "table" then
			profile.purchases = {}
		end
		local purchases = profile.purchases :: { [string]: number }
		local purchaseId = tostring(info.PurchaseId)
		if inFlight[purchaseId] then
			return notYet
		end
		inFlight[purchaseId] = true
		claimed = purchaseId
		if purchases[purchaseId] == nil then
			-- Record before granting: if the grant mutates state and then errors, a Roblox retry finds the
			-- record and skips the grant instead of applying a partial effect a second time.
			purchases[purchaseId] = os.time()
			local pearlsBefore = pearlsOf(player)
			local grantOk, granted = pcall(grantProduct, player, profile, row)
			if grantOk and not granted then
				-- Unknown key: nothing was applied, so drop the record and let Roblox retry later.
				purchases[purchaseId] = nil
				return notYet
			end
			if not grantOk then
				-- NOTE: the grant failed part-way; the receipt stays recorded so it is never applied twice. The record
				-- (and any partial effect) is saved now so another server sees it too; this call is not confirmed, the
				-- redelivery finds the record, skips the grant and confirms after the save below.
				warn(`[MonetizationService] grant failed for {purchaseId}: {tostring(granted)}`)
				DataService.save(player)
				return notYet
			elseif row.Key == ADS.ProductKey and adPending(player) then
				-- Rewarded-ad grant, not a Store purchase: consume the record and keep it out of the Store funnel.
				pendingAd[player] = nil
			else
				reportPurchased(player, row.Key, pearlsOf(player) - pearlsBefore)
			end
		end
		-- An already-recorded receipt skips the grant but is saved again: its earlier save may have failed.
		if DataService.save(player) then
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end
		return notYet
	end)
	if claimed then
		inFlight[claimed] = nil
	end
	if not ok then
		warn(`[MonetizationService] receipt failed: {tostring(decision)}`)
		return notYet
	end
	return decision :: Enum.ProductPurchaseDecision
end

-- Rewarded ad ---------------------------------------------------------------------------------------

-- Player-initiated, fixed developer product; the reward itself arrives through ProcessReceipt (GDD 15 rule 9).
local function onWatchAd(player: Player)
	if not adsEnabled() then
		return
	end
	if not DataService.get(player) then
		return
	end
	if not RateLimit.check(player, AD_RATE_KEY, ADS.Cooldown) then
		return
	end
	local productId = adProductId()
	-- Set before the ad shows: its receipt can arrive while ShowRewardedVideoAdAsync is still yielding.
	-- NOTE: a reward receipt redelivered after the window (e.g. on rejoin) is counted as a Store purchase.
	pendingAd[player] = os.clock()
	local ok, result = pcall(function(): any
		local reward = (AdService :: any):CreateAdRewardFromDevProductId(productId)
		return (AdService :: any):ShowRewardedVideoAdAsync(player, reward)
	end)
	if player.Parent ~= Players then
		return
	end
	if not ok or result ~= Enum.ShowAdResult.ShowCompleted then
		pendingAd[player] = nil -- no reward receipt follows
		toast(player, M.NoAdText, "info")
	end
end

-- State ---------------------------------------------------------------------------------------------

local function providePasses(player: Player, _profile: Profile): any
	local out: { [string]: boolean } = {}
	local t = owned[player]
	if t then
		for key in t do
			out[key] = true
		end
	end
	return out
end

local function provideBoosts(_player: Player, profile: Profile): any
	local boosts = profile.boosts
	local pearlUntil = if type(boosts) == "table" and type(boosts.pearlUntil) == "number" then boosts.pearlUntil else 0
	return { PearlUntil = pearlUntil }
end

local function provideStore(_player: Player, _profile: Profile): any
	return { AdsEnabled = adsEnabled() }
end

-- Lifecycle -----------------------------------------------------------------------------------------

function MonetizationService.init()
	StateService.provide("passes", providePasses)
	StateService.provide("boosts", provideBoosts)
	StateService.provide("store", provideStore)
	StatService.addSource("passes", function(player: Player, _profile: Profile, d: StatService.Derived)
		if MonetizationService.hasPass(player, KEY_KEEPER) then
			d.AutoCollect = true
			d.ClamCapMinutes *= M.KeeperClamMult
		end
		if MonetizationService.hasPass(player, KEY_BIG_BUCKET) then
			d.BucketCap += M.BigBucketAdd
		end
		if MonetizationService.hasPass(player, KEY_LOADOUT_PRO) then
			d.PresetSlots += M.LoadoutProPresets
		end
		if isPremium(player) then
			d.PoolMult *= M.PremiumPoolMult
		end
		-- T157: each owned pet pass adds one slot (counted: the first owned slot is slot 1, left).
		local petPasses = 0
		for _, key in Config.Pets.PassKeys do
			if MonetizationService.hasPass(player, key) then
				petPasses += 1
			end
		end
		d.PetSlots = math.min(d.PetSlots + petPasses, Config.Pets.MaxSlots)
	end)
end

function MonetizationService.start()
	MarketplaceService.ProcessReceipt = processReceipt :: any
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(onPassPurchaseFinished)
	-- Deprecated event, used for telemetry only; pcall so its removal can never break start().
	local connected, connectErr = pcall(function()
		local market: any = MarketplaceService
		market.PromptProductPurchaseFinished:Connect(onProductPromptFinished)
	end)
	if not connected then
		warn(`[MonetizationService] product prompt telemetry unavailable: {tostring(connectErr)}`)
	end
	Players.PlayerMembershipChanged:Connect(onMembershipChanged)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	Remotes.event("WatchAd").OnServerEvent:Connect(onWatchAd)
	DataService.onLoaded(onLoaded)
end

return MonetizationService
