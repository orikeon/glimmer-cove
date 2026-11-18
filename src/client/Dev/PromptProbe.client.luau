--!strict
-- Studio-only ProximityPrompt probe (T163). Inert in live servers. In Studio, set the attribute
-- Config.Dev.PromptProbeAttr (default "DevPromptProbe") to true on the LocalPlayer (e.g. from the command bar:
-- game.Players.LocalPlayer:SetAttribute("DevPromptProbe", true)) to log every PromptShown / PromptHidden /
-- PromptButtonHoldBegan / PromptButtonHoldEnded / PromptTriggered and every HoldDuration change of the shown prompt,
-- one line each: seconds since the probe started, event, anchor name + Kind + ZoneId, distance root->anchor,
-- HoldDuration and the anchor's Charmed attribute. Every hold ends with a summary line: held seconds, how it ended
-- (Triggered or HoldEnded) and how many PromptShown switches to another prompt happened while holding.
-- Setting the attribute to false disconnects everything.
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local ATTR = Config.Dev.PromptProbeAttr
local TAG = "[PromptProbe]"

type Hold = {
	prompt: ProximityPrompt,
	start: number,
	endedAt: number?,
	switches: number,
	durationChanges: number,
	done: boolean,
}

local Player = Players.LocalPlayer
local connections: { RBXScriptConnection } = {}
local durationConn: RBXScriptConnection? = nil
local shown: ProximityPrompt? = nil
local hold: Hold? = nil
local t0 = 0
local active = false

local function describe(prompt: ProximityPrompt): string
	local anchor = prompt.Parent
	if anchor == nil then
		return `<no parent> hold={string.format("%.2f", prompt.HoldDuration)}`
	end
	local dist = "?"
	local character = Player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") and anchor:IsA("BasePart") then
		dist = string.format("%.1f", (anchor.Position - root.Position).Magnitude)
	end
	return `{anchor.Name} kind={tostring(anchor:GetAttribute("Kind"))} zone={tostring(anchor:GetAttribute("ZoneId"))}`
		.. ` dist={dist} hold={string.format("%.2f", prompt.HoldDuration)}`
		.. ` charmed={tostring(anchor:GetAttribute("Charmed"))}`
end

local function log(event: string, prompt: ProximityPrompt)
	print(`{TAG} +{string.format("%.3f", os.clock() - t0)} {event} {describe(prompt)}`)
end

local function finish(h: Hold, endedBy: string)
	if h.done then
		return
	end
	h.done = true
	if hold == h then
		hold = nil
	end
	local held = (h.endedAt or os.clock()) - h.start
	print(
		`{TAG} HOLD SUMMARY held={string.format("%.3f", held)}s holdDuration={string.format("%.2f", h.prompt.HoldDuration)}`
			.. ` endedBy={endedBy} shownSwitchesDuringHold={h.switches} holdDurationChanges={h.durationChanges}`
	)
end

local function watchDuration(prompt: ProximityPrompt?)
	local old = durationConn
	if old then
		old:Disconnect()
		durationConn = nil
	end
	if prompt == nil then
		return
	end
	durationConn = prompt:GetPropertyChangedSignal("HoldDuration"):Connect(function()
		local h = hold
		if h and h.prompt == prompt then
			h.durationChanges += 1
		end
		log("HoldDurationChanged", prompt)
	end)
end

local function stop()
	if not active then
		return
	end
	active = false
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	watchDuration(nil)
	shown = nil
	hold = nil
	print(`{TAG} off`)
end

local function start()
	if active then
		return
	end
	active = true
	t0 = os.clock()
	print(`{TAG} on`)

	table.insert(
		connections,
		ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
			local h = hold
			if h and prompt ~= h.prompt then
				h.switches += 1
			end
			shown = prompt
			watchDuration(prompt)
			log("Shown", prompt)
		end)
	)
	table.insert(
		connections,
		ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
			log("Hidden", prompt)
			if shown == prompt then
				shown = nil
				watchDuration(nil)
			end
		end)
	)
	table.insert(
		connections,
		ProximityPromptService.PromptButtonHoldBegan:Connect(function(prompt: ProximityPrompt, player: Player)
			if player ~= Player then
				return
			end
			local prev = hold
			if prev then
				finish(prev, "Restarted")
			end
			hold = {
				prompt = prompt,
				start = os.clock(),
				endedAt = nil,
				switches = 0,
				durationChanges = 0,
				done = false,
			}
			log("HoldBegan", prompt)
		end)
	)
	table.insert(
		connections,
		ProximityPromptService.PromptButtonHoldEnded:Connect(function(prompt: ProximityPrompt, player: Player)
			if player ~= Player then
				return
			end
			log("HoldEnded", prompt)
			local h = hold
			if h == nil or h.done then
				return
			end
			h.endedAt = os.clock()
			-- Triggered may fire right after HoldEnded in the same frame: let it claim the hold first.
			task.defer(function()
				finish(h, "HoldEnded")
			end)
		end)
	)
	table.insert(
		connections,
		ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt, player: Player)
			if player ~= Player then
				return
			end
			log("Triggered", prompt)
			local h = hold
			if h and not h.done then
				finish(h, "Triggered")
			end
		end)
	)
end

local function onAttr()
	if Player:GetAttribute(ATTR) == true then
		start()
	else
		stop()
	end
end

Player:GetAttributeChangedSignal(ATTR):Connect(onAttr)
onAttr()
