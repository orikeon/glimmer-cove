--!strict
-- Ability button (GDD 3.7): one round button whose ability follows the zone the player stands in.
-- Q / ButtonY / touch. Updraft moves the local character; the server applies Dash and Chime.
-- The local player's ring and sound are drawn instantly on use; AbilityFx from the server is drawn
-- for every other player with a pooled ring and a spatial sound.
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Fx = require(Lib:WaitForChild("Fx"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local Sound = require(Lib:WaitForChild("Sound"))
local Ui = require(Lib:WaitForChild("Ui"))

local State = require(script.Parent:WaitForChild("State"))

local B = Config.AbilityButton
local R = Config.Responsive
local RULES = Config.AbilityRules

local ACTION_NAME = "GlimAbility"
local STATE_KEY = "abilities"
local ROOT_NAME = "HumanoidRootPart"
local UPDRAFT = "Updraft"
local CHIME = "Chime"
local SOUND_CHIME = "lure_chime"
local SOUND_WHOOSH = "ability_whoosh"

type Row = {
	Id: string?,
	Name: string?,
	Cooldown: number?,
	Velocity: number?,
	Radius: number?,
	Unlocked: boolean?,
}

local AbilityController = {}

local localPlayer = Players.LocalPlayer
local button: TextButton? = nil
local cooldownEnds: { [string]: number } = {}

local function rootPart(): BasePart?
	local character = localPlayer.Character
	if not character then
		return nil
	end
	local root = character:FindFirstChild(ROOT_NAME)
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function currentRow(root: BasePart): (string, Row?)
	local family = ZoneUtil.familyAt(root.Position)
	local all = State.get(STATE_KEY)
	if type(all) ~= "table" then
		return family, nil
	end
	local row = all[family]
	if type(row) ~= "table" then
		return family, nil
	end
	return family, row :: Row
end

local function layout()
	local b = button
	if not b then
		return
	end
	b.AnchorPoint = Vector2.new(1, 1)
	-- Phone layout (touch device, phone-sized viewport, mouse or not): above the jump zone with StackGapPx,
	-- measured from the safe-area bottom-right of this gui, so it never covers the jump button.
	if Responsive.phoneLayout() then
		local scale = Responsive.scale()
		local side = Responsive.toolButtonPx() / scale
		local right = R.ToolEdgePx / scale
		-- UDim offsets are whole units: round up so the gap is never smaller than StackGapPx.
		local bottom = math.ceil((R.JumpZonePx + R.StackGapPx) / scale)
		b.Size = UDim2.fromOffset(side, side)
		b.Position = UDim2.new(1, -right, 1, -bottom)
	else
		b.Size = UDim2.fromOffset(B.DesktopSize, B.DesktopSize)
		b.Position = UDim2.new(1, -B.DesktopMargin, 1, -B.DesktopMargin)
	end
end

local function refresh()
	local b = button
	if not b then
		return
	end
	local root = rootPart()
	if not root then
		b.Visible = false
		return
	end
	local family, row = currentRow(root)
	if not row or row.Unlocked ~= true then
		b.Visible = false
		return
	end
	b.Visible = true
	local remaining = (cooldownEnds[family] or 0) - os.clock()
	if remaining > 0 then
		b.Text = tostring(math.ceil(remaining))
		b.BackgroundColor3 = B.CooldownColor
		b.AutoButtonColor = false
	else
		local name = row.Name or ""
		b.Text = if Responsive.phoneLayout() then name else B.DesktopPrefix .. name
		b.BackgroundColor3 = B.ReadyColor
		b.AutoButtonColor = true
	end
end

-- Returns true when the ability was triggered.
local function activate(): boolean
	local root = rootPart()
	if not root then
		return false
	end
	local family, row = currentRow(root)
	if not row or row.Unlocked ~= true or type(row.Cooldown) ~= "number" then
		return false
	end
	local now = os.clock()
	if (cooldownEnds[family] or 0) > now then
		return false
	end
	cooldownEnds[family] = now + row.Cooldown
	local b = button
	if b then
		Ui.pop(b)
	end
	if row.Id == UPDRAFT and type(row.Velocity) == "number" then
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(v.X, row.Velocity, v.Z)
	end
	Remotes.event("UseAbility"):FireServer()
	-- Draw our own effect immediately at the current position; the server echo is skipped in onAbilityFx.
	local position = root.Position
	local radius = if type(row.Radius) == "number" then row.Radius else RULES.FxRadius
	local color = (if type(row.Id) == "string" then RULES.FxColors[row.Id] else nil) or RULES.FxColors.Dash
	Fx.ring(position, radius, color, RULES.FxDuration)
	Sound.play(if row.Id == CHIME then SOUND_CHIME else SOUND_WHOOSH, { position = position })
	refresh()
	return true
end

local function onAction(_name: string, inputState: Enum.UserInputState, _input: InputObject): Enum.ContextActionResult
	if inputState ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if activate() then
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function onAbilityFx(payload: any)
	if type(payload) ~= "table" then
		return
	end
	if payload.UserId == localPlayer.UserId then
		return -- already drawn locally in activate()
	end
	local position = payload.Position
	local ability = payload.Ability
	if typeof(position) ~= "Vector3" or type(ability) ~= "string" then
		return
	end
	local radius = if type(payload.Radius) == "number" then payload.Radius else RULES.FxRadius
	local duration = if type(payload.Duration) == "number" then payload.Duration else RULES.FxDuration
	local color = RULES.FxColors[ability] or RULES.FxColors.Dash
	Fx.ring(position, radius, color, duration)
	Sound.play(if ability == CHIME then SOUND_CHIME else SOUND_WHOOSH, { position = position })
end

function AbilityController.init() end

function AbilityController.start()
	local screen = Ui.screen("Ability")
	screen.DisplayOrder = B.DisplayOrder

	local b = Ui.button({
		Name = "AbilityButton",
		Text = "",
		Visible = false,
		BackgroundColor3 = B.ReadyColor,
	})
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(B.CornerScale, 0)
	corner.Parent = b
	Ui.stroke(b)
	b.Parent = screen
	button = b
	Responsive.track(b)
	layout()
	Responsive.onChanged(function()
		layout()
		refresh()
	end)

	b.Activated:Connect(function()
		activate()
	end)
	ContextActionService:BindAction(ACTION_NAME, onAction, false, Enum.KeyCode.Q, Enum.KeyCode.ButtonY)

	Remotes.event("AbilityFx").OnClientEvent:Connect(onAbilityFx)

	while true do
		refresh()
		task.wait(B.Refresh)
	end
end

return AbilityController
