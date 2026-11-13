--!strict
-- Studio-only sound level calibration. Never required by game code; does nothing in a live server.
-- Enabled by Config.Sound.Calibrate = true or the Workspace attribute "SoundCalibrate" = true.
-- For every one-shot sound with an asset ID that is not in Config.Sound.Exempt it plays the sound once on a
-- route the player does not hear (AudioPlayer -> AudioChannelMixer(Mono) -> AudioAnalyzer, no output),
-- averages AudioAnalyzer.RmsLevel over playback and prints a ready-to-paste Gain table:
--   Gain[name] = TargetLevel / measuredRms, clamped to GainMin..GainMax.
-- RMS is a convenience, not LUFS: paste the table into Config.Sound.Gain and confirm by ear.
-- NOTE: assumes an AudioAnalyzer analyses its input without being wired to an output (as in mic level
-- meters). The first measured sound prints an "API check" line: whether AudioChannelMixer.Layout accepted
-- Mono, which input pin was used and whether both Wires report Connected. On failure it warns and measures
-- the unmixed signal (player wired straight to the analyzer).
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

local function make(className: string): any
	local ok, inst = pcall(Instance.new, className)
	if ok then
		return inst
	end
	return nil
end

local function wire(source: Instance, target: Instance, targetPin: string?, parent: Instance): any
	local w = make("Wire")
	if w == nil then
		return nil
	end
	w.SourceInstance = source
	w.TargetInstance = target
	if targetPin then
		pcall(function()
			w.TargetName = targetPin
		end)
	end
	w.Parent = parent
	return w
end

-- Strict: an unreadable Wire.Connected is reported as a failure, never assumed to work.
local function wireState(w: any): (boolean, string?)
	local ok, connected = pcall(function()
		return w.Connected
	end)
	if not ok then
		return false, "Wire.Connected is not readable"
	end
	if connected ~= true then
		return false, "Wire.Connected is false"
	end
	return true, nil
end

local monoReported = false
-- Printed once: the API check the reviewer asked for (Layout, input pin, Connected) as seen in this Studio.
local function reportMono(ok: boolean, detail: string)
	if monoReported then
		return
	end
	monoReported = true
	if ok then
		print("[SoundCalibrate] API check: mono route OK (" .. detail .. ")")
	else
		warn("[SoundCalibrate] API check: mono route FAILED (" .. detail .. "); measuring the unmixed signal instead")
	end
end

-- Builds AudioPlayer -> AudioChannelMixer(Mono) -> analyzer. Returns the wires, or nil plus the reason.
local function connectMono(player: Instance, analyzer: Instance, container: Instance): (any, any, any, string?)
	local mixer = make("AudioChannelMixer")
	if mixer == nil then
		return nil, nil, nil, "AudioChannelMixer cannot be created"
	end
	local okLayout, layout = pcall(function()
		mixer.Layout = Enum.AudioChannelLayout.Mono
		return mixer.Layout
	end)
	if not okLayout or layout ~= Enum.AudioChannelLayout.Mono then
		mixer:Destroy()
		return nil, nil, nil, "AudioChannelMixer.Layout cannot be set to Mono"
	end
	local pin = MONO_PIN
	local okPins, pins = pcall(function()
		return mixer:GetInputPins()
	end)
	if okPins and typeof(pins) == "table" and typeof(pins[1]) == "string" then
		pin = pins[1]
	end
	mixer.Parent = container
	local a = wire(player, mixer, pin, container)
	local b = wire(mixer, analyzer, nil, container)
	if a == nil or b == nil then
		mixer:Destroy()
		return nil, nil, nil, "Wire cannot be created"
	end
	return mixer, a, b, "input pin '" .. pin .. "'"
end

-- Returns the measured RMS, or nil plus a reason when the sound could not be measured.
local function measure(id: string, container: Instance): (number?, string?)
	local player = make("AudioPlayer")
	local analyzer = make("AudioAnalyzer")
	if player == nil or analyzer == nil then
		return nil, "Audio API unavailable"
	end
	player.Asset = id
	player.Parent = container
	analyzer.Parent = container

	local mixer, inWire, outWire, detail = connectMono(player, analyzer, container)

	local deadline = os.clock() + CFG.LoadTimeout
	repeat
		task.wait()
	until player.IsReady or os.clock() >= deadline
	if not player.IsReady then
		return nil, "failed to load"
	end

	-- Wires have had at least one frame to resolve; check them strictly.
	if mixer == nil then
		reportMono(false, detail or "unknown")
		wire(player, analyzer, nil, container)
	else
		local okIn, whyIn = wireState(inWire)
		local okOut, whyOut = wireState(outWire)
		if okIn and okOut then
			reportMono(true, "Layout=Mono, " .. (detail or "?"))
		else
			reportMono(false, if not okIn then (detail or "input") .. ": " .. (whyIn or "?") else "mixer output: " .. (whyOut or "?"))
			mixer:Destroy()
			wire(player, analyzer, nil, container)
		end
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
		if typeof(rms) == "number" and rms > CFG.CalibrateFloor then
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
