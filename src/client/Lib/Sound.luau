--!strict
-- Thin client wrapper around the shared SoundLib (kept so controllers keep one import).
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

return Sound
