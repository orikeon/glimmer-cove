--!strict
-- Zone abilities (GDD 3.7): Dash (Net), Chime (Bell), Updraft (Wand). The ability is chosen by the
-- zone the player stands in; numbers are Config.Abilities scaled by CatchService.toolMods.
local Players = game:GetService("Players")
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

type LureModule = { charm: (node: any, seconds: number) -> () }

local ROOT_NAME = "HumanoidRootPart"
local RATE_KEY = "ability"
local STATE_KEY = "abilities"
local GLIM_KIND = "Glim"
local DASH = "Dash"
local CHIME = "Chime"

local ROWS = (Config.Abilities :: any) :: { [string]: AbilityRow }
local RULES = Config.AbilityRules

local AbilityService = {}

local lastUse: { [Player]: { [string]: number } } = {}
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

local function provideAbilities(player: Player, profile: { [string]: any }): { [string]: any }
	local out: { [string]: any } = {}
	for family in ROWS do
		local nums = AbilityService.numbers(player, family)
		if nums then
			local entry: { [string]: any } = table.clone(nums) :: any
			entry.Unlocked = isUnlocked(profile, family)
			out[family] = entry
		end
	end
	return out
end

function AbilityService.resync(player: Player)
	StateService.sync(player, STATE_KEY)
end

local function chime(root: BasePart, zoneId: string, radius: number, duration: number)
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
			local ok, err = pcall(behaviour.charm, node, duration)
			if not ok then
				warn(`[AbilityService] charm failed: {tostring(err)}`)
			end
		end
	end
end

local function onUseAbility(player: Player)
	if not RateLimit.check(player, RATE_KEY, RULES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local root = rootOf(player)
	if not root then
		return
	end
	local position = root.Position
	local family = ZoneUtil.familyAt(position)
	if not isUnlocked(profile, family) then
		return
	end
	local nums = AbilityService.numbers(player, family)
	if not nums then
		return
	end

	local uses = lastUse[player]
	if not uses then
		if player.Parent ~= Players then
			return
		end
		uses = {}
		lastUse[player] = uses
	end
	local now = os.clock()
	local last = uses[family]
	if last and now - last < nums.Cooldown then
		return
	end
	uses[family] = now

	if nums.Id == DASH then
		if nums.SpeedAdd and nums.Duration then
			StatService.setTempSpeed(player, nums.SpeedAdd, nums.Duration)
		end
	elseif nums.Id == CHIME then
		local zone = ZoneUtil.zoneAt(position)
		if zone and nums.Radius and nums.Duration then
			chime(root, zone.Id, nums.Radius, nums.Duration)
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
end

function AbilityService.init()
	loadLure()
	StateService.provide(STATE_KEY, provideAbilities)
end

function AbilityService.start()
	Remotes.event("UseAbility").OnServerEvent:Connect(onUseAbility)
	Bus.on(function(player: Player, event: string)
		if event == "LevelUp" then
			AbilityService.resync(player)
		end
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastUse[player] = nil
	end)
end

return AbilityService
