--!strict
-- Low-graphics kelp cull (T82). The server tags about 45% of the non-hedge kelp stalks with
-- Config.World.KelpDetailTag; below Config.World.Kelp.MinQuality this client hides them through a local
-- Transparency write (hedges, the maze walls, stay). Event driven only: tag added (stalks streaming in), parts
-- streaming into a tagged stalk, and UserGameSettings.SavedQualityLevel changes. No per-frame loop.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Quality = require(Lib:WaitForChild("Quality"))

local TAG: string = Config.World.KelpDetailTag
local K = Config.World.Kelp
local HIDDEN = 1
local SHOWN = 0

local KelpDetail = {}

-- Per tagged stalk: the DescendantAdded connection (parts of a model can stream in after the model itself).
local tracked: { [Instance]: RBXScriptConnection } = {}
local hidden = false
local started = false

local function applyPart(part: BasePart)
	part.Transparency = if hidden then HIDDEN else SHOWN
end

local function apply(inst: Instance)
	if inst:IsA("BasePart") then
		applyPart(inst)
	end
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			applyPart(d)
		end
	end
end

local function track(inst: Instance)
	if tracked[inst] ~= nil then
		return
	end
	tracked[inst] = inst.DescendantAdded:Connect(function(d: Instance)
		if d:IsA("BasePart") then
			applyPart(d)
		end
	end)
	apply(inst)
end

local function untrack(inst: Instance)
	local connection = tracked[inst]
	if connection then
		connection:Disconnect()
		tracked[inst] = nil
	end
end

local function refresh()
	local hide = Quality.level() < K.MinQuality
	if hide == hidden then
		return
	end
	hidden = hide
	for inst in tracked do
		apply(inst)
	end
end

function KelpDetail.start()
	if started then
		return
	end
	started = true
	hidden = Quality.level() < K.MinQuality

	CollectionService:GetInstanceAddedSignal(TAG):Connect(track)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(untrack)
	for _, inst in CollectionService:GetTagged(TAG) do
		track(inst)
	end

	local ok, err = pcall(function()
		local settings = UserSettings():GetService("UserGameSettings")
		settings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(refresh)
	end)
	if not ok then
		warn(`[KelpDetail] graphics level changes not watched: {tostring(err)}`)
	end
end

return KelpDetail
