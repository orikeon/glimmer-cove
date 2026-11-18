--!strict
-- Glim info card (T155): click (mouse) or tap (touch) a resident Glim floating around any CovePlot pool to show a
-- small BillboardGui above it: name (rarity colour), rarity (+ variant), trait line; on the local player's own pool
-- also the resident's pearls/min and bond. Client only, read-only: picking goes through CoveVisuals.pickResident
-- (Glim parts stay CanQuery = false). One reused BillboardGui; the bottom 'Actions' row is left empty for T160.
-- T159.5: a pick under drawn HUD (text / image / opaque frame) is rejected for mouse, touch and hover alike, and two
-- reused Highlights under the camera outline the hovered Glim (desktop) and the Glim whose card is open.
-- T160: on the local player's own pool the card adds an 'As a pet' preview and pet buttons in the Actions row
-- (Unlock pet slot / Take as pet / Swap with <pet> + Unlock next slot). The client only fires SetPet or opens the
-- pass prompt through StorePanel.promptPass; the server validates and does the move.
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Read = require(Lib:WaitForChild("Read"))
local Quality = require(Lib:WaitForChild("Quality"))

local State = require(script.Parent:WaitForChild("State"))
local CoveVisuals = require(script.Parent:WaitForChild("CoveVisuals"))
local Toasts = require(script.Parent:WaitForChild("Toasts"))
local StorePanel = require(script.Parent:WaitForChild("StorePanel"))

local C = Config.GlimCard
local P = Config.Panel
local PETS = Config.Pets
local EMPTY = ""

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
	preview: TextLabel,
	actions: Frame,
}

local GlimCard = {}

local started = false
local card: Card? = nil
local openGen = 0 -- bumped on every open / close; the check loop of an older open stops
local openConns: { RBXScriptConnection } = {}
local mouseDown = false
local touches: { [InputObject]: Touch } = {}

local hoverLight: Highlight? = nil
local selectedLight: Highlight? = nil
local hoverModel: Model? = nil -- model the Hover outline is on (nil = hidden)
local hoverKey = "" -- glim key of hoverModel (to re-show its outline when graphics quality recovers)
local selectedModel: Model? = nil -- model whose card is open (nil = none)
local selectedKey = "" -- glim key of selectedModel
local outlinesAllowed = true -- last Quality.level() >= C.OutlineMinQuality result, re-read every hover interval
local hoverElapsed = 0
local openPick: Pick? = nil -- pick whose card is open (refilled when "pets" / "passes" change)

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
	local preview = row(frame, "PetPreview", C.PreviewHeight, nextOrder(), C.SubText)
	Ui.hintText(preview)
	local actions = Ui.frame({
		Name = "Actions",
		Size = UDim2.new(1, 0, 0, C.ActionsHeight),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(),
		Visible = false,
		Parent = frame,
	})
	local actionList = Instance.new("UIListLayout")
	actionList.FillDirection = Enum.FillDirection.Vertical
	actionList.SortOrder = Enum.SortOrder.LayoutOrder
	actionList.Padding = UDim.new(0, C.ButtonGap)
	actionList.Parent = actions

	-- The pet buttons live inside this BillboardGui, which must accept input for them to be clickable.
	gui.Active = true

	local rows: { GuiObject } = { name, rarity, trait, rate, bond, preview, actions }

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
		preview = preview,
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

-- One reused Highlight per role, under the camera (client-local; a Glim model is destroyed on unbuild). Recreated
-- when its Parent became nil (camera replaced / destroyed). nil when there is no camera yet.
local function getLight(existing: Highlight?, name: string, outlineTransparency: number): Highlight?
	if existing and existing.Parent ~= nil then
		return existing
	end
	if existing then
		existing:Destroy()
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local light = Instance.new("Highlight")
	light.Name = name
	light.Enabled = false
	light.Adornee = nil
	light.FillTransparency = C.OutlineFillTransparency
	light.OutlineTransparency = outlineTransparency
	light.DepthMode = C.OutlineDepthMode
	light.Parent = camera
	return light
end

local function hideLight(light: Highlight?)
	if light then
		light.Enabled = false
		light.Adornee = nil
	end
end

-- Shows the outline on model in the Glim's rarity colour; hidden instead on low graphics (read lazily here).
local function showLight(light: Highlight?, model: Model, key: string)
	if light == nil then
		return
	end
	outlinesAllowed = Quality.level() >= C.OutlineMinQuality
	if not outlinesAllowed then
		hideLight(light)
		return
	end
	local color = GlimInfo.rarityColor((GlimInfo.split(key)), C.NameFallback)
	light.OutlineColor = color
	light.FillColor = color
	light.Adornee = model
	light.Enabled = true
end

local function setHover(pick: Pick?)
	local model = if pick then pick.model else nil
	if model == hoverModel then
		return
	end
	hoverModel = model
	hoverKey = if pick then pick.key else ""
	if pick then
		hoverLight = getLight(hoverLight, C.HoverName, C.HoverOutlineTransparency)
		showLight(hoverLight, pick.model, pick.key)
	else
		hideLight(hoverLight)
	end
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
	selectedModel = nil
	selectedKey = ""
	openPick = nil
	hideLight(selectedLight)
end

-- Graphics level changed while an outline may be up: below OutlineMinQuality both lights are hidden, on recovery the
-- current Hover / Selected models get their outline back. Writes Highlight properties only on an actual change.
local function refreshQuality()
	local allowed = Quality.level() >= C.OutlineMinQuality
	if allowed == outlinesAllowed then
		return
	end
	outlinesAllowed = allowed
	if not allowed then
		hideLight(hoverLight)
		hideLight(selectedLight)
		return
	end
	local sel = selectedModel
	if sel and sel.Parent ~= nil then
		selectedLight = getLight(selectedLight, C.SelectedName, C.OutlineTransparency)
		showLight(selectedLight, sel, selectedKey)
	end
	local hov = hoverModel
	if hov and hov.Parent ~= nil then
		hoverLight = getLight(hoverLight, C.HoverName, C.HoverOutlineTransparency)
		showLight(hoverLight, hov, hoverKey)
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

-- Pet actions (T160) --------------------------------------------------------------------------------

local function previewText(key: string, count: number): string
	local rate = string.format(`%.{P.PoolRateDecimals}f`, GlimInfo.poolRate(key, count) * PETS.BonusMult)
	local trait = GlimInfo.trait((GlimInfo.split(key)))
	local line = if trait then trait.Line else ""
	if line == "" then
		return string.format(C.PetPreviewNoTraitText, rate)
	end
	return string.format(C.PetPreviewText, rate, line, tostring(PETS.BonusMult))
end

-- Prompts the first not-owned pet pass in PassKeys order (the slot this button unlocks). If that pass is
-- disabled (Id 0: StorePanel.promptPass returns false without touching MarketplaceService) or every pass is
-- owned, a toast instead. Never falls through to a later pass. Shared with the Cove panel Pets row (T161) as
-- GlimCard.unlockPetSlot.
local function unlockSlot()
	local owned = Read.tbl(State.get("passes"))
	for _, passKey in PETS.PassKeys do
		if owned[passKey] ~= true then
			if not StorePanel.promptPass(passKey) then
				Toasts.show(C.PetSoonText, C.PetSoonToastKind)
			end
			return
		end
	end
	Toasts.show(C.PetSoonText, C.PetSoonToastKind)
end

GlimCard.unlockPetSlot = unlockSlot

local function setPet(slot: number, key: string)
	Remotes.event("SetPet"):FireServer(slot, key)
	close()
	Toasts.show(string.format(C.PetTakenText, GlimInfo.displayName(key)), C.PetToastKind)
end

local function addButton(c: Card, order: number, text: string, color: Color3, textColor: Color3, onClick: () -> ())
	local button = Ui.button({
		Name = `Action{order}`,
		Text = text,
		Size = UDim2.new(1, 0, 0, C.ButtonHeight),
		BackgroundColor3 = color,
		TextColor3 = textColor,
		LayoutOrder = order,
		Parent = c.actions,
	})
	Ui.corner(button)
	button.Activated:Connect(onClick)
end

-- Rebuilds the Actions row: 0 unlocked slots -> Unlock; a free unlocked slot -> Take (first free); all unlocked
-- slots full -> one Swap per slot, plus Unlock next slot while fewer than MaxSlots are unlocked. Returns the count.
local function fillActions(c: Card, key: string, mine: boolean): number
	for _, child in c.actions:GetChildren() do
		if child:IsA("GuiButton") then
			child:Destroy()
		end
	end
	if not mine then
		return 0
	end
	local pets = Read.tbl(State.get("pets"))
	local keys = Read.tbl(pets.Keys)
	local slots = math.clamp(math.floor(Read.num(pets.Slots)), 0, PETS.MaxSlots)
	local count = 0
	local function add(text: string, color: Color3, textColor: Color3, onClick: () -> ())
		count += 1
		addButton(c, count, text, color, textColor, onClick)
	end

	if slots == 0 then
		add(C.UnlockFirstText, Ui.colors.Accent, Ui.colors.Text, unlockSlot)
		return count
	end
	local freeSlot: number? = nil
	for slot = 1, slots do
		local petKey = keys[slot]
		if type(petKey) ~= "string" or petKey == EMPTY then
			freeSlot = slot
			break
		end
	end
	if freeSlot then
		local slot = freeSlot
		add(C.TakeText, Ui.colors.Good, P.DarkText, function()
			setPet(slot, key)
		end)
		return count
	end
	for slot = 1, slots do
		local petName = GlimInfo.displayName(keys[slot] :: string)
		add(string.format(C.SwapText, petName), Ui.colors.Accent, Ui.colors.Text, function()
			setPet(slot, key)
		end)
	end
	if slots < PETS.MaxSlots then
		local nextSlot = slots + 1
		local ordinal = C.SlotOrdinals[nextSlot] or tostring(nextSlot)
		add(string.format(C.UnlockNextText, ordinal), Ui.colors.Accent, Ui.colors.Text, unlockSlot)
	end
	return count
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
		c.preview.Text = previewText(key, count)
	end
	c.preview.Visible = mine

	local buttons = fillActions(c, key, mine)
	c.actions.Visible = buttons > 0
	if buttons > 0 then
		c.actions.Size = UDim2.new(1, 0, 0, C.ButtonHeight * buttons + C.ButtonGap * (buttons - 1))
	else
		c.actions.Size = UDim2.new(1, 0, 0, C.ActionsHeight)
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

local function isMine(pick: Pick): boolean
	return pick.ownerId ~= 0 and pick.ownerId == localPlayer.UserId
end

-- "pets" / "passes" changed while an own-pool card is open: refill so the buttons match the new slots.
local function refreshOpen()
	local pick = openPick
	local c = card
	if pick == nil or c == nil or not c.gui.Enabled or not isMine(pick) then
		return
	end
	fill(c, pick.key, true)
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
	fill(c, pick.key, isMine(pick))
	openPick = pick
	c.gui.Adornee = adornee
	c.gui.Enabled = true
	Ui.pop(c.frame)

	-- Selected wins over Hover on the same model.
	selectedModel = pick.model
	selectedKey = pick.key
	if hoverModel == pick.model then
		setHover(nil)
	end
	selectedLight = getLight(selectedLight, C.SelectedName, C.OutlineTransparency)
	showLight(selectedLight, pick.model, pick.key)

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

-- True only when obj is really drawn over the world: outside the card, in an enabled, non-pass-through
-- LayerCollector, visible up its whole GuiObject chain, and drawing a background, text or image. Transparent layout
-- containers never block, or no Glim could ever be clicked.
local function blocksPick(obj: GuiObject): boolean
	local c = card
	if c and obj:IsDescendantOf(c.gui) then
		return false
	end
	local layer = obj:FindFirstAncestorWhichIsA("LayerCollector")
	if layer == nil then
		return false
	end
	local collector = layer :: LayerCollector
	if not collector.Enabled or table.find(C.PassThroughGuis, collector.Name) ~= nil then
		return false
	end
	local node: Instance? = obj
	while node and node ~= collector do
		if node:IsA("GuiObject") and not (node :: GuiObject).Visible then
			return false
		end
		node = node.Parent
	end
	if obj.BackgroundTransparency < 1 then
		return true
	end
	if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
		local text = obj :: any
		return text.Text ~= "" and text.TextTransparency < 1
	end
	if obj:IsA("ImageLabel") or obj:IsA("ImageButton") then
		local image = obj :: any
		return image.Image ~= "" and image.ImageTransparency < 1
	end
	return false
end

-- guiPos is GUI space (InputObject.Position space, below the top-bar inset); ViewportPointToRay wants viewport
-- pixels. The ray goes first; only a hit pays for the UI query (GetGuiObjectsAtPosition takes GUI space).
local function pickUnder(guiPos: Vector2): Pick?
	if Ui.openPanelName() ~= "" then
		return nil
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local inset = GuiService:GetGuiInset()
	local viewport = guiPos + inset
	local ray = camera:ViewportPointToRay(viewport.X, viewport.Y)
	local pick: Pick? = CoveVisuals.pickResident(ray, C.PickDistance, C.PickRadius)
	if pick == nil then
		return nil
	end
	local playerGui = localPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		for _, obj in playerGui:GetGuiObjectsAtPosition(guiPos.X, guiPos.Y) do
			if blocksPick(obj) then
				return nil
			end
		end
	end
	return pick
end

local function pickAt(screen: Vector2)
	-- Unchanged from T155: a click while a panel is open neither opens nor closes the card.
	if Ui.openPanelName() ~= "" then
		return
	end
	local pick = pickUnder(screen)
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

-- Desktop hover outline: throttled to one check every C.HoverInterval seconds; Highlight properties are written only
-- when the hovered model changes (setHover returns early otherwise).
local function hoverCheck()
	if not UserInputService.MouseEnabled or touchActive() then
		setHover(nil)
		return
	end
	-- NOTE: GetMouseLocation is viewport space (it does NOT account for the GUI inset, unlike InputObject.Position /
	-- Mouse.X,Y, which sit below the top bar), so the inset is subtracted here to hand pickUnder the same GUI space
	-- the click path passes; pickUnder adds it back for ViewportPointToRay. Hover and click therefore agree.
	local inset = GuiService:GetGuiInset()
	local pick = pickUnder(UserInputService:GetMouseLocation() - inset)
	-- Selected wins over Hover; an unbuilt model (Parent nil) is never hovered. Any miss hides the Hover outline.
	if pick and (pick.model == selectedModel or pick.model.Parent == nil) then
		pick = nil
	end
	setHover(pick)
end

local function onHeartbeat(dt: number)
	hoverElapsed += dt
	if hoverElapsed < C.HoverInterval then
		return
	end
	hoverElapsed = 0
	refreshQuality()
	hoverCheck()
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
	RunService.Heartbeat:Connect(onHeartbeat)
	State.onChanged("pets", refreshOpen)
	State.onChanged("passes", refreshOpen)
end

return GlimCard
