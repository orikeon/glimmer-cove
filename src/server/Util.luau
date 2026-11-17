--!strict
-- Small helpers shared by server services: player toasts, number checks, profile level and remote-argument validators.
--
-- Each helper reproduces the copies it replaces exactly. Copies that DIFFER and must keep their own version:
--   levelOf: Util.levelOf only checks `type(level) == "number"` (the Loadout / Mastery / Progress / Stat body);
--            Util.finiteLevelOf also rejects NaN / inf levels (the Login / Quest / Season body).
--   Id checks: LoadoutService's id check is Util.isString (any string up to MaxStringLen); positive-integer id
--            checks (MonetizationService ids, SocialService's userId check) are Util.isInt(v, 1).
--   Non-empty id checks (`#id == 0 or #id > MaxStringLen`) in Cosmetic / Decor / Plot / Quest / Set / Season /
--   Upgrade are Util.isId.
--   num: Util.num keeps +-inf (only NaN / non-numbers fall back), unlike Util.finite; MasteryService.num (default 0,
--        one argument) stays local.
--   CatchService.throttledToast and LighthouseService.toastAll are not plain toasts and stay local.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

export type ToastFn = (player: Player, text: string, kind: string) -> ()

local ROOT_NAME = "HumanoidRootPart"

local Util = {}

-- Fires the Toast remote; a failure is warned as "[<label>] toast failed: ..." (label = calling service).
function Util.toast(player: Player, text: string, kind: string, label: string?)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[{label or "Util"}] toast failed: {tostring(err)}`)
	end
end

-- Fires the Toast remote and ignores any failure without logging (SafetyService's rescue toast).
function Util.toastSilent(player: Player, text: string, kind: string)
	pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
end

-- Returns a toast(player, text, kind) bound to a service label: `local toast = Util.toaster("CatchService")`.
function Util.toaster(label: string): ToastFn
	return function(player: Player, text: string, kind: string)
		Util.toast(player, text, kind, label)
	end
end

-- True for a number that is not NaN and not +/-inf.
function Util.finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- `value` when it is a number that is not NaN (+-inf pass), else `default` (Catch / Cove).
function Util.num(value: any, default: number): number
	return if type(value) == "number" and value == value then value else default
end

-- The character's HumanoidRootPart when it is a BasePart, else nil (Ability / Catch / Cove / Spawn, Nodes Bubble / Lure).
function Util.rootOf(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local root = character:FindFirstChild(ROOT_NAME)
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- profile.level when it is a number, else 1 (also 1 for a nil profile).
function Util.levelOf(profile: { [string]: any }?): number
	local level = if profile then profile.level else nil
	return if type(level) == "number" then level else 1
end

-- profile.level when it is a finite number (not NaN / +-inf), else 1.
function Util.finiteLevelOf(profile: { [string]: any }): number
	return if Util.finite(profile.level) then profile.level else 1
end

-- Repairs profile.stats to a table (a missing one starts as { catches, delivered, lit } = 0) and returns it
-- (Catch / Cove / Lighthouse).
function Util.statsOf(profile: { [string]: any }): { [string]: any }
	if type(profile.stats) ~= "table" then
		profile.stats = { catches = 0, delivered = 0, lit = 0 }
	end
	return profile.stats
end

export type OwnedEquipped = { Owned: { [string]: any }, Equipped: { [any]: any } }

-- Repairs profile[key] to a table with Owned and Equipped tables (GDD 12.9) and returns it
-- (Loadout tools / charms, cosmetics).
function Util.ownedEquipped(profile: { [string]: any }, key: string): OwnedEquipped
	local t = profile[key]
	if type(t) ~= "table" then
		t = {}
		profile[key] = t
	end
	if type(t.Owned) ~= "table" then
		t.Owned = {}
	end
	if type(t.Equipped) ~= "table" then
		t.Equipped = {}
	end
	return t
end

-- Client view of an ownedEquipped table: shallow copies of Owned and Equipped.
function Util.cloneOwnedEquipped(t: OwnedEquipped): { [string]: any }
	return { Owned = table.clone(t.Owned), Equipped = table.clone(t.Equipped) }
end

-- Remote argument: a string of at most maxLen bytes (default Config.Remote.MaxStringLen); empty allowed.
function Util.isString(v: any, maxLen: number?): boolean
	return typeof(v) == "string" and #v <= (maxLen or Config.Remote.MaxStringLen)
end

-- Remote argument: a non-empty string of at most Config.Remote.MaxStringLen bytes.
function Util.isId(v: any): boolean
	return Util.isString(v) and #v > 0
end

-- Remote argument: a finite whole number, optionally within [min, max].
function Util.isInt(v: any, min: number?, max: number?): boolean
	if not Util.finite(v) or v % 1 ~= 0 then
		return false
	end
	return (min == nil or v >= min) and (max == nil or v <= max)
end

return Util
