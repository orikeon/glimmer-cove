--!strict
-- Scoop node behaviour (GDD 3.4, Shell Flats): a hidden shell caught with a hold prompt.
-- The species is rolled by CatchService at catch time, so the node carries no SpeciesId.
-- Placement (T71): Scoop never writes the anchor's Position. SpawnService.randomPoint rests it on the downward
-- map ray under its centre (ZoneUtil.nodeRestY), SpawnService.settle re-checks it, and the client draws the
-- shell at the anchor's bottom.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local CatchService = require(script.Parent.Parent:WaitForChild("Services"):WaitForChild("CatchService"))

local ACTION_TEXT = "Scoop"
local OBJECT_TEXT = "Shell"

-- Node contract from SpawnService (GDD 12.3); only the fields read here are typed.
type Node = {
	Part: BasePart,
	Alive: boolean,
	[string]: any,
}

local Scoop = {}

Scoop.Kind = "Shell"
Scoop.Visible = false

function Scoop.create(node: Node)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = ACTION_TEXT
	prompt.ObjectText = OBJECT_TEXT
	prompt.HoldDuration = Config.Base.HoldTime
	prompt.MaxActivationDistance = Config.Catch.PromptDistance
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

return Scoop
