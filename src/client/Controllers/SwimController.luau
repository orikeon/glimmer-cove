--!strict
-- Deep water float (T89/T91, GDD 8): when the water under the local character would cover its head (per avatar,
-- SwimUtil.shouldFloat with SwimUtil.standHeight; same rule as the server speed flag in StatService) the
-- root is held FloatDepth below the client sea surface (WorldClock.tide().Level, the same level TideController draws)
-- by one LinearVelocity in Line mode along the world Y axis (it constrains only velocity along that line, so X/Z stay
-- free). Horizontal movement stays the normal Humanoid move direction (Freefall keeps air control). The sea stays a Part: no Terrain water, no Humanoid state changes, no PlatformStand.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Signal = require(Shared:WaitForChild("Signal"))
local SwimUtil = require(Shared:WaitForChild("SwimUtil"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

local S = Config.Swim

local ROOT_NAME = "HumanoidRootPart"
local ANIMATE_NAME = "Animate"
local SWIM_FOLDER = "swim"
local SWIM_ANIM = "Swim"
local IDLE_FOLDER = "swimidle"
local IDLE_ANIM = "SwimIdle"

type CharState = {
	character: Model,
	humanoid: Humanoid,
	root: BasePart,
	attachment: Attachment,
	velocity: LinearVelocity,
	connections: { RBXScriptConnection },
	ignore: { Instance },
	floating: boolean,
	elapsed: number,
	level: number,
	graceUntil: number,
	swimTrack: AnimationTrack?,
	idleTrack: AnimationTrack?,
	tracksLoaded: boolean,
}

local SwimController = {}

SwimController.changed = Signal.new()

local localPlayer = Players.LocalPlayer
local current: CharState? = nil
local floatingFlag = false
-- Session-lifetime connections (CharacterAdded / CharacterRemoving / PlayerRemoving), disconnected when the local
-- player leaves. Per-character connections (Heartbeat, Died, AncestryChanged, JumpRequest) live in CharState.connections.
local sessionConnections: { RBXScriptConnection } = {}

function SwimController.isFloating(): boolean
	return floatingFlag
end

local function setFlag(value: boolean)
	if floatingFlag == value then
		return
	end
	floatingFlag = value
	SwimController.changed:Fire(value)
end

local function debugPrint(state: CharState, started: boolean, depth: number)
	if not S.Debug or not RunService:IsStudio() then
		return
	end
	local p = state.root.Position
	print(`[SwimController] float {if started then "start" else "stop"} depth={depth} level={state.level} pos={p}`)
end

-- Loads the swim / swimidle animations from the character's own Animate script; missing pieces are skipped silently.
local function findAnimation(animate: Instance, folderName: string, animName: string): Animation?
	local folder = animate:FindFirstChild(folderName)
	if not folder then
		return nil
	end
	local anim = folder:FindFirstChild(animName)
	if anim and anim:IsA("Animation") then
		return anim
	end
	-- Some Animate variants name the Animation differently; take the first Animation in the folder.
	local first = folder:FindFirstChildWhichIsA("Animation")
	return first
end

local function loadTrack(animator: Animator, anim: Animation?): AnimationTrack?
	if anim == nil or anim.AnimationId == "" then
		return nil
	end
	local ok, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)
	if not ok or track == nil then
		return nil
	end
	track.Priority = Enum.AnimationPriority.Action
	track.Looped = true
	return track
end

local function ensureTracks(state: CharState)
	if state.tracksLoaded then
		return
	end
	state.tracksLoaded = true
	local animate = state.character:FindFirstChild(ANIMATE_NAME)
	local animator = state.humanoid:FindFirstChildOfClass("Animator")
	if not animate or not animator then
		return
	end
	state.swimTrack = loadTrack(animator, findAnimation(animate, SWIM_FOLDER, SWIM_ANIM))
	state.idleTrack = loadTrack(animator, findAnimation(animate, IDLE_FOLDER, IDLE_ANIM))
end

local function stopTracks(state: CharState)
	local swim = state.swimTrack
	if swim and swim.IsPlaying then
		swim:Stop()
	end
	local idle = state.idleTrack
	if idle and idle.IsPlaying then
		idle:Stop()
	end
end

-- Plays the stroke when moving, the idle when (nearly) still; falls back to whichever track exists.
local function updateAnimation(state: CharState)
	local v = state.root.AssemblyLinearVelocity
	local horizontal = Vector3.new(v.X, 0, v.Z).Magnitude
	local want: AnimationTrack? = nil
	local other: AnimationTrack? = nil
	if horizontal < S.IdleSpeed then
		want, other = state.idleTrack or state.swimTrack, state.swimTrack
	else
		want, other = state.swimTrack or state.idleTrack, state.idleTrack
	end
	if other and other ~= want and other.IsPlaying then
		other:Stop()
	end
	if want and not want.IsPlaying then
		want:Play()
	end
end

local function stopFloating(state: CharState, depth: number)
	state.floating = false
	state.velocity.Enabled = false
	stopTracks(state)
	setFlag(false)
	debugPrint(state, false, depth)
end

local function startFloating(state: CharState, depth: number)
	state.floating = true
	ensureTracks(state)
	setFlag(true)
	debugPrint(state, true, depth)
end

local function check(state: CharState)
	state.level = WorldClock.tide().Level
	local ground = SwimUtil.groundY(state.root.Position, state.ignore)
	local depth = SwimUtil.depth(state.level, ground)
	local standHeight = SwimUtil.standHeight(state.humanoid, state.root)
	local should = SwimUtil.shouldFloat(state.floating, depth, standHeight)
	if should and not state.floating then
		startFloating(state, depth)
	elseif not should and state.floating then
		stopFloating(state, depth)
	end
end

local function step(state: CharState, dt: number)
	state.elapsed += dt
	if state.elapsed >= S.CheckInterval then
		state.elapsed = 0
		check(state)
	end
	if not state.floating then
		return
	end
	-- Level follows the tide every frame so the float target never lags the drawn sea.
	state.level = WorldClock.tide().Level
	local targetY = state.level - S.FloatDepth
	local rootY = state.root.Position.Y
	if os.clock() < state.graceUntil or rootY > targetY + S.SurfaceBand then
		-- Above the band (jump, Updraft, falling in) gravity brings the player back; never fight it.
		state.velocity.Enabled = false
	else
		local vy = math.clamp((targetY - rootY) * S.Gain, -S.MaxRise, S.MaxRise)
		state.velocity.LineVelocity = vy
		state.velocity.Enabled = true
	end
	updateAnimation(state)
end

local function cleanup()
	local state = current
	if state == nil then
		return
	end
	current = nil
	for _, connection in state.connections do
		connection:Disconnect()
	end
	table.clear(state.connections)
	stopTracks(state)
	local swim = state.swimTrack
	if swim then
		swim:Destroy()
	end
	local idle = state.idleTrack
	if idle then
		idle:Destroy()
	end
	state.velocity:Destroy()
	state.attachment:Destroy()
	setFlag(false)
end

local function onJumpRequest()
	local state = current
	if state == nil or not state.floating then
		return
	end
	if os.clock() < state.graceUntil then
		return
	end
	local targetY = state.level - S.FloatDepth
	local root = state.root
	if root.Position.Y < targetY - S.SurfaceBand then
		return
	end
	local v = root.AssemblyLinearVelocity
	root.AssemblyLinearVelocity = Vector3.new(v.X, S.JumpVelocity, v.Z)
	state.velocity.Enabled = false
	state.graceUntil = os.clock() + S.JumpGrace
end

local function onCharacterAdded(character: Model)
	cleanup()
	local humanoid = character:WaitForChild("Humanoid")
	local root = character:WaitForChild(ROOT_NAME)
	if not humanoid:IsA("Humanoid") or not root:IsA("BasePart") then
		return
	end
	if localPlayer.Character ~= character or not character.Parent then
		return
	end

	local attachment = Instance.new("Attachment")
	attachment.Name = "SwimAttachment"
	attachment.Parent = root

	local velocity = Instance.new("LinearVelocity")
	velocity.Name = "SwimFloat"
	velocity.Attachment0 = attachment
	-- Line mode only applies force along LineDirection (world Y), so WASD / gamepad / touch movement is never fought.
	velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Line
	velocity.LineDirection = Vector3.yAxis
	velocity.RelativeTo = Enum.ActuatorRelativeTo.World
	velocity.MaxForce = S.MaxForce
	velocity.LineVelocity = 0
	velocity.Enabled = false
	velocity.Parent = root

	local state: CharState = {
		character = character,
		humanoid = humanoid,
		root = root,
		attachment = attachment,
		velocity = velocity,
		connections = {},
		ignore = { character },
		floating = false,
		elapsed = S.CheckInterval, -- check on the first Heartbeat
		level = WorldClock.tide().Level,
		graceUntil = 0,
		swimTrack = nil,
		idleTrack = nil,
		tracksLoaded = false,
	}
	current = state

	table.insert(
		state.connections,
		RunService.Heartbeat:Connect(function(dt: number)
			if current ~= state then
				return
			end
			step(state, dt)
		end)
	)
	table.insert(state.connections, UserInputService.JumpRequest:Connect(onJumpRequest))
	table.insert(
		state.connections,
		humanoid.Died:Connect(function()
			if current == state then
				cleanup()
			end
		end)
	)
	table.insert(
		state.connections,
		character.AncestryChanged:Connect(function(_, parent)
			if parent == nil and current == state then
				cleanup()
			end
		end)
	)
end

function SwimController.init() end

function SwimController.start()
	if not S.Enabled then
		return
	end
	table.insert(
		sessionConnections,
		localPlayer.CharacterRemoving:Connect(function(character: Model)
			local state = current
			if state and state.character == character then
				cleanup()
			end
		end)
	)
	table.insert(sessionConnections, localPlayer.CharacterAdded:Connect(onCharacterAdded))
	table.insert(
		sessionConnections,
		Players.PlayerRemoving:Connect(function(player: Player)
			if player ~= localPlayer then
				return
			end
			cleanup()
			for _, connection in sessionConnections do
				connection:Disconnect()
			end
			table.clear(sessionConnections)
		end)
	)
	local character = localPlayer.Character
	if character then
		task.spawn(onCharacterAdded, character)
	end
end

return SwimController
