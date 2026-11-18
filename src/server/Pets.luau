--!strict
-- Pet slot helpers on the profile (T157). Pure: no service requires, so CoveService and PetService can both
-- use it without a require cycle. profile.pets is an array of Config.Pets.MaxSlots glim keys, "" = empty.
-- Slot 1 = left shoulder, slot 2 = right shoulder; unlocked slots are counted (Derived.PetSlots), first is slot 1.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

type Profile = { [string]: any }

local P = Config.Pets
local EMPTY = ""
local SEPARATOR = ","

local Pets = {}

-- Normalises profile.pets in place to exactly MaxSlots strings and returns it.
function Pets.petsOf(profile: Profile): { string }
	local pets = profile.pets
	if type(pets) ~= "table" then
		pets = {}
		profile.pets = pets
	end
	for slot = 1, P.MaxSlots do
		if type(pets[slot]) ~= "string" then
			pets[slot] = EMPTY
		end
	end
	for slot = #pets, P.MaxSlots + 1, -1 do
		pets[slot] = nil
	end
	return pets
end

-- Pet slot holding key, nil when the key is not a pet (or key is "").
function Pets.slotOf(profile: Profile, key: string): number?
	if key == EMPTY then
		return nil
	end
	local pets = Pets.petsOf(profile)
	for slot = 1, P.MaxSlots do
		if pets[slot] == key then
			return slot
		end
	end
	return nil
end

-- Empties every pet slot holding key. Returns true when something changed.
function Pets.clear(profile: Profile, key: string): boolean
	if key == EMPTY then
		return false
	end
	local pets = Pets.petsOf(profile)
	local changed = false
	for slot = 1, P.MaxSlots do
		if pets[slot] == key then
			pets[slot] = EMPTY
			changed = true
		end
	end
	return changed
end

-- Player attribute Config.Pets.Attribute = comma list of the keys in slots 1..slots (no unlocked slot: "").
function Pets.publish(player: Player, profile: Profile, slots: number)
	local pets = Pets.petsOf(profile)
	local unlocked = math.clamp(math.floor(slots), 0, P.MaxSlots)
	local keys: { string } = {}
	for slot = 1, unlocked do
		keys[slot] = pets[slot]
	end
	player:SetAttribute(P.Attribute, table.concat(keys, SEPARATOR))
end

return Pets
