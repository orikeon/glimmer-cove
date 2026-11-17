--!strict
-- Invisible safety net (T66). Once per Config.Safety.CheckInterval every living character is checked:
-- feet more than BelowFloorDepth under the designed ground (under a floor or in the void) -> instant rescue.
-- Only with Config.Safety.PitRescue (off by default since T68: the walk-out ramps let players climb out):
-- standing on bare off-map sea floor (no ground owner, no zone) more than PitDepth below the nearest rescue
-- point's ground for PitSeconds without a break -> rescue. A rescue moves the character to the nearest
-- Config.Safety.Spawns entry; nothing is taken from the player (bucket, followers, pearls and progress are untouched).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local ServerRoot = script.Parent.Parent
local Geometry = require(ServerRoot:WaitForChild("World"):WaitForChild("Geometry"))
local Util = require(ServerRoot:WaitForChild("Util"))

local S = Config.Safety

type PlayerState = { pitTime: number, cooldownUntil: number }

local SafetyService = {}

local states: { [Player]: PlayerState } = {}

local function stateOf(player: Player): PlayerState
	local state = states[player]
	if not state then
		state = { pitTime = 0, cooldownUntil = 0 }
		states[player] = state
	end
	return state
end

-- The rescue point closest to X/Z (Y ignored).
local function nearestSpawn(x: number, z: number): Vector3?
	local best: Vector3? = nil
	local bestDist = math.huge
	for _, point in S.Spawns do
		local dx, dz = point.X - x, point.Z - z
		local dist = dx * dx + dz * dz
		if dist < bestDist then
			best, bestDist = point, dist
		end
	end
	return best
end

local function landingAt(x: number, z: number): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { Geometry.root() }
	local hit = Workspace:Raycast(Vector3.new(x, S.RayTop, z), Vector3.new(0, -S.RayLength, 0), params)
	if hit then
		return hit.Position + Vector3.new(0, S.Lift, 0)
	end
	local ground = ZoneUtil.groundY(x, z)
	return Vector3.new(x, ground + S.Lift, z)
end

local function rescue(player: Player, character: Model, root: BasePart, state: PlayerState, now: number)
	local spawn = nearestSpawn(root.Position.X, root.Position.Z)
	if not spawn then
		return
	end
	character:PivotTo(CFrame.new(landingAt(spawn.X, spawn.Z)))
	root.AssemblyLinearVelocity = Vector3.zero
	state.pitTime = 0
	state.cooldownUntil = now + S.Cooldown
	-- Silent on failure, exactly like the original inline pcall.
	Util.toastSilent(player, S.Toast, "info")
end

local function check(player: Player, now: number, dt: number)
	local character = player.Character
	if not character or not character:IsDescendantOf(Workspace) then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not root or not root:IsA("BasePart") or not humanoid or humanoid.Health <= 0 then
		return
	end
	local state = stateOf(player)
	if now < state.cooldownUntil then
		return
	end

	local pos = root.Position
	local feet = pos.Y - (humanoid.HipHeight + root.Size.Y / 2)
	local ground, owner = ZoneUtil.groundY(pos.X, pos.Z)

	-- Under a slab, a ramp or the sea floor itself.
	if feet < ground - S.BelowFloorDepth then
		rescue(player, character, root, state, now)
		return
	end

	-- Down on bare sea floor that belongs to no zone, well below the nearest rescue point (opt-in, T68).
	local inPit = false
	if S.PitRescue and owner == nil and ZoneUtil.zoneAt(pos) == nil then
		local nearest = nearestSpawn(pos.X, pos.Z)
		if nearest then
			local nearestGround = ZoneUtil.groundY(nearest.X, nearest.Z)
			inPit = nearestGround - feet > S.PitDepth
		end
	end
	if not inPit then
		state.pitTime = 0
		return
	end
	state.pitTime += dt
	if state.pitTime >= S.PitSeconds then
		rescue(player, character, root, state, now)
	end
end

function SafetyService.start()
	Players.PlayerRemoving:Connect(function(player: Player)
		states[player] = nil
	end)

	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(S.CheckInterval)
			local now = os.clock()
			local dt = now - last
			last = now
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(check, player, now, dt)
				if not ok then
					warn(`[SafetyService] check failed for {player.Name}: {err}`)
				end
			end
		end
	end)
end

return SafetyService
