--!strict
-- Pets, server core (T157): two pet slots unlocked by game passes (Derived.PetSlots), the SetPet remote,
-- the "pets" state and the Config.Pets.Attribute player attribute. A key is either a resident or a pet,
-- never both: taking a resident as a pet empties its pool slot (CoveService.removeResident), placing a pet
-- in the pool clears its pet slot (CoveService.onSetResident -> onPetCleared callback set here).
-- No bonus (T158), no visuals (T159), no UI.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local ServerRoot = script.Parent.Parent
local Pets = require(ServerRoot:WaitForChild("Pets"))
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local Util = require(ServerRoot:WaitForChild("Util"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local CoveService = require(script.Parent:WaitForChild("CoveService"))

type Profile = { [string]: any }

local STATE_KEY = "pets"
local RATE_SET_PET = "SetPet"
local EMPTY = ""

local PetService = {}

local charConns: { [Player]: RBXScriptConnection } = {}

local function petSlots(player: Player): number
	return math.floor(StatService.get(player).PetSlots)
end

-- Re-publishes the attribute and syncs "pets" (slot count follows Derived.PetSlots).
-- MonetizationService.applyChange calls this after pass changes.
function PetService.refresh(player: Player)
	local profile = DataService.get(player)
	if not profile or player.Parent ~= Players then
		return
	end
	Pets.publish(player, profile, petSlots(player))
	StateService.sync(player, STATE_KEY)
end

local function onSetPet(player: Player, slot: any, key: any)
	-- slot: whole number, range-checked against Derived.PetSlots below; key: "" (empty the slot) or an owned glim key.
	if not Util.isInt(slot) or not Util.isString(key) then
		return
	end
	if not RateLimit.check(player, RATE_SET_PET) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	if slot < 1 or slot > petSlots(player) then
		return
	end
	local pets = Pets.petsOf(profile)
	if pets[slot] == key then
		return
	end
	if key ~= EMPTY then
		if not GlimInfo.valid(key) then
			return
		end
		local glims = if type(profile.glims) == "table" then profile.glims else {}
		if Util.num(glims[key], 0) < 1 then
			return
		end
	end
	-- Close the pool stretch at the old rate before any stat-affecting change.
	CoveService.accrue(player)
	if key ~= EMPTY then
		-- A resident leaves the pool (accrues before/after and syncs "residents"); a pet in the other slot moves here.
		CoveService.removeResident(player, key)
		Pets.clear(profile, key)
	end
	pets[slot] = key
	StatService.recompute(player)
	CoveService.refresh(player)
	PetService.refresh(player)
end

local function onLoaded(player: Player, profile: Profile)
	Pets.petsOf(profile)
	PetService.refresh(player)
end

local function watchPlayer(player: Player)
	if charConns[player] then
		return
	end
	charConns[player] = player.CharacterAdded:Connect(function()
		PetService.refresh(player)
	end)
end

local function onPlayerRemoving(player: Player)
	local conn = charConns[player]
	if conn then
		conn:Disconnect()
		charConns[player] = nil
	end
end

function PetService.init()
	StateService.provide(STATE_KEY, function(player: Player, profile: Profile): any
		return { Slots = petSlots(player), Keys = table.clone(Pets.petsOf(profile)) }
	end)
	CoveService.onPetCleared(PetService.refresh)
end

function PetService.start()
	Remotes.event("SetPet").OnServerEvent:Connect(onSetPet)
	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	DataService.onLoaded(onLoaded)
end

return PetService
