--!strict
-- Plays sounds by asset name through the Audio API, downmixed to mono and levelled from Config.Sound.
-- Route: AudioPlayer -> AudioChannelMixer(Layout = Mono) -> AudioFader -> AudioDeviceOutput (2D)
--                                                                    \-> AudioEmitter on the target (3D)
-- Does nothing when Assets.get(name) is nil (silence is the fallback). Every sound takes this route: there is
-- no path around the mono mixer.
-- Levels: Config.Sound.Exempt names keep their own volume * Master; every other name plays at
-- Master * Gain[name] * volume (Gain defaults to 1, volume is the caller's opts.volume / loop volume and
-- defaults to 1, so the volume argument stays a working per-call multiplier on top of the common level).
-- Gains are measured with src/client/Dev/SoundCalibrate.
-- Player volume (Settings > Volume): every level above is further multiplied by the master volume, and sounds
-- whose name starts with Config.Sound.AmbientPrefix (SoundLib.isAmbient) also by the ambience volume. Both are
-- 0..1, default 1, and are re-applied at once to every live route (one-shots, loops, ambience beds).
-- API names are the ones in the Roblox engine reference (create.roblox.com/docs/reference/engine):
--   AudioChannelMixer.Layout = Enum.AudioChannelLayout.Mono mixes what is wired to its "Center" pin. Its
--     "Input" pin is forwarded to the output unchanged, so the player is wired to "Center", never "Input".
--   AudioEmitter:SetDistanceAttenuation(curve) applies while DistanceAttenuationMode is Custom (the default).
--   AudioEmitter/AudioListener.AudioInteractionGroup: an emitter is heard only by listeners of its group, so
--     3D sounds use SoundLib's own listener on the camera and never depend on a default listener existing.
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Assets = require(script.Parent:WaitForChild("Assets"))
local Config = require(script.Parent:WaitForChild("Config"))

local CFG = Config.Sound
local rng = Random.new()

local ROUTES_FOLDER = "SoundLibRoutes"
local MONO_PIN = "Center"
local INTERACTION_GROUP = "SoundLib"

export type PlayOpts = {
	volume: number?,
	pitch: number?, -- explicit speed; disables random variation
	parent: Instance?, -- attach to this instance (3D if it is a BasePart/Attachment/Model)
	position: Vector3?, -- play at a world position (3D)
}

type Route = {
	player: AudioPlayer,
	fader: AudioFader,
	alive: boolean,
	destroy: () -> (),
}

local EXEMPT: { [string]: boolean } = {}
for _, name in CFG.Exempt do
	EXEMPT[name] = true
end

local SoundLib = {}

local folder: Folder? = nil
local output: AudioDeviceOutput? = nil
local listener: AudioListener? = nil

-- Player volume sliders (0..1) and the routes they are re-applied to: route -> function that rewrites its fader.
local masterVolume = CFG.DefaultPlayerVolume
local ambienceVolume = CFG.DefaultPlayerVolume
local live: { [Route]: () -> () } = {}

function SoundLib.isAmbient(name: string): boolean
	local prefix = CFG.AmbientPrefix
	return string.sub(name, 1, #prefix) == prefix
end

-- Config.Sound.Master * master slider * (ambience slider for ambient sounds).
local function playerScale(name: string): number
	local scale = CFG.Master * masterVolume
	if SoundLib.isAmbient(name) then
		scale *= ambienceVolume
	end
	return scale
end

local function clampVolume(v: number): number?
	if type(v) ~= "number" or v ~= v then
		return nil
	end
	return math.clamp(v, 0, 1)
end

local function refreshLive()
	for _, apply in table.clone(live) do
		apply()
	end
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

local function wire(source: Instance, target: Instance, targetPin: string?, parent: Instance)
	local w = Instance.new("Wire")
	w.SourceInstance = source
	w.TargetInstance = target
	if targetPin then
		w.TargetName = targetPin
	end
	w.Parent = parent
end

local function deviceOutput(): AudioDeviceOutput
	local existing = output
	if existing and existing.Parent then
		return existing
	end
	local out = Instance.new("AudioDeviceOutput")
	out.Name = "SoundLibOutput"
	out.Parent = routesFolder()
	output = out
	return out
end

-- AudioEmitters are only heard through an AudioListener of the same interaction group.
local function ensureListener()
	local camera = workspace.CurrentCamera
	local existing = listener
	if camera == nil or (existing and existing.Parent == camera) then
		return
	end
	if existing then
		existing:Destroy()
	end
	local l = Instance.new("AudioListener")
	l.Name = "SoundLibListener"
	l.AudioInteractionGroup = INTERACTION_GROUP
	l.Parent = camera
	wire(l, deviceOutput(), nil, l)
	listener = l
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

-- Builds the node chain; `anchor` (BasePart/Attachment/Model) makes it positional.
local function buildRoute(id: string, speed: number, looping: boolean, anchor: Instance?, minDist: number, maxDist: number): Route
	local container = Instance.new("Folder")
	container.Name = "Route"

	local player = Instance.new("AudioPlayer")
	player.Asset = id
	player.PlaybackSpeed = speed
	player.Looping = looping
	player.Parent = container

	local mixer = Instance.new("AudioChannelMixer")
	mixer.Layout = Enum.AudioChannelLayout.Mono
	mixer.Parent = container

	local fader = Instance.new("AudioFader")
	fader.Volume = 0
	fader.Parent = container

	wire(player, mixer, MONO_PIN, container)
	wire(mixer, fader, nil, container)

	local emitter: AudioEmitter? = nil
	if anchor then
		local e = Instance.new("AudioEmitter")
		e.AudioInteractionGroup = INTERACTION_GROUP
		e:SetDistanceAttenuation(inverseTapered(minDist, maxDist))
		e.Parent = anchor
		wire(fader, e, nil, container)
		ensureListener()
		emitter = e
	else
		wire(fader, deviceOutput(), nil, container)
	end
	container.Parent = routesFolder()

	local route: Route
	route = {
		player = player,
		fader = fader,
		alive = true,
		destroy = function()
			if not route.alive then
				return
			end
			route.alive = false
			live[route] = nil
			player:Stop()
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
	local base = baseLevel(name, opts and opts.volume)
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
	local function apply()
		if route.alive then
			route.fader.Volume = playerScale(name) * base
		end
	end
	apply()
	live[route] = apply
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
-- Master and the player volume sliders), so callers can keep tweening Volume (cross-fades multiply with the
-- sliders instead of fighting them), and destroying it (or its parent) tears the route down.
function SoundLib.loop(name: string, volume: number?, parent: Instance?, minDist: number?, maxDist: number?): Sound?
	local id = assetId(name)
	if id == nil then
		return nil
	end
	local anchor = if isSpatialTarget(parent) then parent else nil
	local route = buildRoute(id, 1, true, anchor, minDist or CFG.RollOffMin, maxDist or CFG.RollOffMax)

	local handle = Instance.new("Sound")
	handle.Name = name
	handle.SoundId = id
	handle.Looped = true
	handle.Volume = 0
	local function apply()
		if route.alive then
			route.fader.Volume = playerScale(name) * handle.Volume
		end
	end
	handle:GetPropertyChangedSignal("Volume"):Connect(apply)
	live[route] = apply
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

-- Player master volume (0..1, clamped; NaN ignored). Scales every sound, applied to live routes at once.
function SoundLib.setMasterVolume(v: number)
	local clamped = clampVolume(v)
	if clamped == nil or clamped == masterVolume then
		return
	end
	masterVolume = clamped
	refreshLive()
end

-- Player ambience volume (0..1, clamped; NaN ignored). Scales only SoundLib.isAmbient sounds.
function SoundLib.setAmbienceVolume(v: number)
	local clamped = clampVolume(v)
	if clamped == nil or clamped == ambienceVolume then
		return
	end
	ambienceVolume = clamped
	refreshLive()
end

function SoundLib.getMasterVolume(): number
	return masterVolume
end

function SoundLib.getAmbienceVolume(): number
	return ambienceVolume
end

return SoundLib
