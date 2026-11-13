--!strict
-- Thin client wrapper around the shared SoundLib (kept so controllers keep one import).
-- SoundLib plays through the Audio API in mono at the common level (Config.Sound.Master/Gain/Exempt);
-- opts.volume / loop volume multiply the common level (exempt sounds: they replace their own volume).
-- loop() returns a handle Sound (parented to SoundService, SoundId set) whose Volume drives the route,
-- so tweening it still works.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SoundLib = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SoundLib"))

export type PlayOpts = SoundLib.PlayOpts

local Sound = {}

function Sound.play(name: string, opts: PlayOpts?)
	SoundLib.play(name, opts)
end

function Sound.loop(name: string, volume: number?): Sound?
	return SoundLib.loop(name, volume)
end

function Sound.stop(sound: Sound?)
	SoundLib.stop(sound)
end

-- Player volume sliders (Settings > Volume), 0..1; see SoundLib.setMasterVolume / setAmbienceVolume.
function Sound.isAmbient(name: string): boolean
	return SoundLib.isAmbient(name)
end

function Sound.setMasterVolume(v: number)
	SoundLib.setMasterVolume(v)
end

function Sound.setAmbienceVolume(v: number)
	SoundLib.setAmbienceVolume(v)
end

function Sound.getMasterVolume(): number
	return SoundLib.getMasterVolume()
end

function Sound.getAmbienceVolume(): number
	return SoundLib.getAmbienceVolume()
end

return Sound
