--!strict
-- Ability button (GDD 3.7): one round button whose ability follows the zone the player stands in.
-- Q / ButtonY / touch. Updraft moves the local character; the server applies Dash and Chime.
-- The local player's ring and sound are drawn instantly on use; AbilityFx from the server is drawn
-- for every other player with a pooled ring and a spatial sound.
-- Charges (T80): the state row carries Charges at server time At, MaxCharges and Cooldown; the client extrapolates
-- with workspace:GetServerTimeNow() and predicts its own use until the next "abilities" sync.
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
local CHARGES = Config.AbilityCharges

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
	Charges: number?,
	MaxCharges: number?,
	At: number?,
}

type Prediction = { Charges: number, At: number }

local AbilityController = {}

local localPlayer = Players.LocalPlayer
local button: TextButton? = nil
-- Local use predictions per family, used instead of the state row until the next "abilities" sync.
local predicted: { [string]: Prediction } = {}
local pipRow: Frame? = nil
local pips: { Frame } = {}
local pipFills: { Frame } = {}
local pipCount = 0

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

-- Effective cooldown of the row (seconds), clamped like the server's recharge.
local function cooldownOf(row: Row): number?
	local cooldown = row.Cooldown
	if type(cooldown) ~= "number" then
		return nil
	end
	return math.max(CHARGES.MinCooldown, cooldown)
end

-- Current charges and max of `family`: the local prediction or the state row, extrapolated to now.
-- Rows without the charge fields count as 1 of 1 (full).
local function chargesNow(family: string, row: Row): (number, number)
	local max = row.MaxCharges
	local cooldown = cooldownOf(row)
	local source: Prediction? = predicted[family]
	local stateCharges = row.Charges
	local stateAt = row.At
	if not source and type(stateCharges) == "number" and type(stateAt) == "number" then
		source = { Charges = stateCharges, At = stateAt }
	end
	if type(max) ~= "number" or not cooldown or not source then
		return 1, 1
	end
	local elapsed = math.max(0, workspace:GetServerTimeNow() - source.At)
	return math.min(max, source.Charges + elapsed / cooldown), max
end

local function clearPips()
	local row = pipRow
	if row then
		row:Destroy()
	end
	pipRow = nil
	pips = {}
	pipFills = {}
	pipCount = 0
end

-- Builds `count` round pips in a row inside the button (all Scale of the button), only when count changes.
local function ensurePips(b: TextButton, count: number)
	if count == pipCount and (count <= 1 or pipRow ~= nil) then
		return
	end
	clearPips()
	pipCount = count
	if count <= 1 then
		return
	end
	local row = Instance.new("Frame")
	row.Name = "ChargePips"
	row.BackgroundTransparency = 1
	row.AnchorPoint = Vector2.new(0.5, 0.5)
	row.Position = UDim2.fromScale(0.5, B.PipY)
	row.Size = UDim2.fromScale(B.PipRowWidth, B.PipSize)
	row.ZIndex = b.ZIndex + 1
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	-- PipGap is Scale of the button width; the list padding is Scale of the row width.
	list.Padding = UDim.new(B.PipGap / B.PipRowWidth, 0)
	list.Parent = row
	for i = 1, count do
		local pip = Instance.new("Frame")
		pip.Name = `Pip{i}`
		pip.LayoutOrder = i
		pip.BorderSizePixel = 0
		-- Square of the row height (= PipSize of the button height).
		pip.SizeConstraint = Enum.SizeConstraint.RelativeYY
		pip.Size = UDim2.fromScale(1, 1)
		pip.BackgroundColor3 = B.PipEmptyColor
		pip.ClipsDescendants = true
		pip.ZIndex = row.ZIndex + 1
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(B.CornerScale, 0)
		corner.Parent = pip
		local fill = Instance.new("Frame")
		fill.Name = "Fill"
		fill.BorderSizePixel = 0
		fill.Size = UDim2.fromScale(0, 1)
		fill.BackgroundColor3 = B.PipFillColor
		fill.Visible = false
		fill.ZIndex = pip.ZIndex + 1
		local fillCorner = Instance.new("UICorner")
		fillCorner.CornerRadius = UDim.new(B.CornerScale, 0)
		fillCorner.Parent = fill
		fill.Parent = pip
		pip.Parent = row
		pips[i] = pip
		pipFills[i] = fill
	end
	row.Parent = b
	pipRow = row
end

local function updatePips(b: TextButton, charges: number, max: number)
	ensurePips(b, max)
	if pipCount <= 1 then
		return
	end
	local full = math.floor(charges)
	local partial = charges - full
	for i = 1, pipCount do
		local pip = pips[i]
		local fill = pipFills[i]
		if i <= full then
			pip.BackgroundColor3 = B.PipFullColor
			fill.Visible = false
		elseif i == full + 1 then
			pip.BackgroundColor3 = B.PipEmptyColor
			fill.Size = UDim2.fromScale(partial, 1)
			fill.Visible = partial > 0
		else
			pip.BackgroundColor3 = B.PipEmptyColor
			fill.Visible = false
		end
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
	local charges, max = chargesNow(family, row)
	updatePips(b, charges, max)
	local cooldown = cooldownOf(row)
	if charges < 1 - CHARGES.Epsilon and cooldown then
		b.Text = tostring(math.ceil((1 - charges) * cooldown))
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
	local charges = chargesNow(family, row)
	if charges < 1 - CHARGES.Epsilon then
		return false
	end
	predicted[family] = { Charges = math.max(0, charges - 1), At = workspace:GetServerTimeNow() }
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
	-- A server sync (use, rejected use, refund, level, loadout) replaces every local prediction.
	State.onChanged(STATE_KEY, function()
		table.clear(predicted)
		refresh()
	end)

	while true do
		refresh()
		task.wait(B.Refresh)
	end
end

return AbilityController
