--!strict
-- Creator-only photo mode (P): hides all UI, detaches the camera into a free camera, and wires the
-- creator chat commands (/island, /shards, /tank, /storm). The server re-validates everything.
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Creators = require(Shared:WaitForChild("Creators"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Cfg = Config.PhotoMode
local LocalPlayer = Players.LocalPlayer

local COMMANDS = { "island", "shards", "tank", "storm" }
local SINK_PRIORITY = Enum.ContextActionPriority.High.Value + 5
local RENDER_PRIORITY = Enum.RenderPriority.Camera.Value + 5
local SINK_INPUTS: { Enum.KeyCode | Enum.UserInputType } = {
	Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
	Enum.KeyCode.Q, Enum.KeyCode.E, Enum.KeyCode.Space,
	Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right,
	Enum.KeyCode.LeftShift, Enum.KeyCode.RightShift, Enum.KeyCode.Thumbstick1, Enum.KeyCode.Thumbstick2,
	Enum.UserInputType.MouseButton1,
}

local PhotoMode = {}

local started = false
local active = false
local lastToggle = -math.huge
local conns: { RBXScriptConnection } = {}
local sessionConns: { RBXScriptConnection } = {}

-- saved state (valid while active)
local savedCamera: { type: Enum.CameraType, cframe: CFrame, fov: number, subject: Instance? }? = nil
local savedGuis: { [ScreenGui]: boolean } = {}
local savedCore: { [Enum.CoreGuiType]: boolean } = {}
local savedBillboards: { [BillboardGui]: boolean } = {}
local savedDisplay: { [Humanoid]: Enum.HumanoidDisplayDistanceType } = {}
local savedChat: { [Instance]: boolean } = {}
local savedParts: { [Instance]: number } = {}
local savedMouseBehavior: Enum.MouseBehavior = Enum.MouseBehavior.Default
local charHidden = false

-- free camera state
local camPos = Vector3.zero
local camYaw = 0
local camPitch = 0
local camFov = Cfg.MinFov
local looking = false

local function fire(cmd: string, arg: any)
	Remotes.event("Creator"):FireServer(cmd, arg)
end

local function disconnectList(list: { RBXScriptConnection })
	for _, c in list do
		c:Disconnect()
	end
	table.clear(list)
end

-- UI hiding ----------------------------------------------------------------------------------

-- Hides `inst.Enabled` and keeps it hidden for the session. If a game script changes Enabled while
-- hidden, that change becomes the value restored on exit (the game's intended state) and the object
-- is forced back to hidden.
local function guardEnabled(inst: Instance, saved: { [any]: boolean } | any)
	if saved[inst] ~= nil then
		return
	end
	local obj = inst :: any
	saved[inst] = obj.Enabled
	obj.Enabled = false
	table.insert(sessionConns, inst:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not active or saved[inst] == nil or obj.Enabled == false then
			return
		end
		saved[inst] = true
		obj.Enabled = false
	end))
end

local function hideGui(gui: ScreenGui)
	guardEnabled(gui, savedGuis)
end

local function isCharacterBillboard(b: BillboardGui): boolean
	local node: Instance? = b.Parent
	while node and node ~= Workspace do
		if node:IsA("Model") and node:FindFirstChildOfClass("Humanoid") then
			return true
		end
		node = node.Parent
	end
	local adornee = b.Adornee
	if adornee then
		local model = adornee:FindFirstAncestorOfClass("Model")
		return model ~= nil and model:FindFirstChildOfClass("Humanoid") ~= nil
	end
	return false
end

local function hideBillboard(b: BillboardGui)
	if savedBillboards[b] == nil and isCharacterBillboard(b) then
		guardEnabled(b, savedBillboards)
	end
end

local function hideNametag(h: Humanoid)
	if savedDisplay[h] == nil then
		savedDisplay[h] = h.DisplayDistanceType
		h.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	end
end

local function hideAllUi()
	local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		for _, child in playerGui:GetChildren() do
			if child:IsA("ScreenGui") then
				hideGui(child)
			end
		end
		table.insert(sessionConns, playerGui.ChildAdded:Connect(function(child: Instance)
			if child:IsA("ScreenGui") then
				hideGui(child)
			end
		end))
	end

	for _, item in Enum.CoreGuiType:GetEnumItems() do
		local coreType = item :: Enum.CoreGuiType
		if coreType ~= Enum.CoreGuiType.All then
			local ok, enabled = pcall(function()
				return StarterGui:GetCoreGuiEnabled(coreType)
			end)
			if ok then
				savedCore[coreType] = enabled
				pcall(function()
					StarterGui:SetCoreGuiEnabled(coreType, false)
				end)
			end
		end
	end
	-- Another script re-enabling a CoreGui during the session becomes the restore value; re-hide it.
	table.insert(sessionConns, StarterGui.CoreGuiChangedSignal:Connect(function(coreType: Enum.CoreGuiType, enabled: boolean)
		if not active or not enabled then
			return
		end
		for savedType in savedCore do
			if coreType == Enum.CoreGuiType.All or savedType == coreType then
				savedCore[savedType] = true
				task.defer(function()
					if active then
						pcall(function()
							StarterGui:SetCoreGuiEnabled(savedType, false)
						end)
					end
				end)
			end
		end
	end))

	-- New TextChatService UI is not controlled by SetCoreGuiEnabled.
	for _, name in { "ChatWindowConfiguration", "ChatInputBarConfiguration" } do
		local cfg = TextChatService:FindFirstChild(name)
		if cfg and (cfg:IsA("ChatWindowConfiguration") or cfg:IsA("ChatInputBarConfiguration")) then
			guardEnabled(cfg, savedChat)
		end
	end

	for _, d in Workspace:GetDescendants() do
		if d:IsA("BillboardGui") then
			hideBillboard(d)
		elseif d:IsA("Humanoid") then
			hideNametag(d)
		end
	end
	table.insert(sessionConns, Workspace.DescendantAdded:Connect(function(d: Instance)
		if d:IsA("BillboardGui") then
			task.defer(hideBillboard, d)
		elseif d:IsA("Humanoid") then
			hideNametag(d)
		end
	end))
end

local function restoreUi()
	for gui, enabled in savedGuis do
		if gui.Parent then
			gui.Enabled = enabled
		end
	end
	table.clear(savedGuis)
	for coreType, enabled in savedCore do
		pcall(function()
			StarterGui:SetCoreGuiEnabled(coreType, enabled)
		end)
	end
	table.clear(savedCore)
	for cfg, enabled in savedChat do
		if cfg.Parent then
			(cfg :: any).Enabled = enabled
		end
	end
	table.clear(savedChat)
	for b, enabled in savedBillboards do
		if b.Parent then
			b.Enabled = enabled
		end
	end
	table.clear(savedBillboards)
	for h, display in savedDisplay do
		if h.Parent then
			h.DisplayDistanceType = display
		end
	end
	table.clear(savedDisplay)
end

-- Character visibility (H) ---------------------------------------------------------------------

local function setCharacterHidden(hidden: boolean)
	charHidden = hidden
	if hidden then
		local character = LocalPlayer.Character
		if not character then
			charHidden = false
			return
		end
		for _, d in character:GetDescendants() do
			if d:IsA("BasePart") and savedParts[d] == nil then
				savedParts[d] = d.LocalTransparencyModifier
				d.LocalTransparencyModifier = 1
			elseif d:IsA("Decal") and savedParts[d] == nil then
				savedParts[d] = d.Transparency
				d.Transparency = 1
			end
		end
	else
		for inst, value in savedParts do
			if inst.Parent then
				if inst:IsA("BasePart") then
					inst.LocalTransparencyModifier = value
				elseif inst:IsA("Decal") then
					inst.Transparency = value
				end
			end
		end
		table.clear(savedParts)
	end
end

-- Free camera ------------------------------------------------------------------------------------

local function isDown(key: Enum.KeyCode): boolean
	return UserInputService:IsKeyDown(key)
end

local function onCameraStep(dt: number)
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	local rotation = CFrame.fromOrientation(camPitch, camYaw, 0)
	local move = Vector3.zero
	if isDown(Enum.KeyCode.W) then
		move += rotation.LookVector
	end
	if isDown(Enum.KeyCode.S) then
		move -= rotation.LookVector
	end
	if isDown(Enum.KeyCode.D) then
		move += rotation.RightVector
	end
	if isDown(Enum.KeyCode.A) then
		move -= rotation.RightVector
	end
	if isDown(Enum.KeyCode.E) then
		move += Vector3.yAxis
	end
	if isDown(Enum.KeyCode.Q) then
		move -= Vector3.yAxis
	end
	if move.Magnitude > 0 then
		local speed = Cfg.MoveSpeed
		if isDown(Enum.KeyCode.LeftShift) or isDown(Enum.KeyCode.RightShift) then
			speed *= Cfg.FastMult
		elseif isDown(Enum.KeyCode.LeftControl) or isDown(Enum.KeyCode.RightControl) then
			speed *= Cfg.SlowMult
		end
		camPos += move.Unit * speed * dt
	end
	camera.CFrame = CFrame.new(camPos) * rotation
	camera.FieldOfView = camFov
end

local function setLooking(value: boolean)
	looking = value
	if value then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
end

local function onInputBegan(input: InputObject, gameProcessed: boolean)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		setLooking(true)
	elseif input.KeyCode == Cfg.HideCharacterKey and not gameProcessed then
		setCharacterHidden(not charHidden)
	end
end

local function onInputEnded(input: InputObject, _gameProcessed: boolean)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		setLooking(false)
	end
end

local function onInputChanged(input: InputObject, _gameProcessed: boolean)
	if input.UserInputType == Enum.UserInputType.MouseMovement then
		if looking then
			local maxPitch = math.rad(Cfg.MaxPitchDeg)
			camYaw -= math.rad(input.Delta.X * Cfg.LookSensitivity)
			camPitch = math.clamp(camPitch - math.rad(input.Delta.Y * Cfg.LookSensitivity), -maxPitch, maxPitch)
		end
	elseif input.UserInputType == Enum.UserInputType.MouseWheel then
		camFov = math.clamp(camFov - input.Position.Z * Cfg.FovStep, Cfg.MinFov, Cfg.MaxFov)
	end
end

local function sink(_name: string, _state: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	return Enum.ContextActionResult.Sink
end

-- Enter / exit -----------------------------------------------------------------------------------

local function exitPhotoMode()
	if not active then
		return
	end
	active = false
	disconnectList(sessionConns)
	RunService:UnbindFromRenderStep(Cfg.BindName)
	ContextActionService:UnbindAction(Cfg.ActionName)
	setLooking(false)
	UserInputService.MouseBehavior = savedMouseBehavior
	setCharacterHidden(false)
	restoreUi()

	local camera = Workspace.CurrentCamera
	local saved = savedCamera
	savedCamera = nil
	if camera and saved then
		camera.CFrame = saved.cframe
		camera.FieldOfView = saved.fov
		-- Subject may be a destroyed Humanoid after a death/respawn; nil lets the default camera rebind.
		local subject = saved.subject
		camera.CameraSubject = if subject ~= nil and subject.Parent ~= nil then subject else nil
		camera.CameraType = saved.type
	end
	fire("photo", false)
end

local function enterPhotoMode()
	local camera = Workspace.CurrentCamera
	if active or camera == nil or LocalPlayer.Character == nil then
		return
	end
	active = true
	fire("photo", true)

	savedCamera = {
		type = camera.CameraType,
		cframe = camera.CFrame,
		fov = camera.FieldOfView,
		subject = camera.CameraSubject,
	}
	savedMouseBehavior = UserInputService.MouseBehavior

	local pitch, yaw = camera.CFrame:ToOrientation()
	camPitch, camYaw, camPos = pitch, yaw, camera.CFrame.Position
	camFov = math.clamp(camera.FieldOfView, Cfg.MinFov, Cfg.MaxFov)

	hideAllUi()

	ContextActionService:BindActionAtPriority(Cfg.ActionName, sink, false, SINK_PRIORITY, table.unpack(SINK_INPUTS :: { any }))
	camera.CameraType = Enum.CameraType.Scriptable
	RunService:BindToRenderStep(Cfg.BindName, RENDER_PRIORITY, onCameraStep)

	table.insert(sessionConns, UserInputService.InputBegan:Connect(onInputBegan))
	table.insert(sessionConns, UserInputService.InputEnded:Connect(onInputEnded))
	table.insert(sessionConns, UserInputService.InputChanged:Connect(onInputChanged))
	-- A respawn or death invalidates the saved character state: leave cleanly.
	table.insert(sessionConns, LocalPlayer.CharacterRemoving:Connect(function()
		task.defer(exitPhotoMode)
	end))
end

function PhotoMode.toggle()
	local now = os.clock()
	if now - lastToggle < Cfg.ToggleCooldown then
		return
	end
	lastToggle = now
	if active then
		exitPhotoMode()
	else
		enterPhotoMode()
	end
end

-- Chat commands ----------------------------------------------------------------------------------

local function registerCommands()
	for _, name in COMMANDS do
		local ok, err = pcall(function()
			local command = Instance.new("TextChatCommand")
			command.Name = "Creator_" .. name
			command.PrimaryAlias = "/" .. name
			command.Triggered:Connect(function(_source: TextSource, text: string)
				local arg = string.match(text, "^%S+%s+(.-)%s*$")
				fire(name, if arg == nil or arg == "" then nil else arg)
			end)
			command.Parent = TextChatService
		end)
		if not ok then
			warn(string.format("[PhotoMode] could not register /%s: %s", name, tostring(err)))
		end
	end
end

function PhotoMode.init() end

function PhotoMode.start()
	if started then
		return
	end
	started = true
	-- Client-side gate is only for UX; the server validates every request itself.
	if not Creators.isCreator(LocalPlayer) then
		return
	end

	table.insert(conns, UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if input.KeyCode == Cfg.ToggleKey and not gameProcessed then
			PhotoMode.toggle()
		end
	end))
	registerCommands()
end

return PhotoMode
