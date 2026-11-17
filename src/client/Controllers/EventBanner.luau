--!strict
-- Event moments (GDD 3.1, 3.8, 9): tide phase banners, Spring Tide warning, night/sunrise toasts, the Glow Hour
-- fanfare with a client-only lighthouse beam, and the weekday theme toast after the first state sync.
-- Display only: the clock is WorldClock, Glow Hour is the replicated workspace attribute "GlowUntil".
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Sound = require(Lib:WaitForChild("Sound"))

local State = require(script.Parent:WaitForChild("State"))
local Toasts = require(script.Parent:WaitForChild("Toasts"))
local TideController = require(script.Parent:WaitForChild("TideController"))

local E = Config.Events
local BEAM = E.Beam
local GLOW_ATTRIBUTE = "GlowUntil"
local LIGHTHOUSE_TAG = "Lighthouse"
local LAMP_NAME = "Lamp"
local SOUND_BELL = "tide_bell"
local SOUND_FANFARE = "event_fanfare"

local EventBanner = {}

local started = false
local warnedSpringAt: number? = nil
local warnedTideAt: number? = nil
local glowOn = false
local beam: Part? = nil
local beamStep: RBXScriptConnection? = nil
local beamAngle = 0
local lamp: BasePart? = nil

-- Tide ---------------------------------------------------------------------------------------------

local function onPhase(tide: WorldClock.TideState)
	Sound.play(SOUND_BELL)
	local phase = tide.Phase
	if phase == "Low" and tide.Spring then
		Toasts.banner("Spring Tide!", "The Sunken Shelf is open. Rare Glims are out!", Ui.colors.Accent, E.SpringBannerDuration)
		Sound.play(SOUND_FANFARE)
	elseif phase == "Low" then
		Toasts.banner("Low tide", "The flats are open. Flip shells!")
	elseif phase == "Rising" then
		Toasts.banner("The tide is rising", "Floaters are drifting to the shore.")
	elseif phase == "Falling" then
		Toasts.banner("Tide going out", `Low tide in {Config.Tide.FallDur} seconds.`)
	end
	-- High: bell only, no banner.
end

-- Once per Spring Tide: keyed by its start time.
local function checkSpringWarning(now: number, tide: WorldClock.TideState)
	local left = tide.NextSpringAt - now
	if left > 0 and left <= Config.Tide.WarnSpring and warnedSpringAt ~= tide.NextSpringAt then
		warnedSpringAt = tide.NextSpringAt
		local minutes = math.ceil(Config.Tide.WarnSpring / E.SecondsPerMinute)
		Toasts.banner(
			`Spring Tide in {minutes} minutes`,
			"The Sunken Shelf opens at the next low tide.",
			Ui.colors.Accent,
			E.SpringBannerDuration
		)
	end
end

-- Once per tide change (GDD 3.1: 30 s before), keyed by the boundary time. Only Low and High end in a tide change;
-- Rising and Falling are themselves the change and already get their own phase banner.
local function checkTideWarning(now: number, tide: WorldClock.TideState)
	if tide.Phase ~= "Low" and tide.Phase ~= "High" then
		return
	end
	local left = tide.EndsAt - now
	if left <= 0 or left > Config.Tide.WarnTide or warnedTideAt == tide.EndsAt then
		return
	end
	warnedTideAt = tide.EndsAt
	local seconds = math.ceil(left)
	if tide.Phase == "Low" then
		Toasts.banner("Tide turning", `The tide rises in {seconds} seconds. The flats will close.`)
	else
		Toasts.banner("Tide turning", `The tide starts going out in {seconds} seconds.`)
	end
end

-- Glow Hour beam -----------------------------------------------------------------------------------

-- The lighthouse may not be streamed in; any missing piece just hides the beam.
local function findLamp(): BasePart?
	for _, model in CollectionService:GetTagged(LIGHTHOUSE_TAG) do
		if model:IsDescendantOf(workspace) then
			local found = model:FindFirstChild(LAMP_NAME)
			if found and found:IsA("BasePart") then
				return found
			end
		end
	end
	return nil
end

local function makeBeam(): Part
	local part = Instance.new("Part")
	part.Name = "GlowBeam"
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = BEAM.Color
	part.Transparency = BEAM.Transparency
	part.Size = BEAM.Size
	return part
end

local function stepBeam(dt: number)
	local part = beam
	if part == nil then
		return
	end
	local l = lamp
	if l == nil or not l:IsDescendantOf(workspace) then
		lamp = nil
		part.Parent = nil
		return
	end
	beamAngle = (beamAngle + math.rad(BEAM.SpinDegPerSec) * dt) % (math.pi * 2)
	-- One end at the lamp: rotate around Y, then push the centre out by half the length.
	part.CFrame = CFrame.new(l.Position) * CFrame.Angles(0, beamAngle, 0) * CFrame.new(BEAM.Size.X / 2, 0, 0)
	if part.Parent == nil then
		part.Parent = workspace
	end
end

local function showBeam()
	if beam == nil then
		beam = makeBeam()
	end
	lamp = findLamp()
	if beamStep == nil then
		beamStep = RunService.Heartbeat:Connect(stepBeam)
	end
end

local function hideBeam()
	local conn = beamStep
	if conn then
		conn:Disconnect()
		beamStep = nil
	end
	local part = beam
	if part then
		part:Destroy()
		beam = nil
	end
	lamp = nil
end

local function checkGlow(announce: boolean)
	local active = WorldMods.glowActive()
	if active == glowOn then
		-- Re-acquire the lamp while active (it may stream in later).
		if active and lamp == nil then
			lamp = findLamp()
		end
		return
	end
	glowOn = active
	if active then
		if announce then
			Sound.play(SOUND_FANFARE)
		end
		showBeam()
	else
		hideBeam()
	end
end

-- Weekday ------------------------------------------------------------------------------------------

local function weekdayToast()
	State.ready()
	task.wait(E.WeekdayToastDelay)
	local row = Config.Weekdays[WorldClock.weekday() + 1]
	if row then
		Toasts.show(`{row.Name}: {row.Line}`, "event")
	end
end

-- Lifecycle ----------------------------------------------------------------------------------------

function EventBanner.start()
	if started then
		return
	end
	started = true

	TideController.phaseChanged:Connect(onPhase)
	TideController.nightChanged:Connect(function(night: boolean)
		if night then
			Toasts.show("Night falls. Night Glims are out.", "event")
		else
			Toasts.show("Sunrise.", "info")
		end
	end)

	-- Joining during Glow Hour shows the beam without the fanfare.
	checkGlow(false)
	workspace:GetAttributeChangedSignal(GLOW_ATTRIBUTE):Connect(function()
		checkGlow(true)
	end)
	CollectionService:GetInstanceAddedSignal(LIGHTHOUSE_TAG):Connect(function()
		if glowOn then
			lamp = findLamp()
		end
	end)

	task.spawn(weekdayToast)

	-- Session-long by design (no GUI to outlive): the signals above and this poll run until the client leaves.
	-- The only per-frame work, the beam's Heartbeat, is disconnected in hideBeam when Glow Hour ends.
	task.spawn(function()
		while true do
			local now = WorldClock.now()
			local tide = WorldClock.tide(now)
			checkTideWarning(now, tide)
			checkSpringWarning(now, tide)
			checkGlow(true)
			task.wait(E.PollInterval)
		end
	end)
end

return EventBanner
