--!strict
-- Bubble node behaviour (GDD 3.4, Coral Terraces): a visible Glim inside a bubble (species rolled at spawn)
-- that rises from the floor at Config.Bubble.RiseSpeed and pops at Config.Bubble.TopY.
-- No prompt: the server catches it for the first player whose root is within Config.Bubble.PopRadius.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local CatchService = require(script.Parent.Parent:WaitForChild("Services"):WaitForChild("CatchService"))

local ROOT_NAME = "HumanoidRootPart"

-- Node contract from SpawnService (GDD 12.3); only the fields read here are typed.
type Node = {
	Part: BasePart,
	Alive: boolean,
	Area: any,
	Zone: any,
	Consume: () -> (),
	[string]: any,
}

local Bubble = {}

Bubble.Kind = "Bubble"
Bubble.Visible = true

function Bubble.create(node: Node)
	local part = node.Part
	local position = part.Position
	-- The bubble's lowest point rests StartLift above the highest ground under its footprint (T70); the
	-- surface is ZoneUtil.groundY at its own X/Z, never the zone's nominal Y.
	local rest = ZoneUtil.restY(position.X, position.Z, ZoneUtil.nodeHalfHeight(Bubble.Kind))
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
		node.Consume()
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
