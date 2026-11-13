--!strict
-- Gamepad navigation (GDD 9): ButtonB closes the open panel, DPadLeft focuses the side menu, and opening a
-- panel with a gamepad selects its first visible button. Event-driven only (no per-frame work).
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Panel = require(Lib:WaitForChild("Panel"))
local Ui = require(Lib:WaitForChild("Ui"))

local SIDE_SCREEN = "SideMenu"
local BUTTONS = "Buttons"
local OPEN_ATTR = "OpenPanel"
local PANEL_SUFFIX = "Panel"
local FRAME = "Frame"
local ACTION_BACK = "GamepadNavBack"
local ACTION_SIDE = "GamepadNavSideMenu"

local GamepadNav = {}

local started = false
local openConn: RBXScriptConnection? = nil
local openGen = 0

local function playerGui(): PlayerGui?
	local player = Players.LocalPlayer
	local pg = player and player:FindFirstChildOfClass("PlayerGui")
	return pg
end

local function usingGamepad(): boolean
	if not UserInputService.GamepadEnabled then
		return false
	end
	local last = UserInputService:GetLastInputType()
	return string.sub(last.Name, 1, #"Gamepad") == "Gamepad"
end

-- Visible when the object and every GuiObject between it and `root` are Visible.
local function visibleWithin(obj: GuiObject, root: Instance): boolean
	local node: Instance? = obj
	while node and node ~= root do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		end
		node = node.Parent
	end
	return node == root
end

local function firstVisibleButton(frame: Instance): TextButton?
	for _, d in frame:GetDescendants() do
		if d:IsA("TextButton") and d.Selectable and visibleWithin(d, frame) then
			return d
		end
	end
	return nil
end

local function firstSideButton(): TextButton?
	local pg = playerGui()
	local screen = pg and pg:FindFirstChild(SIDE_SCREEN)
	local buttons = screen and screen:FindFirstChild(BUTTONS)
	if buttons == nil then
		return nil
	end
	local best: TextButton? = nil
	for _, child in buttons:GetChildren() do
		if child:IsA("TextButton") and child.Visible then
			if best == nil or child.LayoutOrder < best.LayoutOrder then
				best = child
			end
		end
	end
	return best
end

local function onBack(_: string, state: Enum.UserInputState, _: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if Ui.openPanelName() == "" then
		-- No panel open: ButtonB closes an open phone drawer, otherwise reaches the default controls (jump etc.).
		if Ui.sideDrawerOpen() then
			Ui.closeSideDrawer()
			GuiService.SelectedObject = nil
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end
	Panel.closeAll()
	GuiService.SelectedObject = nil
	return Enum.ContextActionResult.Sink
end

local function onSideMenu(_: string, state: Enum.UserInputState, _: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	local button = firstSideButton()
	if button == nil then
		return Enum.ContextActionResult.Pass
	end
	-- Phone layout: the tabs live in the pull-out drawer; open it so the button is visible and selectable.
	Ui.openSideDrawer()
	GuiService.SelectedObject = button
	return Enum.ContextActionResult.Sink
end

local function onOpenPanelChanged(screen: ScreenGui)
	openGen += 1
	local gen = openGen
	local v = screen:GetAttribute(OPEN_ATTR)
	local name = if type(v) == "string" then v else ""
	if name == "" then
		GuiService.SelectedObject = nil
		return
	end
	if not usingGamepad() then
		return
	end
	-- Deferred once so the panel's open callbacks can show their content before we pick a button.
	task.defer(function()
		if gen ~= openGen or Ui.openPanelName() ~= name then
			return
		end
		local pg = playerGui()
		local gui = pg and pg:FindFirstChild(name .. PANEL_SUFFIX)
		local frame = gui and gui:FindFirstChild(FRAME)
		if frame == nil then
			return
		end
		local button = firstVisibleButton(frame)
		if button then
			GuiService.SelectedObject = button
		end
	end)
end

function GamepadNav.init()
	-- Nothing to prepare; bindings are made in start().
end

function GamepadNav.start()
	if started then
		return
	end
	started = true
	ContextActionService:BindAction(ACTION_BACK, onBack, false, Enum.KeyCode.ButtonB)
	ContextActionService:BindAction(ACTION_SIDE, onSideMenu, false, Enum.KeyCode.DPadLeft)
	local screen = Ui.screen(SIDE_SCREEN)
	openConn = screen:GetAttributeChangedSignal(OPEN_ATTR):Connect(function()
		onOpenPanelChanged(screen)
	end)
end

-- Releases the bindings and connection made in start().
function GamepadNav.stop()
	if not started then
		return
	end
	started = false
	openGen += 1
	ContextActionService:UnbindAction(ACTION_BACK)
	ContextActionService:UnbindAction(ACTION_SIDE)
	local conn = openConn
	if conn then
		conn:Disconnect()
		openConn = nil
	end
end

return GamepadNav
