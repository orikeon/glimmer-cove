--!strict
-- Lure node behaviour (GDD 3.4, Kelp Shallows): a visible, shy Glim caught with a hold prompt.
-- If a player stays within Config.Lure.FleeRadius for Config.Lure.FleeDelay while the node is not charmed,
-- it darts to another point of its area at least Config.Lure.SafeDistance from every player.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Glims = require(Shared:WaitForChild("Data"):WaitForChild("Glims"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local CatchService = require(script.Parent.Parent:WaitForChild("Services"):WaitForChild("CatchService"))

local ACTION_TEXT = "Scoop"
local ROOT_NAME = "HumanoidRootPart"
local CHARMED_ATTR = "Charmed"

type LureState = {
	CharmedUntil: number?,
	NearSince: number?,
}

-- Node contract from SpawnService (GDD 12.3); only the fields read here are typed.
type Node = {
	Part: BasePart,
	Alive: boolean,
	Area: any,
	SpeciesId: string?,
	State: any,
	[string]: any,
}

local Lure = {}

Lure.Kind = "Glim"
Lure.Visible = true

-- NOTE: SpawnService initialises node.State to the string "Idle"; Lure keeps its per-node data
-- (CharmedUntil, NearSince) in a table, so the string is replaced on first use.
local function stateOf(node: Node): LureState
	if type(node.State) ~= "table" then
		node.State = {}
	end
	return node.State :: LureState
end

local function anyPlayerNear(position: Vector3, radius: number): boolean
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character then character:FindFirstChild(ROOT_NAME) else nil
		if root and root:IsA("BasePart") then
			local offset = root.Position - position
			if Vector2.new(offset.X, offset.Z).Magnitude <= radius then
				return true
			end
		end
	end
	return false
end

function Lure.create(node: Node)
	stateOf(node)
	local species = if node.SpeciesId then Glims.ById[node.SpeciesId] else nil

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = ACTION_TEXT
	prompt.ObjectText = if species then species.Name else ""
	prompt.HoldDuration = Config.Base.HoldTime
	prompt.MaxActivationDistance = Config.Lure.PromptDistance
	prompt.RequiresLineOfSight = false
	-- The connection dies with the prompt when SpawnService destroys the anchor Part.
	prompt.Triggered:Connect(function(player: Player)
		if not node.Alive then
			return
		end
		CatchService.tryCatch(player, node :: any)
	end)
	prompt.Parent = node.Part
end

function Lure.step(node: Node, _dt: number)
	if not node.Alive then
		return
	end
	local state = stateOf(node)
	local now = os.clock()

	local charmedUntil = state.CharmedUntil
	if charmedUntil then
		if now >= charmedUntil then
			state.CharmedUntil = nil
			node.Part:SetAttribute(CHARMED_ATTR, false)
		else
			return
		end
	end

	local L = Config.Lure
	local part = node.Part
	if not anyPlayerNear(part.Position, L.FleeRadius) then
		state.NearSince = nil
		return
	end

	local nearSince = state.NearSince
	if not nearSince then
		state.NearSince = now
		return
	end
	if now - nearSince < L.FleeDelay then
		return
	end

	-- Lazy require: SpawnService requires this module at start, so a top-level require would cycle.
	local SpawnService = require(script.Parent.Parent.Services.SpawnService) :: any
	local point: Vector3? = SpawnService.randomPoint(node.Area, L.SafeDistance, ZoneUtil.nodeHalfHeight(Lure.Kind), Lure.Kind)
	if point then
		-- randomPoint already rests the Glim on the downward map ray at the new X/Z, the same height a fresh
		-- spawn gets (T71). moveTo writes it together with the RestY attribute; the old Position + settle pair
		-- kept the old spot's RestY and so carried the height difference over as an offset.
		SpawnService.moveTo(node, point)
	end
	state.NearSince = nil
end

function Lure.charm(node: Node, seconds: number)
	if type(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 or not node.Alive then
		return
	end
	local state = stateOf(node)
	state.CharmedUntil = os.clock() + seconds
	state.NearSince = nil
	node.Part:SetAttribute(CHARMED_ATTR, true)
end

return Lure
