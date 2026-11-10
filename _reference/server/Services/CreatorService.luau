--!strict
-- Creator-only tooling (photo mode flag + showcase commands). Every request is validated against
-- the Creators allow-list (or Studio); everyone else is ignored silently.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Creators = require(Shared:WaitForChild("Creators"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local PlayerStateService = require(script.Parent:WaitForChild("PlayerStateService"))
local StormService = require(script.Parent:WaitForChild("StormService"))
local WorldBuilder = require(script.Parent:WaitForChild("WorldBuilder"))
local ZoneService = require(script.Parent:WaitForChild("ZoneService"))

local CreatorService = {}

local Cfg = Config.PhotoMode
local MAX_ARG_LENGTH = Cfg.MaxArgLength
local MAX_SHARDS = Cfg.MaxShards
local FEEDBACK_COLOR = Cfg.FeedbackColor
local FEEDBACK_SECONDS = Cfg.FeedbackSeconds

local started = false
local lastCall: { [Player]: number } = {}

local function feedback(player: Player, text: string)
	pcall(function()
		Remotes.event("Announce"):FireClient(player, text, FEEDBACK_COLOR, FEEDBACK_SECONDS)
	end)
end

local function resolveZone(arg: any): number?
	if type(arg) == "number" then
		if arg ~= arg or arg % 1 ~= 0 then
			return nil
		end
		return if (Config.Zones :: any)[arg] ~= nil then arg else nil
	end
	if type(arg) ~= "string" or #arg == 0 or #arg > MAX_ARG_LENGTH then
		return nil
	end
	local asNumber = tonumber(arg)
	if asNumber ~= nil then
		return resolveZone(asNumber)
	end
	local needle = string.lower(arg)
	for _, zone in Config.Zones do
		if string.lower(zone.Name) == needle then
			return zone.Id
		end
	end
	for _, zone in Config.Zones do
		if string.find(string.lower(zone.Name), needle, 1, true) then
			return zone.Id
		end
	end
	return nil
end

local function teleport(player: Player, arg: any)
	local zoneId = resolveZone(arg)
	local character = player.Character
	if zoneId == nil or character == nil or not PlayerStateService.isReady(player) then
		return
	end
	-- NOTE: ZoneService ejects players standing on locked islands, so the creator gets the island unlocked.
	PlayerStateService.unlockZone(player, zoneId)
	character:PivotTo(WorldBuilder.getSpawnCFrame(zoneId))
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		root.AssemblyLinearVelocity = Vector3.zero
	end
	feedback(player, "Island: " .. (Config.Zones :: any)[zoneId].Name)
end

local function giveShards(player: Player, arg: any)
	local n = if type(arg) == "string" then tonumber(arg) else arg
	if type(n) ~= "number" or n ~= n or n % 1 ~= 0 or n == 0 or math.abs(n) > MAX_SHARDS then
		return
	end
	-- NOTE: Shards live in the tank (collected shards), so "/shards n" adds to the tank, clamped to TankMax.
	PlayerStateService.setTank(player, PlayerStateService.getTank(player) + n)
	feedback(player, string.format("%+d shards", n))
end

local function fillTank(player: Player, arg: any)
	if arg ~= "full" then
		return
	end
	local tankMax = player:GetAttribute("TankMax")
	if type(tankMax) == "number" then
		PlayerStateService.setTank(player, tankMax)
		feedback(player, "Tank full")
	end
end

local function storm(player: Player, arg: any)
	if arg == "freeze" then
		StormService.setFrozen(not StormService.isFrozen())
		feedback(player, if StormService.isFrozen() then "Storms frozen" else "Storms moving")
		return
	end
	if arg ~= nil and arg ~= "" then
		return
	end
	local zoneId = ZoneService.getLastZone(player)
	if StormService.triggerSupercell(zoneId) then
		feedback(player, "Supercell triggered")
	end
end

local function onRequest(player: Player, cmd: any, arg: any)
	if not Creators.isCreator(player) then
		return
	end
	if type(cmd) ~= "string" or #cmd > MAX_ARG_LENGTH then
		return
	end
	if arg ~= nil and type(arg) ~= "string" and type(arg) ~= "number" and type(arg) ~= "boolean" then
		return
	end

	if cmd == "photo" then
		if type(arg) == "boolean" then
			player:SetAttribute("PhotoMode", arg)
		end
		return
	end

	local now = os.clock()
	if now - (lastCall[player] or -math.huge) < Config.PhotoMode.CommandCooldown then
		return
	end
	lastCall[player] = now

	if cmd == "island" then
		teleport(player, arg)
	elseif cmd == "shards" then
		giveShards(player, arg)
	elseif cmd == "tank" then
		fillTank(player, arg)
	elseif cmd == "storm" then
		storm(player, arg)
	end
end

function CreatorService.init() end

function CreatorService.start()
	if started then
		return
	end
	started = true

	Remotes.event("Creator").OnServerEvent:Connect(function(player: Player, cmd: any, arg: any)
		local ok, err = pcall(onRequest, player, cmd, arg)
		if not ok then
			warn(string.format("[CreatorService] request failed: %s", tostring(err)))
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		lastCall[player] = nil
	end)
end

return CreatorService
