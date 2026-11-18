--!strict
-- Remote names (GDD 12.5). The server creates ReplicatedStorage.Remotes via Remotes.setup();
-- both sides fetch instances through Remotes.event / Remotes.func.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FOLDER_NAME = "Remotes"

local Remotes = {}

-- Server to client RemoteEvents.
Remotes.ServerEvents = table.freeze({
	"StateSync",
	"Toast",
	"Banner",
	"CatchResult",
	"DeliverResult",
	"LevelUp",
	"AbilityFx",
}) :: { string }

-- Client to server RemoteEvents.
Remotes.ClientEvents = table.freeze({
	"BuyUpgrade",
	"BuyTideRank",
	"SetResident",
	"SetPet",
	"GoHome",
	"VisitCove",
	"UseAbility",
	"ClaimQuest",
	"ClaimStreak",
	"ClaimSeasonTier",
	"BuyGear",
	"EquipGear",
	"SavePreset",
	"ApplyPreset",
	"ClaimSet",
	"BuyCosmetic",
	"EquipCosmetic",
	"BuyDecor",
	"BuyMarket",
	"SetDecor",
	"CommissionStatue",
	"DyeDecor",
	"BuyCoveUpgrade",
	"ShowCoveUpgrade",
	"SendGift",
	"WatchAd",
	"TutorialDone",
	"PanelEvent",
	"SetVolume",
	"ClaimPromoCheckIn",
	"PromoWelcomeSeen",
}) :: { string }

-- RemoteFunctions.
Remotes.Functions = table.freeze({
	"GetState",
	"RedeemPromo",
}) :: { string }

local eventNames: { [string]: boolean } = {}
for _, name in Remotes.ServerEvents do
	eventNames[name] = true
end
for _, name in Remotes.ClientEvents do
	eventNames[name] = true
end

local funcNames: { [string]: boolean } = {}
for _, name in Remotes.Functions do
	funcNames[name] = true
end

local function ensure(folder: Folder, name: string, className: string)
	local existing = folder:FindFirstChild(name)
	if existing then
		if existing.ClassName == className then
			return
		end
		existing:Destroy()
	end
	local remote = Instance.new(className)
	remote.Name = name
	remote.Parent = folder
end

-- Server only, idempotent: creates the folder and any missing remotes.
function Remotes.setup()
	assert(RunService:IsServer(), "Remotes.setup() is server only")
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if folder and not folder:IsA("Folder") then
		folder:Destroy()
		folder = nil
	end
	if not folder then
		local created = Instance.new("Folder")
		created.Name = FOLDER_NAME
		created.Parent = ReplicatedStorage
		folder = created
	end
	local f = folder :: Folder
	for name in eventNames do
		ensure(f, name, "RemoteEvent")
	end
	for name in funcNames do
		ensure(f, name, "RemoteFunction")
	end
end

local function getChild(name: string): Instance
	if RunService:IsServer() then
		local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if not folder then
			error(`Remotes folder missing; call Remotes.setup() first (wanted "{name}")`, 3)
		end
		local child = folder:FindFirstChild(name)
		if not child then
			error(`Remote "{name}" missing; call Remotes.setup() first`, 3)
		end
		return child
	end
	local folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
	return folder:WaitForChild(name)
end

function Remotes.event(name: string): RemoteEvent
	if not eventNames[name] then
		error(`Unknown RemoteEvent "{tostring(name)}"`, 2)
	end
	local child = getChild(name)
	if not child:IsA("RemoteEvent") then
		error(`Remote "{name}" is not a RemoteEvent`, 2)
	end
	return child
end

function Remotes.func(name: string): RemoteFunction
	if not funcNames[name] then
		error(`Unknown RemoteFunction "{tostring(name)}"`, 2)
	end
	local child = getChild(name)
	if not child:IsA("RemoteFunction") then
		error(`Remote "{name}" is not a RemoteFunction`, 2)
	end
	return child
end

return Remotes
