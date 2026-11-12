--!strict
-- Plays sounds by asset name. Does nothing when Assets.get(name) is nil.
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")

local Assets = require(script.Parent:WaitForChild("Assets"))
local Config = require(script.Parent:WaitForChild("Config"))

local CFG = Config.Sound
local rng = Random.new()

local TweenService = game:GetService("TweenService")

-- Seconds a looping sound takes to fade from silence to its volume.
local LOOP_FADE_IN = 1.2

-- Single place to tune every sound's volume (name -> Volume, 0..1).
-- Names missing here fall back to Config.Sound.SfxVolume.
-- Ambience beds are NOT listed here: their volumes live only in Config.Ambience.Volumes and are passed to
-- SoundLib.loop by the Ambience controller.
local VOLUMES: { [string]: number } = {
	-- Gameplay
	catch_pop = 0.45,
	rare_reveal = 0.5,
	deliver_chime = 0.5,
	pearl_collect = 0.45,
	level_up = 0.5,
	quest_claim = 0.5,
	tide_bell = 0.4,
	event_fanfare = 0.45,
	lure_chime = 0.45,
	ability_whoosh = 0.35,

	-- UI
	ui_click = 0.4,
	ui_panel_open = 0.3,
	ui_confirm = 0.5,
	ui_error = 0.35,
}

export type PlayOpts = {
	volume: number?,
	pitch: number?, -- explicit speed; disables random variation
	parent: Instance?, -- attach to this instance (3D if it is a BasePart/Attachment)
	position: Vector3?, -- play at a world position (3D)
}

type PoolEntry = { sound: Sound, busyUntil: number }

local SoundLib = {}

local pool: { PoolEntry } = {}

local function resolveVolume(name: string, opts: PlayOpts?): number
	if opts and opts.volume then
		return opts.volume
	end
	return VOLUMES[name] or CFG.SfxVolume
end

local function resolvePitch(opts: PlayOpts?): number
	if opts and opts.pitch then
		return opts.pitch
	end
	return rng:NextNumber(CFG.PitchMin, CFG.PitchMax)
end

local function lifetime(sound: Sound, pitch: number): number
	local length = sound.TimeLength
	if length > 0 then
		return length / math.max(pitch, 0.1) + CFG.SfxLifetimePad
	end
	return CFG.SfxFallbackLifetime
end

local function acquire(): PoolEntry?
	local now = os.clock()
	for _, entry in pool do
		if entry.busyUntil <= now then
			return entry
		end
	end
	if #pool < CFG.PoolSize then
		local sound = Instance.new("Sound")
		sound.Name = "SoundLibPooled"
		sound.Parent = SoundService
		local entry: PoolEntry = { sound = sound, busyUntil = 0 }
		sound.Ended:Connect(function()
			entry.busyUntil = 0
		end)
		table.insert(pool, entry)
		return entry
	end
	return nil
end

local function playSpatial(id: string, volume: number, pitch: number, parent: Instance)
	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Volume = volume
	sound.PlaybackSpeed = pitch
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMinDistance = CFG.RollOffMin
	sound.RollOffMaxDistance = CFG.RollOffMax
	sound.Parent = parent
	sound:Play()
	Debris:AddItem(sound, lifetime(sound, pitch))
end

function SoundLib.play(name: string, opts: PlayOpts?)
	local id = Assets.get(name)
	if id == nil or id == "" then
		return
	end
	local volume = resolveVolume(name, opts)
	local pitch = resolvePitch(opts)

	local position = opts and opts.position
	if position then
		local anchor = Instance.new("Part")
		anchor.Name = "SoundLibEmitter"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.Position = position
		anchor.Parent = workspace
		playSpatial(id, volume, pitch, anchor)
		Debris:AddItem(anchor, CFG.SfxFallbackLifetime + CFG.SfxLifetimePad)
		return
	end

	local parent = opts and opts.parent
	if parent and parent ~= SoundService then
		playSpatial(id, volume, pitch, parent)
		return
	end

	local entry = acquire()
	if entry == nil then
		-- pool exhausted: fall back to a transient sound
		playSpatial(id, volume, pitch, SoundService)
		return
	end
	local sound = entry.sound
	sound:Stop()
	sound.SoundId = id
	sound.Volume = volume
	sound.PlaybackSpeed = pitch
	sound:Play()
	entry.busyUntil = os.clock() + lifetime(sound, pitch)
end

-- Starts a looping sound; returns nil when the id is empty. Stop it with SoundLib.stop.
function SoundLib.loop(name: string, volume: number?, parent: Instance?, minDist: number?, maxDist: number?): Sound?
	local id = Assets.get(name)
	if id == nil or id == "" then
		return nil
	end
	local sound = Instance.new("Sound")
	sound.SoundId = id
	-- NOTE: the VOLUMES table is authoritative; the caller's volume is only a fallback.
	local target = VOLUMES[name] or volume or CFG.SfxVolume
	sound.Volume = 0
	sound.Looped = true
	if parent and parent ~= SoundService then
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance = minDist or CFG.RollOffMin
		sound.RollOffMaxDistance = maxDist or CFG.RollOffMax
	end
	sound.Parent = parent or SoundService
	sound:Play()
	TweenService:Create(sound, TweenInfo.new(LOOP_FADE_IN), { Volume = target }):Play()
	return sound
end

function SoundLib.stop(sound: Sound?)
	if sound == nil then
		return
	end
	sound:Stop()
	sound:Destroy()
end

return SoundLib
