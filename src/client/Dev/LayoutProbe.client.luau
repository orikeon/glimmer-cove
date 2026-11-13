--!strict
-- Studio-only layout probe (T55). Never required by game code; does nothing in a live server or while
-- Config.Responsive.Probe is false (default). Cycles a fake viewport (Responsive.setOverride) through
-- Config.Responsive.ProbeSizes (phones in landscape with their safe areas and top bar, then desktop sizes)
-- and prints the LayoutAudit result for each: overlaps between HUD blocks and, on the touch layout,
-- blocks covering the thumbstick / jump zones or the Roblox top-left buttons. On touch sizes the side-tab
-- drawer is audited closed and open. The ability button is audited even while it is locked/hidden.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local R = Config.Responsive
if not R.Probe then
	return
end

local Client = script.Parent.Parent
local Lib = Client:WaitForChild("Lib")
local Responsive = require(Lib:WaitForChild("Responsive"))
local Ui = require(Lib:WaitForChild("Ui"))
local LayoutAudit = require(Client:WaitForChild("Controllers"):WaitForChild("LayoutAudit"))

local TAG = "[LayoutProbe]"
local ABILITY_GUI = "Ability"
local ABILITY_BUTTON = "AbilityButton"

local function abilityButton(): { GuiObject }
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local gui = playerGui and playerGui:FindFirstChild(ABILITY_GUI)
	local button = gui and gui:FindFirstChild(ABILITY_BUTTON)
	if button and button:IsA("GuiObject") then
		return { button }
	end
	return {}
end

local totalFindings = 0
local runs = 0

local function report(label: string)
	local lines = LayoutAudit.collect(abilityButton())
	runs += 1
	totalFindings += #lines
	if #lines == 0 then
		print(`{TAG} {label}: no overlaps`)
		return
	end
	print(`{TAG} {label}: {#lines} finding(s)`)
	for _, line in lines do
		print(`{TAG}   {line}`)
	end
end

task.wait(R.ProbeStartDelay)

for _, entry in R.ProbeSizes do
	local insets = entry.Insets
	Responsive.setOverride({
		Viewport = entry.Size,
		Touch = entry.Touch,
		Insets = { left = insets.left, top = insets.top, right = insets.right, bottom = insets.bottom },
		Topbar = if entry.Touch then R.ProbeTopbarPx else Vector2.zero,
	})
	Ui.closeSideDrawer()
	task.wait(R.ProbeSettle)
	local mode = if Responsive.phoneLayout() then "touch" else "desktop"
	local label = `{entry.Name} {entry.Size.X}x{entry.Size.Y} {mode} scale {Responsive.scale()}`
	report(label .. (if Responsive.phoneLayout() then " (drawer closed)" else ""))
	if Responsive.phoneLayout() then
		Ui.openSideDrawer()
		task.wait(R.ProbeSettle)
		report(label .. " (drawer open)")
		Ui.closeSideDrawer()
		task.wait(R.ProbeSettle)
	end
end

Responsive.setOverride(nil)
local verdict = if totalFindings == 0 then "PASS" else "FAIL"
print(`{TAG} {verdict}: {totalFindings} finding(s) across {runs} layout(s); real viewport restored`)
