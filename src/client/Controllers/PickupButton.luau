--!strict
-- T162 touch "pick up nearest Glim" button. A round hold button stacked directly above the Ability button slot
-- (phone layout only). Holding it drives the REAL ProximityPrompt of the nearest catchable node
-- (InputHoldBegin / InputHoldEnd), so the server path (PromptButtonHoldBegan/Ended, Triggered, Lure
-- heldLongEnough, CatchService.tryCatch) is unchanged and nothing new is trusted. A white ring fills
-- clockwise from the top over the prompt's HoldDuration. The target is locked for the whole hold.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Responsive = require(Lib:WaitForChild("Responsive"))
local Ui = require(Lib:WaitForChild("Ui"))

local C = Config.PickupButton
local B = Config.AbilityButton
local R = Config.Responsive

local FULL_TURN = math.deg(2 * math.pi)
local HALF = 1 / 2

local PickupButton = {}

local localPlayer = Players.LocalPlayer
local button: TextButton? = nil
local ring: Frame? = nil
local rightGradient: UIGradient? = nil
local leftGradient: UIGradient? = nil

-- Tagged node anchors, kept by CollectionService signals so a scan allocates nothing.
local nodes: { [BasePart]: boolean } = {}

-- Nearest catchable prompt from the last scan.
local targetAnchor: BasePart? = nil
local targetPrompt: ProximityPrompt? = nil

-- Locked hold (nil when not holding).
local lockedAnchor: BasePart? = nil
local lockedPrompt: ProximityPrompt? = nil
local holdInput: InputObject? = nil
local holdStart = 0
local holdDuration = 0
local holdConns: { RBXScriptConnection } = {}

local function rootPart(): BasePart?
	local character = localPlayer.Character
	if not character then
		return nil
	end
	local root = character:FindFirstChild(C.RootName)
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function layout()
	local b = button
	if not b then
		return
	end
	b.AnchorPoint = Vector2.new(1, 1)
	-- Same column and size as the Ability button, one slot above it with StackGapPx between them. Computed from
	-- the Ability formula (not its live position) so the button never moves when the Ability button is hidden.
	if Responsive.phoneLayout() then
		local scale = Responsive.scale()
		local side = Responsive.toolButtonPx() / scale
		local right = R.ToolEdgePx / scale
		local abilityBottom = math.ceil((R.JumpZonePx + R.StackGapPx) / scale)
		local bottom = abilityBottom + side + math.ceil(R.StackGapPx / scale)
		b.Size = UDim2.fromOffset(side, side)
		b.Position = UDim2.new(1, -right, 1, -bottom)
	else
		local scale = Responsive.scale()
		local bottom = B.DesktopMargin + B.DesktopSize + math.ceil(R.StackGapPx / scale)
		b.Size = UDim2.fromOffset(B.DesktopSize, B.DesktopSize)
		b.Position = UDim2.new(1, -B.DesktopMargin, 1, -bottom)
	end
end

-- Ring ----------------------------------------------------------------------------------------------
-- Two clipped halves, each holding a full circle whose white UIStroke carries a hard-edged UIGradient
-- (first half opaque). Rotating the gradient (not the frame, so clipping still works) sweeps the visible
-- half-plane: the right half shows 0..0.5 of the turn, the left half 0.5..1, clockwise from the top.

local function ringHalf(parent: Frame, name: string, clipX: number, circleX: number): UIGradient
	local t = C.RingThickness
	local clip = Instance.new("Frame")
	clip.Name = name
	clip.BackgroundTransparency = 1
	clip.BorderSizePixel = 0
	clip.ClipsDescendants = true
	clip.Position = UDim2.fromScale(clipX, 0)
	clip.Size = UDim2.fromScale(HALF, 1)
	clip.ZIndex = parent.ZIndex
	clip.Interactable = false

	-- Inset by the thickness so the outside (Border) stroke stays inside the button edge and the clip.
	local circle = Instance.new("Frame")
	circle.Name = C.RingCircleName
	circle.BackgroundTransparency = 1
	circle.BorderSizePixel = 0
	circle.Position = UDim2.new(circleX, t, 0, t)
	circle.Size = UDim2.new(2, -2 * t, 1, -2 * t)
	circle.ZIndex = parent.ZIndex
	circle.Interactable = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(B.CornerScale, 0)
	corner.Parent = circle

	local stroke = Instance.new("UIStroke")
	stroke.Color = C.RingColor
	stroke.Thickness = t
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = circle

	local gradient = Instance.new("UIGradient")
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(HALF, 0),
		NumberSequenceKeypoint.new(HALF + C.RingSeam, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Parent = stroke

	circle.Parent = clip
	clip.Parent = parent
	return gradient
end

local function buildRing(b: TextButton)
	local root = Instance.new("Frame")
	root.Name = C.RingName
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.fromScale(1, 1)
	root.ZIndex = b.ZIndex + C.RingZIndexBoost
	root.Visible = false
	root.Interactable = false
	-- Right half: clip at x 0.5, circle shifted left by one clip width. Left half: clip at 0, circle at 0.
	rightGradient = ringHalf(root, C.RingRightName, HALF, -1)
	leftGradient = ringHalf(root, C.RingLeftName, 0, 0)
	root.Parent = b
	ring = root
end

local function setRing(progress: number)
	local root, rg, lg = ring, rightGradient, leftGradient
	if not root or not rg or not lg then
		return
	end
	if progress <= 0 then
		root.Visible = false
		return
	end
	local p = math.min(progress, 1)
	rg.Rotation = FULL_TURN * math.min(p, HALF)
	lg.Rotation = FULL_TURN * math.max(p, HALF)
	root.Visible = true
end

local function resetRing()
	local root = ring
	if root then
		root.Visible = false
	end
end

-- Target ---------------------------------------------------------------------------------------------

local function scan()
	targetAnchor = nil
	targetPrompt = nil
	local root = rootPart()
	if not root then
		return
	end
	local position = root.Position
	local best = math.huge
	for anchor in nodes do
		local kind = anchor:GetAttribute(C.KindAttr)
		if type(kind) == "string" and C.Kinds[kind] then
			local prompt = anchor:FindFirstChildOfClass("ProximityPrompt")
			if prompt and prompt.Enabled then
				local distance = (anchor.Position - position).Magnitude
				if distance <= prompt.MaxActivationDistance and distance < best then
					best = distance
					targetAnchor = anchor
					targetPrompt = prompt
				end
			end
		end
	end
end

-- Hold -----------------------------------------------------------------------------------------------

local applyVisible: () -> ()

local function endHold(completed: boolean)
	local prompt = lockedPrompt
	for _, conn in holdConns do
		conn:Disconnect()
	end
	table.clear(holdConns)
	lockedPrompt = nil
	lockedAnchor = nil
	holdInput = nil
	resetRing()
	if prompt then
		prompt:InputHoldEnd()
	end
	local b = button
	if completed and b then
		Ui.pop(b)
	end
	applyVisible()
end

local function cancelHold()
	if lockedPrompt then
		endHold(false)
	end
end

local function step()
	local prompt, anchor = lockedPrompt, lockedAnchor
	if not prompt or not anchor then
		return
	end
	local root = rootPart()
	if not root or not prompt.Enabled or prompt.Parent ~= anchor or not anchor:IsDescendantOf(workspace) then
		cancelHold()
		return
	end
	if (anchor.Position - root.Position).Magnitude > prompt.MaxActivationDistance + C.CancelSlack then
		cancelHold()
		return
	end
	local progress = if holdDuration > 0 then math.clamp((os.clock() - holdStart) / holdDuration, 0, 1) else 1
	setRing(progress)
end

local function isHoldInput(input: InputObject): boolean
	local held = holdInput
	if not held then
		return false
	end
	if input == held then
		return true
	end
	return held.UserInputType == Enum.UserInputType.MouseButton1
		and input.UserInputType == Enum.UserInputType.MouseButton1
end

local function beginHold(input: InputObject)
	if lockedPrompt then
		return
	end
	local b = button
	scan()
	local prompt, anchor = targetPrompt, targetAnchor
	if not b or not b.Visible or not prompt or not anchor then
		return
	end
	local character = localPlayer.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if not humanoid or humanoid.Health <= 0 then
		return
	end

	lockedPrompt = prompt
	lockedAnchor = anchor
	holdInput = input
	holdStart = os.clock()
	holdDuration = prompt.HoldDuration

	-- Completed: the prompt fires Triggered itself (client side), for this hold only.
	table.insert(
		holdConns,
		prompt.Triggered:Connect(function()
			if lockedPrompt == prompt then
				endHold(true)
			end
		end)
	)
	table.insert(
		holdConns,
		prompt:GetPropertyChangedSignal("Enabled"):Connect(function()
			if not prompt.Enabled then
				cancelHold()
			end
		end)
	)
	table.insert(
		holdConns,
		prompt.AncestryChanged:Connect(function()
			if prompt.Parent ~= anchor then
				cancelHold()
			end
		end)
	)
	table.insert(
		holdConns,
		anchor.AncestryChanged:Connect(function()
			if not anchor:IsDescendantOf(workspace) then
				cancelHold()
			end
		end)
	)
	table.insert(holdConns, humanoid.Died:Connect(cancelHold))
	-- Release anywhere (the finger may have slid off the button): track the input object until it ends.
	table.insert(
		holdConns,
		UserInputService.InputEnded:Connect(function(ended: InputObject)
			local s = ended.UserInputState
			if isHoldInput(ended) and (s == Enum.UserInputState.End or s == Enum.UserInputState.Cancel) then
				cancelHold()
			end
		end)
	)
	table.insert(holdConns, RunService.RenderStepped:Connect(step))

	-- Ring first: a HoldDuration of 0 may fire Triggered synchronously inside InputHoldBegin.
	setRing(if holdDuration > 0 then 0 else 1)
	prompt:InputHoldBegin()
end

applyVisible = function()
	local b = button
	if not b then
		return
	end
	local show = Responsive.isTouch() and Ui.openPanelName() == "" and (lockedPrompt ~= nil or targetPrompt ~= nil)
	if not show and lockedPrompt then
		-- endHold calls applyVisible again with the hold released.
		endHold(false)
		return
	end
	b.Visible = show
end

-- Lifecycle ------------------------------------------------------------------------------------------

local function addNode(inst: Instance)
	if inst:IsA("BasePart") then
		nodes[inst] = true
	end
end

local function removeNode(inst: Instance)
	if inst:IsA("BasePart") then
		nodes[inst] = nil
	end
end

function PickupButton.init() end

function PickupButton.start()
	local screen = Ui.screen(C.GuiName)
	screen.DisplayOrder = B.DisplayOrder

	local b = Ui.button({
		Name = C.ButtonName,
		Text = C.Text,
		Visible = false,
		BackgroundColor3 = C.Color,
	})
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(B.CornerScale, 0)
	corner.Parent = b
	Ui.stroke(b)
	buildRing(b)
	b.Parent = screen
	button = b
	-- Audited in its slot even while hidden (LayoutAudit), so a covered slot is reported before it is used.
	b:SetAttribute(R.AuditForceAttr, true)
	Responsive.track(b)
	layout()
	Responsive.onChanged(function()
		layout()
		applyVisible()
	end)

	b.InputBegan:Connect(function(input: InputObject)
		if input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then
			return
		end
		beginHold(input)
	end)

	-- Hide at once when a panel opens; reappearance waits for the next scan.
	Ui.onOtherPanelOpened(C.GuiName, applyVisible)

	for _, inst in CollectionService:GetTagged(C.Tag) do
		addNode(inst)
	end
	CollectionService:GetInstanceAddedSignal(C.Tag):Connect(addNode)
	CollectionService:GetInstanceRemovedSignal(C.Tag):Connect(removeNode)

	while true do
		-- Never re-target mid-hold: the locked prompt stays until release / completion / cancel.
		if not lockedPrompt then
			if Responsive.isTouch() then
				scan()
			else
				targetAnchor = nil
				targetPrompt = nil
			end
		end
		applyVisible()
		task.wait(C.ScanInterval)
	end
end

return PickupButton
