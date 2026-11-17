--!strict
-- Settings panel (T54), opened by the HUD gear button. Tabs come from Config.Settings.Tabs; the Volume tab has
-- two 0..100 % sliders: "Sound" (master, every sound) and "Ambience" (only SoundLib.isAmbient sounds).
-- Sliders drag with mouse and touch; gamepad / precise steps use the [-] [+] buttons beside each track.
-- Changes apply live through Sound.setMasterVolume / setAmbienceVolume and are saved on the server with
-- SetVolume: at most one send per Config.Settings.SendThrottle while dragging plus a trailing send that carries
-- the released value. The saved values arrive in the "settings" state key and are applied once.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Panel = require(Lib:WaitForChild("Panel"))
local Ui = require(Lib:WaitForChild("Ui"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local Sound = require(Lib:WaitForChild("Sound"))

local State = require(script.Parent:WaitForChild("State"))

local S = Config.Settings
local P = Config.Panel
local STATE_KEY = "settings"
local PANEL_NAME = "Settings"

type Slider = {
	bar: Frame,
	fill: Frame,
	knob: Frame,
	percent: TextLabel,
	get: () -> number,
	set: (v: number) -> (),
}

local SettingsPanel = {}

local panel: Panel.PanelObj? = nil
local sliders: { Slider } = {}
local started = false
local userChanged = false -- the player moved a slider before the saved values arrived: keep their choice
local applied = false

-- Drag state: the slider being dragged and the input that started it (mouse button or touch).
local dragSlider: Slider? = nil
local dragInput: InputObject? = nil

-- Save throttle.
local lastSentAt = -math.huge
local sendQueued = false
local sentMaster: number? = nil
local sentAmbience: number? = nil

local function sendNow()
	local master = Sound.getMasterVolume()
	local ambience = Sound.getAmbienceVolume()
	if master == sentMaster and ambience == sentAmbience then
		return
	end
	lastSentAt = os.clock()
	sentMaster = master
	sentAmbience = ambience
	local ok, err = pcall(function()
		Remotes.event("SetVolume"):FireServer(master, ambience)
	end)
	if not ok then
		warn(`[SettingsPanel] SetVolume failed: {tostring(err)}`)
	end
end

-- Sends now when the throttle allows, otherwise once at the end of the window with the values at that time.
local function queueSave()
	if sendQueued then
		return
	end
	local waitFor = lastSentAt + S.SendThrottle - os.clock()
	if waitFor <= 0 then
		sendNow()
		return
	end
	sendQueued = true
	task.delay(waitFor, function()
		sendQueued = false
		sendNow()
	end)
end

local function paint(slider: Slider)
	local v = slider.get()
	slider.fill.Size = UDim2.fromScale(v, 1)
	slider.knob.Position = UDim2.fromScale(v, 0.5)
	slider.percent.Text = tostring(math.floor(v * P.PercentScale + 0.5)) .. S.PercentSuffix
end

local function paintAll()
	for _, slider in sliders do
		paint(slider)
	end
end

local function setFrom(slider: Slider, v: number)
	userChanged = true
	slider.set(math.clamp(v, 0, 1))
	paint(slider)
end

local function setFromScreenX(slider: Slider, x: number)
	local width = slider.bar.AbsoluteSize.X
	if width <= 0 then
		return
	end
	setFrom(slider, (x - slider.bar.AbsolutePosition.X) / width)
end

local function isPress(input: InputObject): boolean
	local t = input.UserInputType
	return t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch
end

local function endDrag()
	if dragSlider == nil then
		return
	end
	dragSlider = nil
	dragInput = nil
	queueSave()
end

local function makeSlider(list: ScrollingFrame, order: number, title: string, get: () -> number, set: (v: number) -> ())
	local height = if Responsive.isTouch() then S.SliderRowHeightTouch else S.SliderRowHeight
	local row = Panel.row(list, height)
	row.Name = title
	row.LayoutOrder = order
	local pad = P.RowTextPad
	local lineFrac = S.SliderLineFrac
	local controlsY = (1 + lineFrac) / 2

	Ui.label({
		Name = "Title",
		Text = title,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(pad, 0),
		Size = UDim2.new(0.5, -pad, lineFrac, 0),
		Parent = row,
	})
	local percent = Ui.label({
		Name = "Percent",
		Text = "",
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -pad, 0, 0),
		Size = UDim2.new(0.5, -pad, lineFrac, 0),
		Parent = row,
	})

	local minus = Panel.button(row, "-")
	minus.Name = "Minus"
	minus.AnchorPoint = Vector2.new(0, 0.5)
	minus.Position = UDim2.new(0, pad, controlsY, 0)
	local plus = Panel.button(row, "+")
	plus.Name = "Plus"
	plus.AnchorPoint = Vector2.new(1, 0.5)
	plus.Position = UDim2.new(1, -pad, controlsY, 0)

	-- Hit area between the buttons; the visible bar is inset by half a knob so the knob stays inside.
	local side = pad + P.ButtonMin.X + S.SliderGap
	local hit = Ui.button({
		Name = "Track",
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Selectable = false, -- gamepad uses the -/+ buttons
		Position = UDim2.new(0, side, lineFrac, 0),
		Size = UDim2.new(1, -side * 2, 1 - lineFrac, 0),
		Parent = row,
	})
	local bar = Ui.frame({
		Name = "Bar",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, S.KnobSize / 2, 0.5, 0),
		Size = UDim2.new(1, -S.KnobSize, 0, S.TrackHeight),
		BackgroundColor3 = S.TrackColor,
		BackgroundTransparency = 0,
		Parent = hit,
	})
	Ui.corner(bar)
	local fill = Ui.frame({
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Ui.colors.Accent,
		BackgroundTransparency = 0,
		Parent = bar,
	})
	Ui.corner(fill)
	local knob = Ui.frame({
		Name = "Knob",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(S.KnobSize, S.KnobSize),
		BackgroundColor3 = Ui.colors.Text,
		BackgroundTransparency = 0,
		ZIndex = 2,
		Parent = bar,
	})
	local knobCorner = Instance.new("UICorner")
	knobCorner.CornerRadius = UDim.new(S.CornerScale, 0)
	knobCorner.Parent = knob
	Ui.stroke(knob, Ui.colors.Accent)

	local slider: Slider = { bar = bar, fill = fill, knob = knob, percent = percent, get = get, set = set }
	table.insert(sliders, slider)

	hit.InputBegan:Connect(function(input: InputObject)
		if not isPress(input) then
			return
		end
		dragSlider = slider
		dragInput = input
		setFromScreenX(slider, input.Position.X)
		queueSave()
	end)
	minus.Activated:Connect(function()
		setFrom(slider, get() - S.Step)
		queueSave()
	end)
	plus.Activated:Connect(function()
		setFrom(slider, get() + S.Step)
		queueSave()
	end)
	paint(slider)
end

local function buildVolume(body: Frame)
	local list = Panel.list(body)
	makeSlider(list, 1, S.MasterLabel, Sound.getMasterVolume, Sound.setMasterVolume)
	makeSlider(list, 2, S.AmbienceLabel, Sound.getAmbienceVolume, Sound.setAmbienceVolume)
end

local function savedValue(v: any): number?
	if type(v) == "number" and v == v then
		return math.clamp(v, 0, 1)
	end
	return nil
end

-- Applies the saved values once, when the first "settings" state arrives (unless the player already moved a slider).
local function onSettings(value: any)
	if applied or type(value) ~= "table" then
		return
	end
	applied = true
	if userChanged then
		return
	end
	local master = savedValue(value.Master)
	local ambience = savedValue(value.Ambience)
	if master then
		Sound.setMasterVolume(master)
	end
	if ambience then
		Sound.setAmbienceVolume(ambience)
	end
	-- What the server holds now; avoids re-sending identical values.
	sentMaster = Sound.getMasterVolume()
	sentAmbience = Sound.getAmbienceVolume()
	paintAll()
end

function SettingsPanel.toggle()
	local p = panel
	if p then
		p.toggle()
	end
end

function SettingsPanel.init()
	if panel ~= nil then
		return
	end
	local p = Panel.create({ Name = PANEL_NAME, Title = S.Title, Tabs = S.Tabs })
	panel = p
	local body = p.Tabs[S.VolumeTab]
	if body then
		buildVolume(body)
	else
		warn(`[SettingsPanel] tab "{S.VolumeTab}" is not in Config.Settings.Tabs`)
	end
	p.onOpen(paintAll)
end

function SettingsPanel.start()
	if started then
		return
	end
	started = true

	-- Session-long by design: the panel and its sliders are built once in init and never rebuilt, so these
	-- connections (and the per-slider ones in makeSlider, owned by their Instances) live as long as the client.
	UserInputService.InputChanged:Connect(function(input: InputObject)
		local slider = dragSlider
		local start = dragInput
		if slider == nil or start == nil then
			return
		end
		local mouseDrag = start.UserInputType == Enum.UserInputType.MouseButton1
			and input.UserInputType == Enum.UserInputType.MouseMovement
		if mouseDrag or input == start then
			setFromScreenX(slider, input.Position.X)
			queueSave()
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local start = dragInput
		if start == nil then
			return
		end
		local mouseUp = start.UserInputType == Enum.UserInputType.MouseButton1
			and input.UserInputType == Enum.UserInputType.MouseButton1
		if input == start or mouseUp then
			endDrag()
		end
	end)
	local p = panel
	if p then
		-- Closing mid-drag still saves the value.
		p.Gui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not p.Gui.Enabled then
				endDrag()
			end
		end)
	end

	State.onChanged(STATE_KEY, onSettings)
end

return SettingsPanel
