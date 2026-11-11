--!strict
-- Collection sets (GDD 5.5): remote ClaimSet(id) checks completion on the server (shared SetInfo) and grants the
-- row's rewards once. profile.sets[setId] = true when claimed (GDD 12.9).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local SetInfo = require(Shared:WaitForChild("SetInfo"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))

type Profile = { [string]: any }
type SetRow = SetInfo.SetRow

local SOURCE = "set"
local STATE_KEY = "sets"
local RULES = Config.SetRules

local SetService = {}

local setById: { [string]: SetRow } = {}
for _, row in Config.Sets :: { SetRow } do
	setById[row.Id] = row
end

local function setsOf(profile: Profile): { [string]: any }
	if type(profile.sets) ~= "table" then
		profile.sets = {}
	end
	return profile.sets
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[SetService] toast failed: {tostring(err)}`)
	end
end

local function onClaimSet(player: Player, id: any)
	if typeof(id) ~= "string" or #id == 0 or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "ClaimSet", RULES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local row = setById[id]
	if not row then
		return
	end
	local sets = setsOf(profile)
	if sets[id] then
		return
	end
	local glims = if type(profile.glims) == "table" then profile.glims else {}
	if not SetInfo.complete(row, glims) then
		return
	end

	-- NOTE: some set rewards (e.g. Decor) are delivered by services from later tasks. Until every reward kind of the
	-- row has a handler, the claim is refused and the set stays unclaimed, so no reward is ever lost.
	for _, reward in row.Rewards do
		if not EconomyService.canGrant(reward) then
			toast(player, RULES.UnavailableText, "bad")
			return
		end
	end

	sets[id] = true
	EconomyService.grantAll(player, row.Rewards, SOURCE)
	StateService.sync(player, STATE_KEY)
	toast(player, `{RULES.CompleteText}{row.Name}!`, "good")
end

local function provide(_player: Player, profile: Profile): any
	return table.clone(setsOf(profile))
end

function SetService.init()
	StateService.provide(STATE_KEY, provide)
end

function SetService.start()
	Remotes.event("ClaimSet").OnServerEvent:Connect(onClaimSet)
end

return SetService
