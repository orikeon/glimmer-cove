--!strict
-- Glim info card (T155): click (mouse) or tap (touch) a resident Glim floating around any CovePlot pool to show a
-- small BillboardGui above it: name (rarity colour), rarity (+ variant), trait line; on the local player's own pool
-- also the resident's pearls/min and bond. Client only, read-only: picking goes through CoveVisuals.pickResident
-- (Glim parts stay CanQuery = false). One reused BillboardGui; the bottom 'Actions' row is left empty for T160.
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Read = require(Lib:WaitForChild("Read"))

local State = require(script.Parent:WaitForChild("State"))
local CoveVisuals = require(script.Parent:WaitForChild("CoveVisuals"))

local C = Config.GlimCard
local P = Config.Panel

local localPlayer = Players.LocalPlayer

-- Result of CoveVisuals.pickResident (kept here so CoveVisuals only gains the function itself).
type Pick = { key: string, model: Model, plot: Model, slot: number, ownerId: number }

type Touch ={ at: number, start: Vector2, moved: boolean }

type Card = {
	gui: BillboardGui,
	frame: Frame,
	stroke: UIStroke,
	pad: UIPadding,
	rows: { GuiObject }, -- every list row in layout order, used to size the card from the visible ones
	name: TextLabel,
	rarity: TextLabel,
	trait: TextLabel,
	rate: TextLabel,
	bond: TextLabel,
	actions: Frame,
}

local GlimCard = {}

local started = false
local card: Card? = nil
local openGen = 0 -- bumped on every open / close; the check loop of an older open stops
local openConns: { RBXScriptConnection } = {}
local mouseDown = false
local touches: { [InputObject]: Touch } = {}

local function row(parent: Instance, name: string, height: number, order: number, color: Color3): TextLabel
	local label = Ui.label({
		Name = name,
		Size = UDim2.new(1, 0, 0, height),
		LayoutOrder = order,
		TextColor3 = color,
		Text = "",
		Parent = parent,
	})
	return label
end

local function buildCard(): Card
	local gui = Instance.new("BillboardGui")
	gui.Name = C.Name
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	gui.StudsOffset = C.StudsOffset
	gui.MaxDistance = C.MaxDistance
	gui.Enabled = false

	local frame = Ui.frame({
		Name = "Card",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.Background,
		BackgroundTransparency = C.BackgroundTransparency,
		Parent = gui,
	})
	Ui.corner(frame)
	local stroke = Ui.stroke(frame, C.NameFallback)

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, C.Pad)
	pad.PaddingBottom = UDim.new(0, C.Pad)
	pad.PaddingLeft = UDim.new(0, C.Pad)
	pad.PaddingRight = UDim.new(0, C.Pad)
	pad.Parent = frame

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, C.Gap)
	list.Parent = frame

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	local name = row(frame, "Name", C.NameHeight, nextOrder(), C.NameFallback)
	local rarity = row(frame, "Rarity", C.RowHeight, nextOrder(), C.Text)
	local trait = row(frame, "Trait", C.TraitHeight, nextOrder(), C.SubText)
	Ui.hintText(trait)
	local rate = row(frame, "Rate", C.RowHeight, nextOrder(), C.Text)
	local bond = row(frame, "Bond", C.RowHeight, nextOrder(), C.Text)
	local actions = Ui.frame({
		Name = "Actions",
		Size = UDim2.new(1, 0, 0, C.ActionsHeight),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(),
		Parent = frame,
	})

	local rows: { GuiObject } = { name, rarity, trait, rate, bond, actions }

	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	return {
		gui = gui,
		frame = frame,
		stroke = stroke,
		pad = pad,
		rows = rows,
		name = name,
		rarity = rarity,
		trait = trait,
		rate = rate,
		bond = bond,
		actions = actions,
	}
end

local function getCard(): Card
	local c = card
	if c and c.gui.Parent ~= nil then
		return c
	end
	if c then
		c.gui:Destroy()
	end
	local built = buildCard()
	card = built
	return built
end

local function disconnectAll()
	for _, conn in openConns do
		conn:Disconnect()
	end
	table.clear(openConns)
end

local function close()
	openGen += 1
	disconnectAll()
	local c = card
	if c then
		c.gui.Enabled = false
		c.gui.Adornee = nil
	end
end

-- Same formats as the Cove panel Pool tab (CovePanel rateText / glimLines).
local function rateText(key: string, count: number): string
	local rate = string.format(`%.{P.PoolRateDecimals}f`, GlimInfo.poolRate(key, count))
	return string.format(C.RateText, string.format(P.PoolRateBadgeText, rate))
end

local function bondText(count: number): string
	return string.format(P.PoolBondText, tostring(GlimInfo.stars(count)), tostring(#Config.Glims.Bond.Thresholds))
end

local function rarityText(key: string): string
	local speciesId, variantId = GlimInfo.split(key)
	local species = GlimInfo.species(speciesId)
	if species == nil then
		return ""
	end
	-- displayName only differs from the species name for a named, non-normal variant (as in CovePanel).
	local variant = GlimInfo.variant(variantId)
	if variant and GlimInfo.displayName(key) ~= species.Name then
		return string.format(C.RarityVariantText, species.Rarity, variant.Name)
	end
	return species.Rarity
end

local function fill(c: Card, key: string, mine: boolean)
	local speciesId = (GlimInfo.split(key))
	local color = GlimInfo.rarityColor(speciesId, C.NameFallback)
	c.name.Text = GlimInfo.displayName(key)
	c.name.TextColor3 = color
	c.stroke.Color = color
	c.rarity.Text = rarityText(key)
	local trait = GlimInfo.trait(speciesId)
	local traitLine = if trait then trait.Line else ""
	c.trait.Text = traitLine
	c.trait.Visible = traitLine ~= ""

	local count = Read.num(Read.tbl(State.get("glims"))[key])
	c.rate.Visible = mine
	c.bond.Visible = mine
	if mine then
		c.rate.Text = rateText(key, count)
		c.bond.Text = bondText(count)
	end

	-- Height from the rows actually shown: padding + visible row heights + one list gap between each pair.
	local height = c.pad.PaddingTop.Offset + c.pad.PaddingBottom.Offset
	local shown = 0
	for _, item in c.rows do
		if item.Visible then
			height += item.Size.Y.Offset
			shown += 1
		end
	end
	if shown > 0 then
		height += C.Gap * (shown - 1)
	end
	c.gui.Size = UDim2.fromOffset(C.Width, height)
end

local function shouldClose(adornee: BasePart, openedAt: number): boolean
	if adornee.Parent == nil then
		return true
	end
	if os.clock() - openedAt >= C.AutoHide then
		return true
	end
	local camera = Workspace.CurrentCamera
	if camera and (camera.CFrame.Position - adornee.Position).Magnitude > C.CloseDistance then
		return true
	end
	return false
end

local function open(pick: Pick)
	local adornee = pick.model.PrimaryPart
	if adornee == nil then
		close()
		return
	end
	close()
	local gen = openGen
	local c = getCard()
	fill(c, pick.key, pick.ownerId ~= 0 and pick.ownerId == localPlayer.UserId)
	c.gui.Adornee = adornee
	c.gui.Enabled = true
	Ui.pop(c.frame)

	table.insert(openConns, pick.model.Destroying:Connect(function()
		if openGen == gen then
			close()
		end
	end))

	local openedAt = os.clock()
	task.spawn(function()
		while openGen == gen do
			task.wait(C.CheckInterval)
			if openGen ~= gen then
				return
			end
			if shouldClose(adornee, openedAt) then
				close()
				return
			end
		end
	end)
end

-- InputObject.Position is in GUI space (below the top-bar inset); ViewportPointToRay wants viewport pixels.
local function pickAt(screen: Vector2)
	if Ui.openPanelName() ~= "" then
		return
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	local inset = GuiService:GetGuiInset()
	local viewport = screen + inset
	local ray = camera:ViewportPointToRay(viewport.X, viewport.Y)
	local pick = CoveVisuals.pickResident(ray, C.PickDistance, C.PickRadius)
	if pick then
		open(pick)
	else
		close()
	end
end

local function flat(v: Vector3): Vector2
	return Vector2.new(v.X, v.Y)
end

-- On touch devices Roblox can also deliver an emulated MouseButton1 for a finger. Those must not count as clicks,
-- or a camera drag would open the card on release: only the Touch path (tap time + slop) handles fingers.
local function touchActive(): boolean
	return next(touches) ~= nil or UserInputService:GetLastInputType() == Enum.UserInputType.Touch
end

local function onInputBegan(input: InputObject, gameProcessed: boolean)
	if input.KeyCode == Enum.KeyCode.Escape then
		close()
		return
	end
	if gameProcessed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		mouseDown = not touchActive()
	elseif input.UserInputType == Enum.UserInputType.Touch then
		mouseDown = false
		touches[input] = { at = os.clock(), start = flat(input.Position), moved = false }
	end
end

local function onInputChanged(input: InputObject, _gameProcessed: boolean)
	if input.UserInputType ~= Enum.UserInputType.Touch then
		return
	end
	local t = touches[input]
	if t and (flat(input.Position) - t.start).Magnitude > C.TapSlop then
		t.moved = true
	end
end

local function onInputEnded(input: InputObject, gameProcessed: boolean)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		local wasDown = mouseDown
		mouseDown = false
		if wasDown and not gameProcessed and not touchActive() then
			pickAt(flat(input.Position))
		end
	elseif input.UserInputType == Enum.UserInputType.Touch then
		local t = touches[input]
		touches[input] = nil
		if t == nil or gameProcessed or t.moved then
			return
		end
		local pos = flat(input.Position)
		if os.clock() - t.at <= C.TapTime and (pos - t.start).Magnitude <= C.TapSlop then
			pickAt(pos)
		end
	end
end

function GlimCard.init() end

function GlimCard.start()
	if started then
		return
	end
	started = true
	UserInputService.InputBegan:Connect(onInputBegan)
	UserInputService.InputChanged:Connect(onInputChanged)
	UserInputService.InputEnded:Connect(onInputEnded)
end

return GlimCard
