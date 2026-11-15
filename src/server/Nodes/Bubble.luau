--!strict
-- Bubble node behaviour (GDD 3.4, Coral Terraces): a visible Glim inside a bubble (species rolled at spawn)
-- that rises from the floor at Config.Bubble.RiseSpeed and pops at Config.Bubble.TopY.
-- No prompt: the server catches it for the first player whose root is within Config.Bubble.PopRadius.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local CatchService = require(script.Parent.Parent:WaitForChild("Services"):WaitForChild("CatchService"))

local ROOT_NAME = "HumanoidRootPart"

-- Node contract from SpawnService (GDD 12.3); only the fields read here are typed.
type Node = {
	Part: BasePart,
	Alive: boolean,
	Area: any,
	Zone: any,
	Consume: () -> (),
	Expire: () -> (),
	[string]: any,
}

local Bubble = {}

Bubble.Kind = "Bubble"
Bubble.Visible = true

function Bubble.create(node: Node)
	local part = node.Part
	local position = part.Position
	-- The bubble starts StartLift above its rest height (T71): SpawnService records the rest (the downward map
	-- ray under its centre, ZoneUtil.nodeRestY) in the RestY attribute before create and settle keeps this
	-- offset. T70 recomputed the rest from the footprint maximum here (floating on ramps) and settle then
	-- dropped the StartLift again.
	local stored = part:GetAttribute(Config.Spawn.RestAttribute)
	local rest = if type(stored) == "number" then stored else position.Y
	part.Position = Vector3.new(position.X, rest + Config.Bubble.StartLift, position.Z)
end

function Bubble.step(node: Node, dt: number)
	if not node.Alive then
		return
	end
	local B = Config.Bubble
	local part = node.Part
	-- Bubbles only rise straight up from a rest point that is already above the ground at this X/Z, so
	-- the Y cannot sink below the surface while moving (T70).
	local position = part.Position + Vector3.new(0, B.RiseSpeed * dt, 0)
	part.Position = position
	if position.Y >= B.TopY then
		node.Expire()
		return
	end

	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character then character:FindFirstChild(ROOT_NAME) else nil
		if root and root:IsA("BasePart") and (root.Position - position).Magnitude <= B.PopRadius then
			if CatchService.tryCatch(player, node :: any) then
				return
			end
			if not node.Alive then
				return
			end
		end
	end
end

return Bubble
