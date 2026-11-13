--!strict
-- Ambience (GDD 11): three quiet loops (shore day, night, underwater) cross-fade so exactly one bed is audible,
-- plus zone name toasts when the player walks into a new zone. Silent when the ambience ids are empty.
-- Player volume (Settings, T54): the bed names start with Config.Sound.AmbientPrefix, so SoundLib scales them by
-- the Sound and Ambience sliders live. The cross-fade tweens below only drive the loop handle's Volume; SoundLib
-- multiplies that by the sliders on every change, so fades and sliders never overwrite each other.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local SoundLib = require(Shared:WaitForChild("SoundLib"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

local State = require(script.Parent:WaitForChild("State"))
local Toasts = require(script.Parent:WaitForChild("Toasts"))
local TideController = require(script.Parent:WaitForChild("TideController"))

local A = Config.Ambience

local BED_SHORE = "ambience_shore"
local BED_NIGHT = "ambience_night"
local BED_UNDERWATER = "ambience_underwater"
local BEDS: { string } = { BED_SHORE, BED_NIGHT, BED_UNDERWATER }
local ROOT_NAME = "HumanoidRootPart"

local Ambience = {}

local running = false
local generation = 0
local sounds: { [string]: Sound } = {}
local tweens: { [string]: Tween } = {}
local attempted: { [string]: boolean } = {}
local activeBed: string? = nil
local lastZoneId: string? = nil
local announcedAt: { [string]: number } = {}

-- Beds ---------------------------------------------------------------------------------------------

local function pickBed(): string
	if TideController.isUnderwater() then
		return BED_UNDERWATER
	elseif WorldClock.isNight() then
		return BED_NIGHT
	end
	return BED_SHORE
end

local function fadeTo(name: string, volume: number)
	local sound = sounds[name]
	if sound == nil then
		return
	end
	local old = tweens[name]
	if old then
		old:Cancel()
	end
	local tween = TweenService:Create(sound, TweenInfo.new(A.FadeTime), { Volume = volume })
	tweens[name] = tween
	tween:Play()
end

-- Starts a bed's loop the first time it becomes active (once per start(); a nil Sound is remembered so
-- that bed is skipped everywhere). Lazy start means a bed that is not active never plays at all.
local function ensureBed(name: string)
	if attempted[name] then
		return
	end
	attempted[name] = true
	local sound = SoundLib.loop(name, A.Volumes[name] or 0)
	if sound then
		sounds[name] = sound
	end
end

local function updateBeds()
	local bed = pickBed()
	if bed == activeBed then
		return
	end
	activeBed = bed
	ensureBed(bed)
	for _, name in BEDS do
		-- The newer tween overrides SoundLib.loop's own fade-in on the same Volume property.
		fadeTo(name, if name == bed then A.Volumes[name] or 0 else 0)
	end
end

-- Zone toasts --------------------------------------------------------------------------------------

local function rootPosition(): Vector3?
	local character = Players.LocalPlayer.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild(ROOT_NAME)
	if root and root:IsA("BasePart") then
		return root.Position
	end
	return nil
end

local function updateZone()
	local position = rootPosition()
	if position == nil then
		return
	end
	local zone = ZoneUtil.zoneAt(position)
	local id = if zone then zone.Id else nil
	if id == lastZoneId then
		return
	end
	lastZoneId = id
	if zone == nil or id == nil then
		return
	end
	local now = os.clock()
	local last = announcedAt[id]
	if last ~= nil and now - last < A.ZoneToastCooldown then
		return
	end
	announcedAt[id] = now
	Toasts.show(zone.Name, "info")
	local level = State.get("level")
	if typeof(level) == "number" and level < zone.UnlockLevel then
		Toasts.show("Reach level " .. zone.UnlockLevel .. " to catch here", "info")
	end
end

-- Lifecycle ----------------------------------------------------------------------------------------

function Ambience.start()
	if running then
		return
	end
	running = true
	generation += 1
	local myGen = generation

	-- NOTE: the spec's 2 s start delay is dropped (reviewer feedback): beds start lazily at volume 0 when
	-- they first become active, so there is no SoundLib fade-in for the cross-fade tweens to fight.
	task.spawn(function()
		while running and generation == myGen do
			updateBeds()
			updateZone()
			task.wait(A.Refresh)
		end
	end)
end

function Ambience.stop()
	if not running then
		return
	end
	running = false
	generation += 1
	for name, tween in tweens do
		tween:Cancel()
		tweens[name] = nil
	end
	for name, sound in sounds do
		SoundLib.stop(sound)
		sounds[name] = nil
	end
	table.clear(attempted)
	activeBed = nil
	lastZoneId = nil
end

return Ambience
