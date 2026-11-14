--!strict
-- Zone abilities (GDD 3.7): Dash (Net), Chime (Bell), Updraft (Wand). The ability is chosen by the
-- zone the player stands in; numbers are Config.Abilities scaled by CatchService.toolMods.
-- Charges (T80, Config.AbilityCharges): per family a saved float 0..max in profile.abilityCharges (missing = full),
-- valid at profile.chargesAt (server time). One charge = one full effective cooldown of recharge; a catch in a
-- zone of the family refunds RefundFraction of a charge.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local Bus = require(script.Parent.Parent:WaitForChild("Bus"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local CatchService = require(script.Parent:WaitForChild("CatchService"))
local SpawnService = require(script.Parent:WaitForChild("SpawnService"))

type AbilityRow = {
	Id: string,
	Name: string,
	Cooldown: number,
	SpeedAdd: number?,
	Duration: number?,
	Radius: number?,
	Velocity: number?,
}

export type Numbers = {
	Id: string,
	Name: string,
	Cooldown: number,
	SpeedAdd: number?,
	Duration: number?,
	Radius: number?,
	Velocity: number?,
}

type LureModule = { charm: (node: any, seconds: number, origin: Vector3?, userId: number?) -> () }

local ROOT_NAME = "HumanoidRootPart"
local RATE_KEY = "ability"
local STATE_KEY = "abilities"
local GLIM_KIND = "Glim"
local DASH = "Dash"
local CHIME = "Chime"

local ROWS = (Config.Abilities :: any) :: { [string]: AbilityRow }
local RULES = Config.AbilityRules
local CHARGES = Config.AbilityCharges
local CATCH_EVENT = "Catch"
local REFUND_RATE_KEY = "abilityRefund"

local AbilityService = {}

local lure: LureModule? = nil

local function loadLure()
	local nodesFolder = script.Parent.Parent:FindFirstChild("Nodes")
	local moduleScript = if nodesFolder then nodesFolder:FindFirstChild("Lure") else nil
	if not moduleScript or not moduleScript:IsA("ModuleScript") then
		return
	end
	local ok, result = pcall(require, moduleScript)
	if ok and type(result) == "table" and type((result :: any).charm) == "function" then
		lure = result :: any
	else
		warn(`[AbilityService] Lure behaviour unusable: {if ok then "no charm" else tostring(result)}`)
	end
end

local function rootOf(player: Player): BasePart?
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

local function isUnlocked(profile: { [string]: any }, family: string): boolean
	local level = if type(profile.level) == "number" then profile.level else 0
	return level >= ZoneUtil.unlockLevelOfFamily(family)
end

-- Base row of Config.Abilities[family] scaled by the player's tool mods (only fields the row has).
function AbilityService.numbers(player: Player, family: string): Numbers?
	local row = ROWS[family]
	if not row then
		return nil
	end
	local mods = CatchService.toolMods(player, family)
	local out: Numbers = {
		Id = row.Id,
		Name = row.Name,
		Cooldown = row.Cooldown * mods.CooldownMult,
	}
	if row.Radius then
		out.Radius = row.Radius * mods.RadiusMult
	end
	if row.Duration then
		out.Duration = row.Duration * mods.DurationMult
	end
	if row.SpeedAdd then
		out.SpeedAdd = row.SpeedAdd * mods.PowerMult
	end
	if row.Velocity then
		out.Velocity = row.Velocity * mods.PowerMult
	end
	return out
end

-- max(family) = min(Max, Base + count of Levels[family] entries <= profile.level).
function AbilityService.maxCharges(profile: { [string]: any }, family: string): number
	local level = if type(profile.level) == "number" then profile.level else 0
	local count = 0
	local levels = CHARGES.Levels[family]
	if levels then
		for _, need in levels do
			if level >= need then
				count += 1
			end
		end
	end
	return math.min(CHARGES.Max, CHARGES.Base + count)
end

-- Repairs and returns profile.abilityCharges.
local function chargeTable(profile: { [string]: any }): { [string]: any }
	local t = profile.abilityCharges
	if type(t) ~= "table" then
		t = {}
		profile.abilityCharges = t
	end
	return t
end

-- Stored charges of `family` at profile.chargesAt; missing (or invalid) = full.
local function storedCharges(profile: { [string]: any }, family: string, max: number): number
	local value = chargeTable(profile)[family]
	if type(value) ~= "number" or value ~= value then
		return max
	end
	return math.clamp(value, 0, max)
end

local function storeCharges(profile: { [string]: any }, family: string, value: number, max: number)
	chargeTable(profile)[family] = if value >= max - CHARGES.Epsilon then nil else math.max(0, value)
end

local function effectiveCooldown(player: Player, family: string): number
	local nums = AbilityService.numbers(player, family)
	local cooldown = if nums then nums.Cooldown else CHARGES.MinCooldown
	return math.max(CHARGES.MinCooldown, cooldown)
end

-- Applies the recharge since profile.chargesAt at the current tool cooldowns and stamps chargesAt = now.
-- Offline time counts at full speed (wall clock), so a returning player is full.
function AbilityService.settle(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local now = workspace:GetServerTimeNow()
	local at = profile.chargesAt
	local dt = 0
	if type(at) == "number" and at > 0 then
		dt = math.max(0, now - at) -- another server's clock may be behind
	end
	for family in ROWS do
		local max = AbilityService.maxCharges(profile, family)
		local c = storedCharges(profile, family, max)
		if c < max then
			c = math.min(max, c + dt / effectiveCooldown(player, family))
		end
		storeCharges(profile, family, c, max)
	end
	profile.chargesAt = now
end

local function provideAbilities(player: Player, profile: { [string]: any }): { [string]: any }
	AbilityService.settle(player)
	local at = if type(profile.chargesAt) == "number" then profile.chargesAt else workspace:GetServerTimeNow()
	local out: { [string]: any } = {}
	for family in ROWS do
		local nums = AbilityService.numbers(player, family)
		if nums then
			local entry: { [string]: any } = table.clone(nums) :: any
			entry.Unlocked = isUnlocked(profile, family)
			local max = AbilityService.maxCharges(profile, family)
			entry.Charges = math.floor(storedCharges(profile, family, max) * CHARGES.SyncPrecision) / CHARGES.SyncPrecision
			entry.MaxCharges = max
			entry.At = at
			out[family] = entry
		end
	end
	return out
end

function AbilityService.resync(player: Player)
	StateService.sync(player, STATE_KEY)
end

-- T84: the ringer's root position and UserId go to Lure.charm, so charmed Glims face and step towards them.
local function chime(player: Player, root: BasePart, zoneId: string, radius: number, duration: number)
	local behaviour = lure
	if not behaviour then
		return
	end
	local origin = root.Position
	for _, node in SpawnService.nodesInZone(zoneId) do
		if node.Kind ~= GLIM_KIND or not node.Alive then
			continue
		end
		if (node.Part.Position - origin).Magnitude <= radius then
			local ok, err = pcall(behaviour.charm, node, duration, origin, player.UserId)
			if not ok then
				warn(`[AbilityService] charm failed: {tostring(err)}`)
			end
		end
	end
end

-- UseAbility takes no arguments; extra arguments are rejected.
local function onUseAbility(player: Player, ...: any)
	if select("#", ...) > 0 then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	-- Every rejection below re-syncs 'abilities': the client predicts the spend before the server
	-- answers, and the sync clears that prediction so a rejected press leaves no phantom spent charge.
	if not RateLimit.check(player, RATE_KEY, RULES.RateInterval) then
		StateService.sync(player, STATE_KEY)
		return
	end
	local root = rootOf(player)
	if not root then
		StateService.sync(player, STATE_KEY)
		return
	end
	local position = root.Position
	local family = ZoneUtil.familyAt(position)
	if not isUnlocked(profile, family) then
		StateService.sync(player, STATE_KEY)
		return
	end
	local nums = AbilityService.numbers(player, family)
	if not nums then
		StateService.sync(player, STATE_KEY)
		return
	end

	AbilityService.settle(player)
	local max = AbilityService.maxCharges(profile, family)
	local charges = storedCharges(profile, family, max)
	if charges < 1 - CHARGES.Epsilon then
		StateService.sync(player, STATE_KEY)
		return
	end
	storeCharges(profile, family, math.max(0, charges - 1), max)

	if nums.Id == DASH then
		if nums.SpeedAdd and nums.Duration then
			StatService.setTempSpeed(player, nums.SpeedAdd, nums.Duration)
		end
	elseif nums.Id == CHIME then
		local zone = ZoneUtil.zoneAt(position)
		if zone and nums.Radius and nums.Duration then
			chime(player, root, zone.Id, nums.Radius, nums.Duration)
		end
	end
	-- Updraft: no server-side movement, the client sets its own velocity (GDD 3.7).

	local ok, err = pcall(function()
		Remotes.event("AbilityFx"):FireAllClients({
			UserId = player.UserId,
			Ability = nums.Id,
			Position = position,
			Radius = nums.Radius or RULES.FxRadius,
			-- The ring is a quick visual; the charm duration is only used by the server logic above.
			Duration = RULES.FxDuration,
		})
	end)
	if not ok then
		warn(`[AbilityService] AbilityFx failed: {tostring(err)}`)
	end
	Bus.fire(player, "Ability", 1, { Family = family })
	StateService.sync(player, STATE_KEY)
end

-- A catch in a zone of `family` (ctx.Family from CatchService) refunds RefundFraction of a charge, capped at max;
-- lost when already full.
local function onCatch(player: Player, ctx: { [string]: any }?)
	local family = if type(ctx) == "table" then ctx.Family else nil
	if type(family) ~= "string" or not ROWS[family] then
		return
	end
	local profile = DataService.get(player)
	if not profile or not isUnlocked(profile, family) then
		return
	end
	if not RateLimit.check(player, REFUND_RATE_KEY, CHARGES.RefundInterval) then
		return
	end
	AbilityService.settle(player)
	local max = AbilityService.maxCharges(profile, family)
	local charges = storedCharges(profile, family, max)
	if charges >= max - CHARGES.Epsilon then
		return
	end
	storeCharges(profile, family, math.min(max, charges + CHARGES.RefundFraction), max)
	StateService.sync(player, STATE_KEY)
end

-- Reaching a level in Config.AbilityCharges.Levels[family] raises that family's max by 1 (derived in maxCharges)
-- and grants +1 stored charge at once, capped at the new max. profile.level is already final when LevelUp fires,
-- and several levels gained in one addXp fire once each, so this is +1 per reached level, never above the cap.
local function onLevelUp(player: Player, ctx: { [string]: any }?)
	local level = if type(ctx) == "table" then ctx.Level else nil
	if type(level) ~= "number" then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local settled = false
	for family in ROWS do
		local levels = CHARGES.Levels[family]
		if not levels or not table.find(levels, level) then
			continue
		end
		if not settled then
			AbilityService.settle(player)
			settled = true
		end
		local max = AbilityService.maxCharges(profile, family)
		local charges = storedCharges(profile, family, max)
		storeCharges(profile, family, math.min(max, charges + CHARGES.LevelGrant), max)
	end
end

-- Warn-only sanity check of Config.AbilityCharges.Levels.
local function checkChargeLevels()
	for family, levels in CHARGES.Levels do
		if not ROWS[family] then
			warn(`[AbilityService] AbilityCharges.Levels has unknown family '{family}'`)
			continue
		end
		local unlock = ZoneUtil.unlockLevelOfFamily(family)
		for _, need in levels do
			if type(need) ~= "number" or need ~= math.floor(need) or need <= unlock then
				warn(`[AbilityService] AbilityCharges.Levels.{family} entry {tostring(need)} must be a whole number above unlock level {unlock}`)
			end
		end
		if CHARGES.Base + #levels > CHARGES.Max then
			warn(`[AbilityService] AbilityCharges.Levels.{family}: Base {CHARGES.Base} + {#levels} levels exceeds Max {CHARGES.Max}`)
		end
	end
end

function AbilityService.init()
	loadLure()
	checkChargeLevels()
	StateService.provide(STATE_KEY, provideAbilities)
end

function AbilityService.start()
	Remotes.event("UseAbility").OnServerEvent:Connect(onUseAbility)
	Bus.on(function(player: Player, event: string, _amount: number, ctx: { [string]: any }?)
		if event == "LevelUp" then
			onLevelUp(player, ctx)
			AbilityService.resync(player)
		elseif event == CATCH_EVENT then
			onCatch(player, ctx)
		end
	end)
	-- Offline recharge on join; an up to date stamp in the save on leave.
	DataService.onLoaded(function(player: Player, _profile: { [string]: any })
		AbilityService.settle(player)
		StateService.sync(player, STATE_KEY)
	end)
	DataService.onLeaving(function(player: Player, _profile: { [string]: any })
		AbilityService.settle(player)
	end)
end

return AbilityService
