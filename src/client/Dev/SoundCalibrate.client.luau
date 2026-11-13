--!strict
-- Studio-only sound level calibration. Never required by game code; does nothing in a live server.
-- Enabled by Config.Sound.Calibrate = true or the Workspace attribute "SoundCalibrate" = true.
-- For every one-shot sound with an asset ID that is not in Config.Sound.Exempt it plays the sound once through
-- AudioPlayer -> AudioChannelMixer(Mono, "Center" pin, as in SoundLib) -> AudioAnalyzer, averages
-- AudioAnalyzer.RmsLevel over playback and prints a ready-to-paste Gain table:
--   Gain[name] = TargetLevel / measuredRms, clamped to GainMin..GainMax.
-- The player hears nothing: the only wire to an AudioDeviceOutput goes through an AudioFader at
-- Config.Sound.CalibrateMonitorVolume (0). That wire exists so the graph is rendered like a playing sound.
-- RMS is a convenience, not LUFS: paste the table into Config.Sound.Gain and confirm by ear.
-- A sound that cannot be measured (failed to load, or no signal reached the analyzer) is skipped and listed.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

if not RunService:IsStudio() then
	return
end

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared:WaitForChild("Assets"))
local Config = require(Shared:WaitForChild("Config"))

local CFG = Config.Sound
if not (CFG.Calibrate or workspace:GetAttribute("SoundCalibrate") == true) then
	return
end

local MONO_PIN = "Center"

local function wire(source: Instance, target: Instance, targetPin: string?, parent: Instance)
	local w = Instance.new("Wire")
	w.SourceInstance = source
	w.TargetInstance = target
	if targetPin then
		w.TargetName = targetPin
	end
	w.Parent = parent
end

-- Returns the measured RMS, or nil plus a reason when the sound could not be measured.
local function measure(id: string, container: Instance): (number?, string?)
	local player = Instance.new("AudioPlayer")
	player.Asset = id
	player.Parent = container
	local mixer = Instance.new("AudioChannelMixer")
	mixer.Layout = Enum.AudioChannelLayout.Mono
	mixer.Parent = container
	local analyzer = Instance.new("AudioAnalyzer")
	analyzer.Parent = container
	local monitor = Instance.new("AudioFader")
	monitor.Volume = CFG.CalibrateMonitorVolume
	monitor.Parent = container
	local out = Instance.new("AudioDeviceOutput")
	out.Parent = container

	wire(player, mixer, MONO_PIN, container)
	wire(mixer, analyzer, nil, container)
	wire(mixer, monitor, nil, container)
	wire(monitor, out, nil, container)

	local deadline = os.clock() + CFG.LoadTimeout
	repeat
		task.wait()
	until player.IsReady or os.clock() >= deadline
	if not player.IsReady then
		return nil, "failed to load"
	end

	local sumSquares = 0
	local samples = 0
	local ended = false
	local conn = player.Ended:Connect(function()
		ended = true
	end)
	player:Play()
	local stopAt = os.clock() + CFG.CalibrateMaxSeconds
	while not ended and os.clock() < stopAt do
		RunService.Heartbeat:Wait()
		local rms = analyzer.RmsLevel
		if rms > CFG.CalibrateFloor then
			sumSquares += rms * rms
			samples += 1
		end
	end
	conn:Disconnect()
	player:Stop()
	if samples == 0 then
		return nil, "silent (no RMS above CalibrateFloor)"
	end
	return math.sqrt(sumSquares / samples), nil
end

task.delay(CFG.CalibrateStartDelay, function()
	local exempt: { [string]: boolean } = {}
	for _, name in CFG.Exempt do
		exempt[name] = true
	end

	local root = Instance.new("Folder")
	root.Name = "SoundCalibrate"
	root.Parent = SoundService

	local lines: { string } = {}
	local skipped: { string } = {}
	print(("[SoundCalibrate] measuring, TargetLevel = %.4f"):format(CFG.TargetLevel))
	for _, name in CFG.OneShots do
		local id = Assets.get(name)
		if exempt[name] or id == nil or id == "" then
			continue
		end
		local container = Instance.new("Folder")
		container.Name = name
		container.Parent = root
		local ok, rms, reason = pcall(measure, id, container)
		container:Destroy()
		if ok and rms then
			local gain = math.clamp(CFG.TargetLevel / rms, CFG.GainMin, CFG.GainMax)
			table.insert(lines, ("\t\t\t%s = %.2f, -- rms %.4f"):format(name, gain, rms))
		else
			local why = if ok then reason or "unknown" else tostring(rms)
			table.insert(skipped, ("%s (%s)"):format(name, why))
		end
		task.wait(CFG.CalibrateGap)
	end
	root:Destroy()

	print("[SoundCalibrate] paste into Config.Sound:\n\t\tGain = {\n" .. table.concat(lines, "\n") .. "\n\t\t} :: { [string]: number },")
	if #skipped > 0 then
		warn("[SoundCalibrate] skipped: " .. table.concat(skipped, ", "))
	end
end)
