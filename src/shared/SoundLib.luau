--!strict
-- Plays sounds by asset name through the Audio API, downmixed to mono and levelled from Config.Sound.
-- Route: AudioPlayer -> AudioChannelMixer(Mono) -> AudioFader -> AudioDeviceOutput (2D)
--                                                            \-> AudioEmitter on the target part (3D)
-- Does nothing when Assets.get(name) is nil (silence is the fallback).
-- Levels: Config.Sound.Exempt names keep their own volume * Master; every other name plays at
-- Master * Gain[name] * volume (Gain defaults to 1, volume is the caller's opts.volume / loop volume and
-- defaults to 1, so the volume argument stays a working per-call multiplier on top of the common level).
-- Gains are measured with src/client/Dev/SoundCalibrate.
-- NOTE: the Audio API property/pin names (AudioChannelMixer.Layout, its mono input pin, Wire.Connected,
-- AudioEmitter:SetDistanceAttenuation, SoundService.DefaultListenerLocation) could not be checked against the
-- live docs or Studio from the coding session (no access). The mono route is therefore probed once at runtime
-- (Layout reads back as Mono and both wires report Connected one frame later). In Studio a successful probe
-- prints "[SoundLib] mono route verified ..." with the pin used; Dev/SoundCalibrate prints the same check.
-- DOCUMENTED EXCEPTION to the required route: if the probe fails, SoundLib warns ONCE in Output with the
-- reason and wires AudioPlayer -> AudioFader (stereo, unmixed) so the game is not silent. This fallback only
-- exists so a wrong API name cannot mute the game; it must never be the steady state. If the warning appears,
-- the route is broken and has to be fixed before shipping.
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Assets = require(script.Parent:WaitForChild("Assets"))
local Config = require(script.Parent:WaitForChild("Config"))

local CFG = Config.Sound
local rng = Random.new()

local ROUTES_FOLDER = "SoundLibRoutes"
-- Mono input pin of AudioChannelMixer when GetInputPins is unavailable.
local MONO_PIN = "Center"

export type PlayOpts = {
	volume: number?,
	pitch: number?, -- explicit speed; disables random variation
	parent: Instance?, -- attach to this instance (3D if it is a BasePart/Attachment/Model)
	position: Vector3?, -- play at a world position (3D)
}

type Route = {
	player: any, -- AudioPlayer
	fader: any, -- AudioFader
	alive: boolean,
	usesMixer: boolean,
	bypassMixer: () -> (), -- rewires AudioPlayer -> AudioFader (used if the probe fails after the route was built)
	destroy: () -> (),
}

type MonoState = "unknown" | "probing" | "ok" | "failed"

local EXEMPT: { [string]: boolean } = {}
for _, name in CFG.Exempt do
	EXEMPT[name] = true
end

local SoundLib = {}

local folder: Folder? = nil
local output: Instance? = nil
local listenerChecked = false

local function make(className: string): any
	local ok, inst = pcall(Instance.new, className)
	if ok then
		return inst
	end
	return nil
end

local function routesFolder(): Folder
	local existing = folder
	if existing and existing.Parent then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = ROUTES_FOLDER
	f.Parent = SoundService
	folder = f
	return f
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

-- Strict check: an unreadable Wire.Connected counts as a failure (reported by the probe), never as success.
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

local monoState: MonoState = "unknown"
local monoPin = MONO_PIN
local monoWarned = false

local function warnMonoOnce(reason: string)
	if monoWarned then
		return
	end
	monoWarned = true
	warn(
		("[SoundLib] mono route AudioPlayer -> AudioChannelMixer(Mono) -> AudioFader failed: %s. "
			.. "Sounds now play unmixed (AudioPlayer -> AudioFader)."):format(reason)
	)
end

-- Creates a Mono AudioChannelMixer in `container` and wires source -> mixer -> target.
-- Returns the mixer and both wires, or nil plus the reason it could not be built.
local function connectMono(source: Instance, target: Instance, container: Instance): (any, any, any, string?)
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
		return nil, nil, nil, "AudioChannelMixer.Layout cannot be set to Enum.AudioChannelLayout.Mono"
	end
	local okPins, pins = pcall(function()
		return mixer:GetInputPins()
	end)
	if okPins and typeof(pins) == "table" and typeof(pins[1]) == "string" then
		monoPin = pins[1]
	end
	mixer.Parent = container
	local inWire = wire(source, mixer, monoPin, container)
	local outWire = wire(mixer, target, nil, container)
	if inWire == nil or outWire == nil then
		mixer:Destroy()
		return nil, nil, nil, "Wire cannot be created"
	end
	return mixer, inWire, outWire, nil
end

-- One-time runtime check of the mono route; result cached in monoState.
local function probeMono()
	if monoState ~= "unknown" then
		return
	end
	monoState = "probing"
	task.spawn(function()
		local container = Instance.new("Folder")
		container.Name = "MonoProbe"
		container.Parent = routesFolder()
		local reason: string? = nil
		local player = make("AudioPlayer")
		local fader = make("AudioFader")
		if player == nil or fader == nil then
			reason = "AudioPlayer/AudioFader cannot be created"
		else
			player.Parent = container
			fader.Parent = container
			local mixer, inWire, outWire, buildReason = connectMono(player, fader, container)
			if mixer == nil then
				reason = buildReason
			else
				-- Give the engine a frame to resolve the wires before reading Connected.
				task.wait()
				local okIn, whyIn = wireState(inWire)
				local okOut, whyOut = wireState(outWire)
				if not okIn then
					reason = ("input pin '%s': %s"):format(monoPin, whyIn or "?")
				elseif not okOut then
					reason = ("mixer output: %s"):format(whyOut or "?")
				end
			end
		end
		container:Destroy()
		if reason then
			monoState = "failed"
			warnMonoOnce(reason)
		else
			monoState = "ok"
			if RunService:IsStudio() then
				print(("[SoundLib] mono route verified (AudioChannelMixer Layout=Mono, input pin '%s')"):format(monoPin))
			end
		end
	end)
end

local function deviceOutput(): Instance?
	local existing = output
	if existing and existing.Parent then
		return existing
	end
	local out = make("AudioDeviceOutput")
	if out == nil then
		return nil
	end
	out.Name = "SoundLibOutput"
	out.Parent = routesFolder()
	output = out
	return out
end

-- AudioEmitters are only heard through an AudioListener. Studio/clients create a default one unless
-- SoundService.DefaultListenerLocation is None; in that case build one on the camera.
local function ensureListener()
	if listenerChecked then
		return
	end
	listenerChecked = true
	local ok, hasDefault = pcall(function()
		return (SoundService :: any).DefaultListenerLocation ~= Enum.ListenerLocation.None
	end)
	if ok and hasDefault then
		return
	end
	local camera = workspace.CurrentCamera
	local out = deviceOutput()
	local listener = make("AudioListener")
	if camera == nil or out == nil or listener == nil then
		return
	end
	listener.Name = "SoundLibListener"
	listener.Parent = camera
	wire(listener, out, nil, listener)
end

local function inverseTapered(minDist: number, maxDist: number): { [number]: number }
	local curve: { [number]: number } = { [0] = 1 }
	local span = maxDist - minDist
	if span <= 0 then
		curve[minDist] = 1
		return curve
	end
	for i = 0, CFG.AttenuationPoints do
		local d = minDist + span * i / CFG.AttenuationPoints
		local t = (d - minDist) / span
		curve[d] = math.clamp(minDist / math.max(d, minDist) * (1 - t), 0, 1)
	end
	return curve
end

local function isSpatialTarget(inst: Instance?): boolean
	return inst ~= nil and (inst:IsA("BasePart") or inst:IsA("Attachment") or inst:IsA("Model"))
end

-- Builds the node chain; `anchor` (BasePart/Attachment/Model) makes it positional. Returns nil when the
-- Audio API is unavailable (silence).
local function buildRoute(id: string, speed: number, looping: boolean, anchor: Instance?, minDist: number, maxDist: number): Route?
	local player = make("AudioPlayer")
	local fader = make("AudioFader")
	if player == nil or fader == nil then
		return nil
	end
	local container = Instance.new("Folder")
	container.Name = "Route"
	container.Parent = routesFolder()

	player.Asset = id
	player.PlaybackSpeed = speed
	player.Looping = looping
	player.Parent = container
	fader.Volume = 0
	fader.Parent = container

	-- Mono downmix (required route). If the runtime probe reports the mixer as broken, warnMonoOnce has
	-- already told the developer and the player is wired straight to the fader (never silently).
	probeMono()
	local mixer: any = nil
	local inWire: any = nil
	local outWire: any = nil
	if monoState ~= "failed" then
		local buildReason: string?
		mixer, inWire, outWire, buildReason = connectMono(player, fader, container)
		if mixer == nil then
			monoState = "failed"
			warnMonoOnce(buildReason or "unknown")
		end
	end
	local function bypassMixer()
		if inWire then
			inWire:Destroy()
			inWire = nil
		end
		if outWire then
			outWire:Destroy()
			outWire = nil
		end
		if mixer then
			mixer:Destroy()
			mixer = nil
		end
		wire(player, fader, nil, container)
	end
	if mixer == nil then
		wire(player, fader, nil, container)
	end

	local emitter: any = nil
	if anchor then
		emitter = make("AudioEmitter")
		if emitter then
			pcall(function()
				emitter:SetDistanceAttenuation(inverseTapered(minDist, maxDist))
			end)
			emitter.Parent = anchor
			wire(fader, emitter, nil, container)
			ensureListener()
		end
	else
		local out = deviceOutput()
		if out then
			wire(fader, out, nil, container)
		end
	end

	local route: Route
	route = {
		player = player,
		fader = fader,
		alive = true,
		usesMixer = mixer ~= nil,
		bypassMixer = bypassMixer,
		destroy = function()
			if not route.alive then
				return
			end
			route.alive = false
			pcall(function()
				player:Stop()
			end)
			container:Destroy()
			if emitter then
				emitter:Destroy()
			end
		end,
	}
	return route
end

-- Waits for the asset, then plays; a sound that fails to load is destroyed silently.
local function start(route: Route, oneShot: boolean)
	task.spawn(function()
		local player = route.player
		local deadline = os.clock() + CFG.LoadTimeout
		while route.alive and not player.IsReady and os.clock() < deadline do
			task.wait()
		end
		if not route.alive then
			return
		end
		if not player.IsReady then
			route.destroy()
			return
		end
		-- Route built before the probe finished and the probe then failed: switch to the direct wire.
		if route.usesMixer and monoState == "failed" then
			route.usesMixer = false
			route.bypassMixer()
		end
		player:Play()
		if not oneShot then
			return
		end
		player.Ended:Once(route.destroy)
		-- Safety net in case Ended never fires.
		local length = player.TimeLength
		local speed = math.max(player.PlaybackSpeed, CFG.MinPlaybackSpeed)
		local life = if length > 0 then length / speed + CFG.SfxLifetimePad else CFG.SfxFallbackLifetime
		task.delay(life, route.destroy)
	end)
end

local function assetId(name: string): string?
	local id = Assets.get(name)
	if id == nil or id == "" then
		return nil
	end
	return id
end

-- Linear level before Master: exempt sounds keep their own volume (caller value wins, as before);
-- the rest use Gain, and an explicit caller volume multiplies the Gain instead of being ignored.
local function baseLevel(name: string, explicit: number?): number
	if EXEMPT[name] then
		return explicit or CFG.Volumes[name] or CFG.SfxVolume
	end
	return (CFG.Gain[name] or 1) * (explicit or 1)
end

local function resolvePitch(opts: PlayOpts?): number
	if opts and opts.pitch then
		return opts.pitch
	end
	return rng:NextNumber(CFG.PitchMin, CFG.PitchMax)
end

function SoundLib.play(name: string, opts: PlayOpts?)
	local id = assetId(name)
	if id == nil then
		return
	end
	local level = CFG.Master * baseLevel(name, opts and opts.volume)
	local pitch = resolvePitch(opts)

	local anchor: Instance? = nil
	local tempAnchor: Part? = nil
	local position = opts and opts.position
	local parent = opts and opts.parent
	if position then
		local part = Instance.new("Part")
		part.Name = "SoundLibEmitter"
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 1
		part.Size = Vector3.one * CFG.AnchorSize
		part.Position = position
		part.Parent = workspace
		anchor = part
		tempAnchor = part
	elseif isSpatialTarget(parent) then
		anchor = parent
	end

	local route = buildRoute(id, pitch, false, anchor, CFG.RollOffMin, CFG.RollOffMax)
	if route == nil then
		if tempAnchor then
			tempAnchor:Destroy()
		end
		return
	end
	route.fader.Volume = level
	if tempAnchor then
		local part: Part = tempAnchor
		local destroyRoute = route.destroy
		route.destroy = function()
			destroyRoute()
			part:Destroy()
		end
	end
	start(route, true)
end

-- Starts a looping sound; returns nil when the id is empty. Stop it with SoundLib.stop.
-- Contract kept from the Sound-object version: the returned Sound is parented to `parent or SoundService`,
-- has SoundId set and Looped = true. It is a handle and is never played itself (the audio runs through the
-- Audio API route, kept in SoundService.SoundLibRoutes): its Volume drives the route's AudioFader (times
-- Master), so callers can keep tweening Volume, and destroying it (or its parent) tears the route down.
function SoundLib.loop(name: string, volume: number?, parent: Instance?, minDist: number?, maxDist: number?): Sound?
	local id = assetId(name)
	if id == nil then
		return nil
	end
	local anchor = if isSpatialTarget(parent) then parent else nil
	local route = buildRoute(id, 1, true, anchor, minDist or CFG.RollOffMin, maxDist or CFG.RollOffMax)
	if route == nil then
		return nil
	end

	local handle = Instance.new("Sound")
	handle.Name = name
	handle.SoundId = id
	handle.Looped = true
	handle.Volume = 0
	handle:GetPropertyChangedSignal("Volume"):Connect(function()
		if route.alive then
			route.fader.Volume = CFG.Master * handle.Volume
		end
	end)
	handle.Destroying:Connect(route.destroy)
	handle.Parent = parent or SoundService

	start(route, false)
	TweenService:Create(handle, TweenInfo.new(CFG.LoopFadeIn), { Volume = baseLevel(name, volume) }):Play()
	return handle
end

function SoundLib.stop(sound: Sound?)
	if sound == nil then
		return
	end
	sound:Stop()
	sound:Destroy()
end

return SoundLib
