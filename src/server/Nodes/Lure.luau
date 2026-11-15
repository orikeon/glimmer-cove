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
local Services = script.Parent.Parent:WaitForChild("Services")
local CatchService = require(Services:WaitForChild("CatchService"))
-- StatService requires only DataService / StateService, so a top-level require does not cycle.
local StatService = require(Services:WaitForChild("StatService"))

local ACTION_TEXT = "Scoop"
local ROOT_NAME = "HumanoidRootPart"
local CHARMED_ATTR = "Charmed"
-- T84: where the Chime rang (Vector3) and who rang it (UserId, 0 = unknown); the client faces the ringer.
local CHARM_FROM_ATTR = "CharmFrom"
local CHARM_BY_ATTR = "CharmBy"

type LureState = {
	CharmedUntil: number?,
	NearSince: number?,
	HoldStart: { [Player]: number }?,
	-- T85: when the player's hold ended (kept until the next HoldBegan or Triggered, never cleared by HoldEnded).
	HoldEnd: { [Player]: number }?,
	-- T85: os.clock() when the player's root was first seen within PromptDistance + HoldCheck.RangeSlack (3D).
	InRange: { [Player]: number }?,
}

-- At most one short-hold warning per player per session (T83).
local warnedShortHold: { [Player]: boolean } = {}

-- Every live Lure node's state, so PlayerRemoving can drop a leaving player's hold / range entries.
-- Entries are removed when the node's prompt is destroyed; weak keys are a safety net.
local liveStates: { [LureState]: boolean } = setmetatable({}, { __mode = "k" }) :: any

Players.PlayerRemoving:Connect(function(player: Player)
	warnedShortHold[player] = nil
	for state in liveStates do
		local starts = state.HoldStart
		if starts then
			starts[player] = nil
		end
		local ends = state.HoldEnd
		if ends then
			ends[player] = nil
		end
		local inRange = state.InRange
		if inRange then
			inRange[player] = nil
		end
	end
end)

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

local function holdStarts(state: LureState): { [Player]: number }
	local starts = state.HoldStart
	if not starts then
		starts = {}
		state.HoldStart = starts
	end
	return starts
end

local function holdEnds(state: LureState): { [Player]: number }
	local ends = state.HoldEnd
	if not ends then
		ends = {}
		state.HoldEnd = ends
	end
	return ends
end

local function inRangeSince(state: LureState): { [Player]: number }
	local inRange = state.InRange
	if not inRange then
		inRange = {}
		state.InRange = inRange
	end
	return inRange
end

local function formatSeconds(seconds: number?): string
	return if seconds then string.format("%.2f s", seconds) else "none"
end

-- T83: kelp Glims need Chime. The client sets the prompt HoldDuration from stats.HoldTimes, so the server checks
-- that the trigger really came after the player's hold time for this node's family (minus Tolerance).
-- T85: two sources, independent of the HoldEnded / Triggered order and of hold events reaching the server:
-- 1) HoldBegan -> HoldEnd (if it ended after that start) or now; 2) the prompt-range timer from Lure.step,
-- with Config.Spawn.StepInterval of sampling slack.
local function heldLongEnough(player: Player, node: Node, state: LureState): boolean
	local check = Config.Lure.HoldCheck
	if not check.Enabled then
		return true
	end
	local now = os.clock()
	local zone = node.Zone
	local family = if type(zone) == "table" then zone.Family else nil
	local holdTimes = StatService.get(player).HoldTimes
	local hold = if type(family) == "string" and holdTimes[family] then holdTimes[family] else Config.Base.HoldTime
	local need = hold - check.Tolerance

	local start = holdStarts(state)[player]
	local held: number? = nil
	if start then
		local ended = holdEnds(state)[player]
		held = (if ended and ended >= start then ended else now) - start
	end
	if held ~= nil and held >= need then
		return true
	end

	local rangeStart = inRangeSince(state)[player]
	local inRange: number? = if rangeStart then now - rangeStart else nil
	if inRange ~= nil and inRange >= need - Config.Spawn.StepInterval then
		return true
	end

	if not warnedShortHold[player] then
		warnedShortHold[player] = true
		warn(
			`[Lure] ignored hold from {player.Name}: held {formatSeconds(held)}, in range {formatSeconds(inRange)}, need {formatSeconds(need)}`
		)
	end
	return false
end

-- T85: one pass over Players; records when each root entered the prompt range (3D, to the anchor) and drops
-- players who left it.
local function updateInRange(state: LureState, position: Vector3, radius: number, now: number)
	local inRange = inRangeSince(state)
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = if character then character:FindFirstChild(ROOT_NAME) else nil
		if root and root:IsA("BasePart") and (root.Position - position).Magnitude <= radius then
			if not inRange[player] then
				inRange[player] = now
			end
		else
			inRange[player] = nil
		end
	end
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
	local liveState = stateOf(node)
	liveStates[liveState] = true
	local species = if node.SpeciesId then Glims.ById[node.SpeciesId] else nil

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = ACTION_TEXT
	prompt.ObjectText = if species then species.Name else ""
	prompt.HoldDuration = Config.Base.HoldTime
	prompt.MaxActivationDistance = Config.Lure.PromptDistance
	prompt.RequiresLineOfSight = false
	-- The connections die with the prompt when SpawnService destroys the anchor Part.
	prompt.PromptButtonHoldBegan:Connect(function(player: Player)
		local state = stateOf(node)
		holdStarts(state)[player] = os.clock()
		holdEnds(state)[player] = nil
	end)
	-- T85: keep the start; Roblox may end the hold before or together with Triggered.
	prompt.PromptButtonHoldEnded:Connect(function(player: Player)
		holdEnds(stateOf(node))[player] = os.clock()
	end)
	prompt.Triggered:Connect(function(player: Player)
		local state = stateOf(node)
		local ok = heldLongEnough(player, node, state)
		holdStarts(state)[player] = nil
		holdEnds(state)[player] = nil
		if not ok or not node.Alive then
			return
		end
		CatchService.tryCatch(player, node :: any)
	end)
	prompt.Destroying:Connect(function()
		liveStates[liveState] = nil
	end)
	prompt.Parent = node.Part
end

function Lure.step(node: Node, _dt: number)
	if not node.Alive then
		return
	end
	local state = stateOf(node)
	local now = os.clock()
	local L = Config.Lure

	-- T85: before the charmed early return, a charmed node is exactly when players hold.
	updateInRange(state, node.Part.Position, L.PromptDistance + L.HoldCheck.RangeSlack, now)

	local charmedUntil = state.CharmedUntil
	if charmedUntil then
		if now >= charmedUntil then
			state.CharmedUntil = nil
			node.Part:SetAttribute(CHARMED_ATTR, false)
			node.Part:SetAttribute(CHARM_FROM_ATTR, nil)
			node.Part:SetAttribute(CHARM_BY_ATTR, nil)
		else
			return
		end
	end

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

-- T84: one small capped step towards the ringer. Only ever shortens the horizontal distance to origin, never ends
-- closer than Approach.StopDistance, at most Approach.MaxStep studs; tries step, then step / 2, each through
-- SpawnService.restPointFor (every spawn rule, the node's area, MinSpacing without itself). The anchor moves only
-- through SpawnService.moveTo.
local function approach(node: Node, origin: Vector3)
	local A = Config.Lure.Approach
	if not A.Enabled then
		return
	end
	local position = node.Part.Position
	local flat = Vector3.new(origin.X - position.X, 0, origin.Z - position.Z)
	local distance = flat.Magnitude
	local step = math.min(A.MaxStep, distance - A.StopDistance)
	if step ~= step or step < A.MinStep then
		return
	end
	local direction = flat / distance
	-- Lazy require: SpawnService requires this module at start, so a top-level require would cycle.
	local SpawnService = require(script.Parent.Parent.Services.SpawnService) :: any
	for _, length in { step, step / 2 } do
		local target = position + direction * length
		local point: Vector3? = SpawnService.restPointFor(node, target.X, target.Z)
		if point then
			SpawnService.moveTo(node, point)
			return
		end
	end
end

-- origin / userId (T84) are optional: the old two-argument call still only charms.
function Lure.charm(node: Node, seconds: number, origin: Vector3?, userId: number?)
	if type(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 or not node.Alive then
		return
	end
	local state = stateOf(node)
	state.CharmedUntil = os.clock() + seconds
	state.NearSince = nil
	local part = node.Part
	part:SetAttribute(CHARMED_ATTR, true)
	if typeof(origin) == "Vector3" then
		part:SetAttribute(CHARM_FROM_ATTR, origin)
		part:SetAttribute(CHARM_BY_ATTR, if type(userId) == "number" then userId else 0)
		approach(node, origin)
	end
end

return Lure
