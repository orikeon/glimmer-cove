--!strict
-- HUD (GDD 9): pearl pill, tide card, bucket bar, XP bar, level chip, Home chip, settings gear (top-right, T54).
-- The ScreenGui "HUD" is built in init (the loading screen waits for it); values are wired in start.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Format"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local Sound = require(Lib:WaitForChild("Sound"))

local State = require(script.Parent:WaitForChild("State"))
local SettingsPanel = require(script.Parent:WaitForChild("SettingsPanel"))

local H = Config.Hud
local G = Config.Goal
local SET = Config.Settings

local PHASE_TEXT: { [string]: string } = {
	Low = "Low tide",
	Rising = "Tide rising",
	High = "High tide",
	Falling = "Tide falling",
}

type Bar = { back: Frame, fill: Frame }

local Hud = {}

local gui: ScreenGui? = nil
local built = false
local started = false

-- Pill
local pill: Frame
local pearlLabel: TextLabel
local shellLabel: TextLabel
local pearlValue: NumberValue
local pearlTarget: number? = nil
local pearlTween: Tween? = nil

-- Tide card
local card: Frame
local cardCorner: UICorner
local tideLabel: TextLabel
local tideBar: Bar
local springLabel: TextLabel
local lighthouseLabel: TextLabel
local lighthouseBar: Bar
local lighthouseShown = false

-- Bottom stack
local bucketBar: Bar
local bucketLabel: TextLabel
local bucketPulse: Tween? = nil
local xpBar: Bar
local levelChip: TextLabel
local levelCorner: UICorner
local homeChip: TextButton
local homeCorner: UICorner
local homeReadyAt = 0

-- Settings gear
local gearButton: TextButton

local function makeBar(parent: Instance, name: string, color: Color3): Bar
	local back = Ui.frame({
		Name = name,
		BackgroundTransparency = Ui.colors.PanelTransparency,
		Parent = parent,
	})
	Ui.corner(back)
	local fill = Ui.frame({
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = color,
		BackgroundTransparency = 0,
		Parent = back,
	})
	Ui.corner(fill)
	return { back = back, fill = fill }
end

local function fraction(a: number, b: number): number
	if b <= 0 or a ~= a or b ~= b then
		return 0
	end
	return math.clamp(a / b, 0, 1)
end

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

-- Layout ------------------------------------------------------------------------------------

local function layoutCard()
	local size = Responsive.goalSize()
	card.Position = Responsive.goalPosition()
	card.Size = UDim2.fromOffset(size.X, size.Y)

	-- T56: one factor (Config.Hud.TideCardScalePhone on the phone layout, 1 on desktop) scales the card size
	-- (via goalSize), padding, bar height, row gap and corner; the TextScaled rows grow with their height.
	local k = Responsive.tideCardScale()
	local pad = G.Pad * k
	local barH = H.TideBarHeight * k
	local rowGap = H.TideRowGap * k
	cardCorner.CornerRadius = UDim.new(0, Config.Ui.CornerRadius * k)
	local inner = size.Y - 2 * pad
	local width = size.X - 2 * pad
	local texts = if lighthouseShown then 3 else 2
	local bars = if lighthouseShown then 2 else 1
	local gaps = texts + bars - 1
	local textH = math.max(0, (inner - bars * barH - gaps * rowGap) / texts)

	local y = pad
	local function place(obj: GuiObject, h: number)
		obj.Position = UDim2.fromOffset(pad, y)
		obj.Size = UDim2.fromOffset(width, h)
		y += h + rowGap
	end
	place(tideLabel, textH)
	place(tideBar.back, barH)
	place(springLabel, textH)
	lighthouseLabel.Visible = lighthouseShown
	lighthouseBar.back.Visible = lighthouseShown
	if lighthouseShown then
		place(lighthouseLabel, textH)
		place(lighthouseBar.back, barH)
	end
end

local function layout()
	if not built then
		return
	end
	local pillSize = Responsive.pillSize()
	pill.Position = UDim2.new(0.5, 0, 0, Responsive.pillTop())
	pill.Size = UDim2.fromOffset(pillSize.X, pillSize.Y)

	layoutCard()

	-- Bars at the bottom centre (narrower on the touch layout); Level / Home chips beside them, between the
	-- thumbstick and jump corners (Responsive.narrow lifts the stack only when that row does not fit).
	local barBottom = Responsive.barBottom()
	local barSize = Responsive.barSize()
	bucketBar.back.Position = UDim2.new(0.5, 0, 1, -barBottom)
	bucketBar.back.Size = UDim2.fromOffset(barSize.X, barSize.Y)

	xpBar.back.Position = UDim2.new(0.5, 0, 1, -(barBottom + barSize.Y + H.XpBarGap))
	xpBar.back.Size = UDim2.fromOffset(barSize.X, H.XpBarHeight)

	-- T56: chips (size, gap, corner; TextScaled text follows) are Config.Responsive.PhoneButtonScale larger on
	-- the phone layout, unchanged on desktop.
	local chipGap = Responsive.chipGap()
	local chipCorner = UDim.new(0, Config.Ui.CornerRadius * Responsive.buttonScale())
	local levelSize = Responsive.levelChipSize()
	levelChip.Position = Responsive.sideChipPosition(-1, levelSize, chipGap, H.ChipNarrowAbove)
	levelChip.Size = UDim2.fromOffset(levelSize.X, levelSize.Y)
	levelCorner.CornerRadius = chipCorner

	local homeSize = Responsive.homeChipSize()
	homeChip.Position = Responsive.sideChipPosition(1, homeSize, chipGap, H.ChipNarrowAbove)
	homeChip.Size = UDim2.fromOffset(homeSize.X, homeSize.Y)
	homeCorner.CornerRadius = chipCorner

	-- Top-right corner: clear of the centred pill/banner/toasts, the top-left tide card and the left side menu.
	local touch = Responsive.phoneLayout()
	local gearSize = if touch then SET.ButtonSizeTouch else SET.ButtonSize
	local gearMargin = if touch then SET.ButtonMarginTouch else SET.ButtonMargin
	local gearTop = if touch then SET.ButtonTopTouch else SET.ButtonTop
	gearButton.Position = UDim2.new(1, -gearMargin, 0, gearTop)
	gearButton.Size = UDim2.fromOffset(gearSize, gearSize)
end

-- Gear icon from Frames (no asset, no font glyph): GearTeeth / 2 bars through the centre make the teeth,
-- an accent body disc covers their middle and a panel-coloured hole sits on top.
local function drawGear(button: TextButton)
	local function disc(name: string, frac: number, color: Color3, z: number)
		local f = Ui.frame({
			Name = name,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(frac, frac),
			BackgroundColor3 = color,
			BackgroundTransparency = 0,
			ZIndex = z,
			Parent = button,
		})
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(SET.CornerScale, 0)
		corner.Parent = f
	end
	local zTooth = 1
	local zBody = zTooth + 1
	local zHole = zBody + 1
	local bars = math.max(1, math.floor(SET.GearTeeth / 2))
	local halfTurn = math.deg(math.pi)
	for i = 0, bars - 1 do
		Ui.frame({
			Name = "Tooth",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(SET.ToothWidthFrac, SET.ToothLengthFrac),
			Rotation = i * halfTurn / bars,
			BackgroundColor3 = Ui.colors.Accent,
			BackgroundTransparency = 0,
			ZIndex = zTooth,
			Parent = button,
		})
	end
	disc("Body", SET.BodyFrac, Ui.colors.Accent, zBody)
	disc("Hole", SET.HoleFrac, Ui.colors.Panel, zHole)
end

-- Build -------------------------------------------------------------------------------------

local function build(screen: ScreenGui)
	-- Pill
	pill = Ui.frame({ Name = "Pill", AnchorPoint = Vector2.new(0.5, 0), Parent = screen })
	Ui.corner(pill, math.floor(H.PillSize.Y / 2))
	Ui.stroke(pill, Ui.colors.Accent)
	pearlLabel = Ui.label({
		Name = "Pearls",
		Position = UDim2.new(0, H.PillPad, 0, 0),
		Size = UDim2.new(H.PillPearlFrac, -H.PillPad, 1, 0),
		Text = "0",
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = pill,
	})
	shellLabel = Ui.label({
		Name = "Shells",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -H.PillPad, 0.5, 0),
		Size = UDim2.new(1 - H.PillPearlFrac, -H.PillPad, 0.6, 0),
		Text = "★ 0",
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = pill,
	})
	pearlValue = Instance.new("NumberValue")
	pearlValue.Name = "PearlCount"
	pearlValue.Parent = pill
	pearlValue.Changed:Connect(function(v: number)
		pearlLabel.Text = Format.number(v)
	end)
	Responsive.track(pill)

	-- Tide card
	card = Ui.frame({ Name = "TideCard", Parent = screen })
	cardCorner = Ui.corner(card)
	tideLabel = Ui.label({ Name = "Tide", Text = "", TextXAlignment = Enum.TextXAlignment.Left, Parent = card })
	tideBar = makeBar(card, "TideBar", Ui.colors.Accent)
	springLabel = Ui.label({
		Name = "Spring",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	lighthouseLabel = Ui.label({
		Name = "Lighthouse",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Visible = false,
		Parent = card,
	})
	lighthouseBar = makeBar(card, "LighthouseBar", Ui.colors.Good)
	lighthouseBar.back.Visible = false
	Responsive.track(card)

	-- Bucket bar
	bucketBar = makeBar(screen, "BucketBar", Ui.colors.Accent)
	bucketBar.back.AnchorPoint = Vector2.new(0.5, 1)
	bucketLabel = Ui.label({
		Name = "Label",
		Position = UDim2.fromOffset(H.TankLabelInset.X, H.TankLabelInset.Y),
		Size = UDim2.new(1, -2 * H.TankLabelInset.X, 1, -2 * H.TankLabelInset.Y),
		Text = "Bucket 0/0",
		ZIndex = H.TankLabelZIndex,
		Parent = bucketBar.back,
	})
	Ui.stroke(bucketLabel, H.TankLabelStrokeColor, H.TankLabelStrokeThickness)
	Responsive.track(bucketBar.back)

	-- XP bar
	xpBar = makeBar(screen, "XpBar", H.XpColor)
	xpBar.back.AnchorPoint = Vector2.new(0.5, 1)
	Responsive.track(xpBar.back)

	-- Level chip
	levelChip = Ui.label({
		Name = "LevelChip",
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = Ui.colors.PanelTransparency,
		BackgroundColor3 = Ui.colors.Panel,
		Text = "Lv 1",
		Parent = screen,
	})
	levelCorner = Ui.corner(levelChip)
	Ui.stroke(levelChip, Ui.colors.Accent)
	Responsive.track(levelChip)

	-- Home chip
	homeChip = Ui.button({
		Name = "HomeChip",
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundColor3 = Ui.colors.Panel,
		BackgroundTransparency = Ui.colors.PanelTransparency,
		Text = "Home",
		Parent = screen,
	})
	homeCorner = Ui.corner(homeChip)
	Ui.stroke(homeChip, Ui.colors.Accent)
	Responsive.track(homeChip)

	-- Settings gear (round)
	gearButton = Ui.button({
		Name = "SettingsButton",
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = Ui.colors.Panel,
		BackgroundTransparency = Ui.colors.PanelTransparency,
		Text = "",
		Parent = screen,
	})
	local gearCorner = Instance.new("UICorner")
	gearCorner.CornerRadius = UDim.new(SET.CornerScale, 0)
	gearCorner.Parent = gearButton
	Ui.stroke(gearButton, Ui.colors.Accent)
	drawGear(gearButton)
	Responsive.track(gearButton)

	built = true
end

-- Values ------------------------------------------------------------------------------------

local function setPearls(value: any)
	local target = num(value)
	local previous = pearlTarget
	pearlTarget = target
	local running = pearlTween
	if running then
		running:Cancel()
		pearlTween = nil
	end
	if previous == nil then
		pearlValue.Value = target
		pearlLabel.Text = Format.number(target)
		return
	end
	if target > previous then
		Ui.pop(pill)
	end
	pearlTween = Ui.tween(pearlValue, H.CountTime, { Value = target })
end

local function setShells(value: any)
	shellLabel.Text = "★ " .. Format.number(num(value))
end

local function refreshBucket()
	local items = State.get("bucket")
	local stats = State.get("stats")
	local count = if type(items) == "table" then #items else 0
	local cap = if type(stats) == "table" then num(stats.BucketCap) else 0
	bucketLabel.Text = `Bucket {count}/{cap}`
	Ui.tween(bucketBar.fill, H.FillTweenTime, { Size = UDim2.fromScale(fraction(count, cap), 1) })

	local full = cap > 0 and count >= cap
	if full then
		bucketBar.fill.BackgroundColor3 = Ui.colors.Good
		if bucketPulse == nil then
			bucketBar.fill.BackgroundTransparency = 0
			local info = TweenInfo.new(H.FullPulseTime, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
			local tween = TweenService:Create(bucketBar.fill, info, { BackgroundTransparency = H.FullPulseTransparency })
			tween:Play()
			bucketPulse = tween
		end
	else
		local pulse = bucketPulse
		if pulse then
			pulse:Cancel()
			bucketPulse = nil
		end
		bucketBar.fill.BackgroundTransparency = 0
		bucketBar.fill.BackgroundColor3 = Ui.colors.Accent
	end
end

local function refreshXp()
	local frac = fraction(num(State.get("xp")), num(State.get("xpNext")))
	Ui.tween(xpBar.fill, H.FillTweenTime, { Size = UDim2.fromScale(frac, 1) })
end

local function setLevel(value: any)
	levelChip.Text = `Lv {math.floor(num(value))}`
end

local function refreshTide()
	local now = WorldClock.now()
	local tide = WorldClock.tide(now)
	local text = `{PHASE_TEXT[tide.Phase] or tide.Phase} {Format.time(tide.EndsAt - now)}`
	if WorldClock.isNight(now) then
		text ..= " (night)"
	end
	tideLabel.Text = text
	tideBar.fill.Size = UDim2.fromScale(math.clamp(tide.Progress, 0, 1), 1)

	if WorldClock.springActive(now) then
		springLabel.Text = "Spring Tide now!"
	else
		springLabel.Text = `Spring Tide in {Format.time(tide.NextSpringAt - now)}`
	end

	local goal = Workspace:GetAttribute("LighthouseGoal")
	local show = type(goal) == "number" and goal > 0
	if show ~= lighthouseShown then
		lighthouseShown = show
		layoutCard()
	end
	if show then
		local g = goal :: number
		local progress = num(Workspace:GetAttribute("LighthouseProgress"))
		lighthouseLabel.Text = `Lighthouse {math.floor(progress)}/{math.floor(g)}`
		lighthouseBar.fill.Size = UDim2.fromScale(fraction(progress, g), 1)
	end
end

local function onHomePressed()
	local now = os.clock()
	if now < homeReadyAt then
		return
	end
	homeReadyAt = now + Config.Travel.Cooldown
	Remotes.event("GoHome"):FireServer()
	Sound.play("ui_click")
	Ui.pop(homeChip)
	homeChip.AutoButtonColor = false
	task.spawn(function()
		while true do
			local left = homeReadyAt - os.clock()
			if left <= 0 then
				break
			end
			homeChip.Text = tostring(math.ceil(left))
			task.wait(H.HomeTick)
		end
		homeChip.Text = "Home"
		homeChip.AutoButtonColor = true
	end)
end

-- Lifecycle ---------------------------------------------------------------------------------

function Hud.init()
	if gui ~= nil then
		return
	end
	local screen = Ui.screen("HUD")
	screen.DisplayOrder = H.DisplayOrder
	gui = screen
	build(screen)
	layout()
	Responsive.onChanged(layout)
end

function Hud.start()
	if started or not built then
		return
	end
	started = true

	-- Tide card runs from the shared clock, so it does not need state.
	refreshTide()
	task.spawn(function()
		while gui ~= nil and gui.Parent ~= nil do
			task.wait(H.TideRefresh)
			refreshTide()
		end
	end)

	homeChip.Activated:Connect(onHomePressed)
	gearButton.Activated:Connect(function()
		Sound.play("ui_click")
		Ui.pop(gearButton)
		SettingsPanel.toggle()
	end)

	State.ready()

	State.onChanged("pearls", setPearls)
	State.onChanged("shells", setShells)
	State.onChanged("level", setLevel)
	State.onChanged("xp", function()
		refreshXp()
	end)
	State.onChanged("xpNext", function()
		refreshXp()
	end)
	State.onChanged("bucket", function()
		refreshBucket()
	end)
	State.onChanged("stats", function()
		refreshBucket()
	end)
	refreshBucket()
	refreshXp()
end

return Hud
