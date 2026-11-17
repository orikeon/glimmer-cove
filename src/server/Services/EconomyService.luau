--!strict
-- Pearls, Star Shells and reward granting (GDD 4.1, 12.3). Server authoritative; balances never go negative.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local Util = require(script.Parent.Parent:WaitForChild("Util"))

local PEARLS_FIELD = "pearls"

-- TelemetryService is required lazily inside report(), pcall-protected and without yielding, so an analytics
-- load failure can never stop this module (and the pearl economy) from loading.
type Telemetry = { economy: (Player, string, boolean, number, string, string?) -> () }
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
	if ok and type(result) == "table" and type((result :: any).economy) == "function" then
		telemetry = result :: any
	else
		telemetryFailed = true
		warn(`[EconomyService] telemetry unavailable: {tostring(result)}`)
	end
	return telemetry
end

export type Reward = { Kind: string, Amount: number?, Id: string? }
type Handler = (player: Player, reward: Reward, source: string) -> ()

local EconomyService = {}

local handlers: { [string]: Handler } = {}

local function balance(profile: { [string]: any }, field: string): number
	local value = profile[field]
	return if type(value) == "number" then value else 0
end

-- Amounts must be finite numbers (NaN / +-inf rejected); fractions are floored to whole units, as callers pass
-- multiplied amounts. Check and deduct run without yielding, so two spends in the same frame cannot overdraw.
local function add(player: Player, field: string, amount: number)
	local profile = DataService.get(player)
	if not profile or not Util.finite(amount) then
		return
	end
	local n = math.floor(amount)
	if n <= 0 then
		return
	end
	profile[field] = balance(profile, field) + n
	StateService.sync(player, field)
end

local function spend(player: Player, field: string, amount: number): boolean
	local profile = DataService.get(player)
	if not profile or not Util.finite(amount) or amount < 0 then
		return false
	end
	local n = math.floor(amount)
	local current = balance(profile, field)
	if current < n then
		return false
	end
	profile[field] = current - n
	StateService.sync(player, field)
	return true
end

local function pearlsOf(player: Player): number
	local profile = DataService.get(player)
	return if profile then balance(profile, PEARLS_FIELD) else 0
end

-- Analytics never affects the balance: reported after the change, pcall-wrapped, detached in TelemetryService.
local function report(player: Player, field: string, isSource: boolean, amount: number, kind: string?)
	if amount <= 0 then
		return
	end
	local service = getTelemetry()
	if not service then
		return
	end
	local transaction = if type(kind) == "string" and kind ~= "" then kind else Config.Telemetry.Transactions.Other
	local ok, err = pcall(service.economy, player, field, isSource, amount, transaction)
	if not ok then
		warn(`[EconomyService] telemetry failed: {tostring(err)}`)
	end
end

function EconomyService.addPearls(player: Player, amount: number, source: string?)
	local before = pearlsOf(player)
	add(player, PEARLS_FIELD, amount)
	report(player, PEARLS_FIELD, true, pearlsOf(player) - before, source)
end

-- reason: transaction type reported to analytics (Config.Telemetry.Transactions), defaults to Other.
function EconomyService.spendPearls(player: Player, amount: number, reason: string?): boolean
	local before = pearlsOf(player)
	local ok = spend(player, PEARLS_FIELD, amount)
	if ok then
		report(player, PEARLS_FIELD, false, before - pearlsOf(player), reason)
	end
	return ok
end

function EconomyService.addShells(player: Player, amount: number, _source: string?)
	add(player, "shells", amount)
end

function EconomyService.spendShells(player: Player, amount: number): boolean
	return spend(player, "shells", amount)
end

-- Marks a known cosmetic row as owned in profile.cosmetics.Owned (GDD 5.6, 12.9). Unknown ids are rejected.
local function grantCosmetic(player: Player, reward: Reward, _source: string)
	local profile = DataService.get(player)
	local id = reward.Id
	if not profile or type(id) ~= "string" then
		return
	end
	local known = false
	for _, row in Config.Cosmetics do
		if row.Id == id then
			known = true
			break
		end
	end
	if not known then
		warn(`[EconomyService] unknown cosmetic id "{id}"`)
		return
	end
	local cosmetics = profile.cosmetics
	if type(cosmetics) ~= "table" then
		cosmetics = { Owned = {}, Equipped = {} }
		profile.cosmetics = cosmetics
	end
	if type(cosmetics.Owned) ~= "table" then
		cosmetics.Owned = {}
	end
	cosmetics.Owned[id] = true
end

function EconomyService.registerKind(kind: string, fn: Handler)
	if handlers[kind] then
		warn(`[EconomyService] handler for kind "{kind}" replaced`)
	end
	handlers[kind] = fn
end

-- True when grant() has a way to deliver this reward (built-in kind, the Cosmetic default or a registered handler).
function EconomyService.canGrant(reward: Reward): boolean
	if type(reward) ~= "table" then
		return false
	end
	local kind = reward.Kind
	if type(kind) ~= "string" then
		return false
	end
	return kind == "Pearls" or kind == "PearlsPerLevel" or kind == "StarShells" or kind == "Cosmetic"
		or handlers[kind] ~= nil
end

function EconomyService.grant(player: Player, reward: Reward, source: string)
	local profile = DataService.get(player)
	if not profile or type(reward) ~= "table" then
		return
	end
	local kind = reward.Kind
	local amount = if type(reward.Amount) == "number" then reward.Amount else 0
	if kind == "Pearls" then
		EconomyService.addPearls(player, amount, source)
	elseif kind == "PearlsPerLevel" then
		local level = if type(profile.level) == "number" then profile.level else 1
		EconomyService.addPearls(player, amount * level, source)
	elseif kind == "StarShells" then
		EconomyService.addShells(player, amount, source)
	else
		local fn = if type(kind) == "string" then handlers[kind] else nil
		if not fn and kind == "Cosmetic" then
			-- Default until a cosmetics service registers its own "Cosmetic" handler.
			fn = grantCosmetic
		end
		if not fn then
			warn(`[EconomyService] no handler for reward kind "{tostring(kind)}" (source {tostring(source)})`)
			return
		end
		local ok, err = pcall(fn, player, reward, source)
		if not ok then
			warn(`[EconomyService] handler "{kind}" failed: {tostring(err)}`)
		end
	end
end

function EconomyService.grantAll(player: Player, rewards: { Reward }, source: string)
	if not DataService.get(player) or type(rewards) ~= "table" then
		return
	end
	for _, reward in rewards do
		EconomyService.grant(player, reward, source)
	end
end

return EconomyService
