--!strict
-- State-driven onboarding hints (GDD 2, First 60 seconds). No modals, never blocks input:
-- one hint bar above the bucket bar plus a client-only guide Beam from the character to the target.
-- The step is recomputed from state keys every Config.Tutorial.Refresh seconds.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local Upgrades = require(Shared:WaitForChild("Data"):WaitForChild("Upgrades"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local State = require(script.Parent:WaitForChild("State"))

local T = Config.Tutorial
local BUCKET_UPGRADE = "bucket"

-- Cost of the first Bigger Bucket level: floor(Base * Growth ^ 0 + 0.5) = round(Base) (GDD 4.5, 25 pearls).
local function firstBucketCost(): number
	for _, row in Upgrades do
		if row.Id == BUCKET_UPGRADE then
			return math.round(row.Base)
		end
	end
	return math.huge
end
local BUCKET_COST = firstBucketCost()

local NODE_TAG = "GlimNode"
local PLOT_TAG = "CovePlot"
local SIDE_SCREEN = "SideMenu"
local COVE_BUTTON = "Cove"

local TEXT_LOW = "Low tide! Walk to a shell and hold the button to scoop a Glim."
local TEXT_HIGH = "High tide! Scoop the shells near the shore."
local TEXT_RETURN = "Bring your Glims home to your cove pool."
local TEXT_MORE = "Catch a few more Glims."
local TEXT_BUY = "Open Cove and buy Bigger Bucket."
local TEXT_PEARLS = "Catch more Glims to earn pearls."
local TEXT_FINAL = "The tide changes every few minutes. Watch the tide card for Spring Tide!"

type Step = { text: string, target: BasePart?, pulse: boolean, final: boolean }

local Tutorial = {}

local player = Players.LocalPlayer
local running = false
local finishing = false
local doneFired = false

local gui: ScreenGui? = nil
local bar: Frame? = nil
local label: TextLabel? = nil
local targetPart: Part? = nil
local targetAttachment: Attachment? = nil
local rootAttachment: Attachment? = nil
local beam: Beam? = nil
local lastPulse = -math.huge
local conns: { RBXScriptConnection } = {}
local unsubs: { () -> () } = {}

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

local function tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

local function rootPart(): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- Targets ---------------------------------------------------------------------------------

local function nearestShell(): BasePart?
	local root = rootPart()
	local origin = if root then root.Position else nil
	local best: BasePart? = nil
	local bestDist = math.huge
	for _, inst in CollectionService:GetTagged(NODE_TAG) do
		if inst:IsA("BasePart") and inst:IsDescendantOf(Workspace) and inst:GetAttribute("ZoneId") == T.ShellZone then
			if not origin then
				return inst
			end
			local d = (inst.Position - origin).Magnitude
			if d < bestDist then
				bestDist = d
				best = inst
			end
		end
	end
	return best
end

local function homePool(): BasePart?
	local plot = State.get("plot")
	if type(plot) ~= "number" then
		return nil
	end
	for _, inst in CollectionService:GetTagged(PLOT_TAG) do
		if inst:IsA("Model") and inst:GetAttribute("PlotIndex") == plot then
			local pool = inst:FindFirstChild("Pool")
			return if pool and pool:IsA("BasePart") then pool else nil
		end
	end
	return nil
end

-- Step from state -------------------------------------------------------------------------

local function computeStep(): Step
	local counts = tbl(State.get("counts"))
	local upgrades = tbl(State.get("upgrades"))
	local stats = tbl(State.get("stats"))
	local items = tbl(State.get("bucket"))
	local pearls = num(State.get("pearls"))

	local catches = num(counts.catches)
	local delivered = num(counts.delivered)
	local bucketLevel = num(upgrades[BUCKET_UPGRADE])

	-- Step D
	if bucketLevel >= 1 then
		return { text = TEXT_FINAL, target = nil, pulse = false, final = true }
	end
	-- Step C
	if delivered > 0 then
		if pearls >= BUCKET_COST then
			return { text = TEXT_BUY, target = nil, pulse = true, final = false }
		end
		return { text = TEXT_PEARLS, target = nearestShell(), pulse = false, final = false }
	end
	-- Step A
	if catches == 0 then
		local text = if WorldClock.tide().Group == "Low" then TEXT_LOW else TEXT_HIGH
		return { text = text, target = nearestShell(), pulse = false, final = false }
	end
	-- Step B
	local count = #items
	local cap = num(stats.BucketCap)
	local full = cap > 0 and count >= cap
	if count > 0 and (full or catches >= T.MinCatchesToReturn) then
		return { text = TEXT_RETURN, target = homePool(), pulse = false, final = false }
	end
	return { text = TEXT_MORE, target = nearestShell(), pulse = false, final = false }
end

-- Hint bar --------------------------------------------------------------------------------

local function layoutBar()
	local frame = bar
	if not frame then
		return
	end
	local size = if Responsive.isTouch() then Config.Responsive.HintSizeTouch else Config.Responsive.HintMaxDesktop
	frame.Size = UDim2.fromOffset(size.X, size.Y)
	frame.Position = UDim2.new(0.5, 0, 1, -(Responsive.barBottom() + Config.Hud.BarSize.Y + T.AboveBar))
end

local function buildGui()
	local screen = Ui.screen("Tutorial")
	screen.DisplayOrder = T.DisplayOrder
	gui = screen

	local frame = Ui.frame({
		Name = "HintBar",
		AnchorPoint = Vector2.new(0.5, 1),
		Active = false,
	})
	Ui.corner(frame)
	Ui.stroke(frame, Ui.colors.Accent)

	local text = Ui.label({
		Name = "Text",
		Size = UDim2.new(1, -2 * T.TextPad, 1, -2 * T.TextPad),
		Position = UDim2.fromOffset(T.TextPad, T.TextPad),
		Text = "",
	})
	Ui.hintText(text)
	text.Parent = frame

	bar = frame
	label = text
	layoutBar()
	frame.Parent = screen
	Responsive.track(frame)
	table.insert(unsubs, Responsive.onChanged(layoutBar))
end

-- Guide beam ------------------------------------------------------------------------------

local function ensureBeam(): Beam
	local existing = beam
	if existing and existing.Parent then
		return existing
	end
	local part = Instance.new("Part")
	part.Name = "TutorialTarget"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.one
	local attach = Instance.new("Attachment")
	attach.Name = "BeamTarget"
	attach.Parent = part

	local b = Instance.new("Beam")
	b.Name = "TutorialBeam"
	b.Width0 = T.BeamWidth
	b.Width1 = T.BeamWidth
	b.FaceCamera = true
	b.Color = ColorSequence.new(Ui.colors.Accent)
	b.Transparency = NumberSequence.new(T.BeamTransparency)
	b.Attachment1 = attach
	b.Enabled = false
	b.Parent = part
	part.Parent = Workspace

	targetPart = part
	targetAttachment = attach
	beam = b
	return b
end

-- Keeps the root attachment on the current character's HumanoidRootPart (re-created after respawn).
local function ensureRootAttachment(): Attachment?
	local root = rootPart()
	local current = rootAttachment
	if current and root and current.Parent == root then
		return current
	end
	if current then
		current:Destroy()
		rootAttachment = nil
	end
	if not root then
		return nil
	end
	local attach = Instance.new("Attachment")
	attach.Name = "TutorialBeamRoot"
	attach.Parent = root
	rootAttachment = attach
	return attach
end

local function updateBeam(target: BasePart?)
	local b = ensureBeam()
	local root = ensureRootAttachment()
	if not target or not root or not target:IsDescendantOf(Workspace) then
		b.Enabled = false
		return
	end
	local part = targetPart :: Part
	part.CFrame = CFrame.new(target.Position)
	b.Attachment0 = root
	b.Enabled = true
end

-- Lifecycle -------------------------------------------------------------------------------

local function cleanup()
	running = false
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	for _, unsub in unsubs do
		unsub()
	end
	table.clear(unsubs)
	if targetPart then
		targetPart:Destroy()
	end
	if rootAttachment then
		rootAttachment:Destroy()
	end
	if gui then
		gui:Destroy()
	end
	targetPart, targetAttachment, rootAttachment, beam = nil, nil, nil, nil
	gui, bar, label = nil, nil, nil
end

local function finish()
	if not doneFired then
		doneFired = true
		Remotes.event("TutorialDone"):FireServer()
	end
	cleanup()
end

local function pulseCove()
	local now = os.clock()
	if now - lastPulse < T.ButtonPulse then
		return
	end
	local side = player:FindFirstChild("PlayerGui")
	local screen = side and side:FindFirstChild(SIDE_SCREEN)
	local buttons = screen and screen:FindFirstChild("Buttons")
	local button = buttons and buttons:FindFirstChild(COVE_BUTTON)
	if button and button:IsA("GuiObject") then
		lastPulse = now
		Ui.pop(button)
	end
end

local function tick()
	local step = computeStep()
	local text = label
	if text then
		text.Text = step.text
	end
	if step.final then
		updateBeam(nil)
		if not finishing then
			finishing = true
			task.delay(T.FinalHintSeconds, function()
				if running then
					finish()
				end
			end)
		end
		return
	end
	if step.pulse then
		pulseCove()
	end
	updateBeam(step.target)
end

function Tutorial.start()
	State.ready()
	if State.get("tutorial") == true then
		return
	end
	running = true
	buildGui()

	-- Flag set elsewhere (another session): stop without firing again.
	table.insert(unsubs, State.onChanged("tutorial", function(value: any)
		if value == true and running then
			doneFired = true
			cleanup()
		end
	end))
	table.insert(conns, player.CharacterAdded:Connect(function()
		if running then
			ensureRootAttachment()
		end
	end))

	while running do
		local ok, err = pcall(tick)
		if not ok then
			warn(`[Tutorial] tick failed: {tostring(err)}`)
		end
		if not running then
			break
		end
		task.wait(T.Refresh)
	end
end

return Tutorial
