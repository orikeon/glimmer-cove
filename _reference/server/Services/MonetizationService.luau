--!strict
-- Server side of the minimal monetization: one gamepass (DoubleShards) and one developer product (TankBoost).
-- Ids of 0 are disabled: MarketplaceService is never called with them.
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Monetization = require(Shared:WaitForChild("Monetization"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local PlayerStateService = require(script.Parent:WaitForChild("PlayerStateService"))

local MonetizationConfig = Config.Monetization

local OWNS_ATTR = "OwnsDoubleShards"
local BOOST_ATTR = "TankBoostUntil"

local MonetizationService = {}

local ownsPass: { [Player]: boolean } = {} -- cache, filled once per join
local inFlight: { [string]: boolean } = {} -- PurchaseIds currently being processed
local started = false

local function now(): number
	return workspace:GetServerTimeNow()
end

local function applyPass(player: Player, owned: boolean)
	ownsPass[player] = owned
	player:SetAttribute(OWNS_ATTR, owned)
	PlayerStateService.setBonusMult(player, if owned then MonetizationConfig.DoubleShardsMult else 1)
end

local function checkOwnership(player: Player): boolean?
	local passId = Monetization.Passes.DoubleShards
	for attempt = 1, MonetizationConfig.OwnershipRetries do
		local ok, result = pcall(function()
			return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
		end)
		if ok then
			return result == true
		end
		warn(string.format("[MonetizationService] ownership check %d/%d failed for %s: %s", attempt, MonetizationConfig.OwnershipRetries, player.Name, tostring(result)))
		if attempt < MonetizationConfig.OwnershipRetries then
			task.wait(MonetizationConfig.OwnershipBackoff * 2 ^ (attempt - 1))
		end
		if player.Parent ~= Players then
			return nil
		end
	end
	return nil
end

local function onProfileLoaded(player: Player, profile: DataService.Profile)
	if profile.boostUntil > now() then
		player:SetAttribute(BOOST_ATTR, profile.boostUntil)
	else
		player:SetAttribute(BOOST_ATTR, 0)
	end

	if not Monetization.passEnabled() then
		return
	end
	local owned = checkOwnership(player)
	if player.Parent ~= Players then
		return
	end
	if owned ~= nil then
		applyPass(player, owned)
		return
	end
	-- All quick attempts failed: keep retrying in the background with capped backoff until the player leaves.
	task.spawn(function()
		local wait = MonetizationConfig.OwnershipBackoff * 2 ^ MonetizationConfig.OwnershipRetries
		while player.Parent == Players and ownsPass[player] == nil do
			task.wait(math.min(wait, MonetizationConfig.OwnershipBackgroundMaxWait))
			wait *= 2
			if player.Parent ~= Players or ownsPass[player] ~= nil then
				return -- left, or a purchase prompt already resolved it
			end
			local result = checkOwnership(player)
			if player.Parent ~= Players then
				return
			end
			if result ~= nil and ownsPass[player] == nil then
				applyPass(player, result)
				return
			end
		end
	end)
end

-- Collect-value multiplier from the TankBoost timer (1 when inactive).
function MonetizationService.collectMult(player: Player): number
	if not Monetization.productEnabled() then
		return 1
	end
	local profile = DataService.get(player)
	if profile and profile.boostUntil > now() then
		return MonetizationConfig.TankBoostMult
	end
	return 1
end

local function pruneRecords(purchases: { [string]: number }, keep: string)
	local count = 0
	for _ in purchases do
		count += 1
	end
	while count > MonetizationConfig.MaxPurchaseRecords do
		local oldestKey: string? = nil
		local oldestAt = math.huge
		for id, at in purchases do
			if id ~= keep and at < oldestAt then
				oldestKey = id
				oldestAt = at
			end
		end
		if oldestKey == nil then
			break
		end
		purchases[oldestKey] = nil
		count -= 1
	end
end

local function processReceipt(info: { [string]: any }): Enum.ProductPurchaseDecision
	local notYet = Enum.ProductPurchaseDecision.NotProcessedYet
	if not Monetization.productEnabled() or info.ProductId ~= Monetization.Products.TankBoost then
		return notYet
	end
	if type(info.PlayerId) ~= "number" or info.PurchaseId == nil then
		return notYet
	end
	local player = Players:GetPlayerByUserId(info.PlayerId)
	if not player then
		return notYet -- granted on a later retry, when the player is back in the server
	end
	local profile = DataService.get(player)
	if not profile or profile.noSave then
		return notYet -- never grant what we cannot persist
	end

	local key = tostring(info.PurchaseId)
	if inFlight[key] then
		return notYet
	end
	inFlight[key] = true

	local ok, decision = pcall(function(): Enum.ProductPurchaseDecision
		if profile.purchases[key] == nil then
			profile.boostUntil = math.max(now(), profile.boostUntil) + MonetizationConfig.TankBoostSeconds
			profile.purchases[key] = os.time()
			pruneRecords(profile.purchases, key)
		end
		-- Already-recorded ids skip the grant but still must be saved before we confirm.
		player:SetAttribute(BOOST_ATTR, profile.boostUntil)
		if DataService.save(player) then
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end
		return notYet
	end)
	inFlight[key] = nil

	if not ok then
		warn(string.format("[MonetizationService] receipt %s failed: %s", key, tostring(decision)))
		return notYet
	end
	return decision :: Enum.ProductPurchaseDecision
end

function MonetizationService.start()
	if started then
		return
	end
	started = true

	DataService.onLoaded(onProfileLoaded)

	Players.PlayerRemoving:Connect(function(player)
		ownsPass[player] = nil
	end)

	if Monetization.passEnabled() then
		MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player: Player, passId: number, wasPurchased: boolean)
			if passId == Monetization.Passes.DoubleShards and wasPurchased and player.Parent == Players then
				applyPass(player, true)
			end
		end)
	end

	if Monetization.productEnabled() then
		MarketplaceService.ProcessReceipt = processReceipt :: any
	end
end

return MonetizationService
