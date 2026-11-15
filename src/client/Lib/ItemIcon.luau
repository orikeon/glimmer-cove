--!strict
-- Item icons drawn in code (T106). Every draw function fills a holder Frame with GuiObjects only (destroying the
-- holder cleans everything up) and keeps the icon square with a UIAspectRatioConstraint.
--   glyph(holder, spec, opts?)        rounded tile with a Unicode glyph (or the icon_<Key> image when Assets has it)
--   swatch(holder, color, color2?, kind)  Style icons: 'Bubble' circle, 'Trail' gradient bar, 'Title' "Aa" tile
--   glim(holder, key)                 GlimIcon viewport on a dark square (expensive: callers must not rebuild it
--                                      on every state change; SlotGrid / Inventory redraw only on IconKey changes)
-- Spec lookups with fallbacks (a row missing from Config.Icons never errors): upgradeSpec, toolSpec, charmSpec,
-- decorSpec, styleSlotSpec.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Assets = require(Shared:WaitForChild("Assets"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local IconsData = require(Shared:WaitForChild("Data"):WaitForChild("Icons"))

local Ui = require(script.Parent:WaitForChild("Ui"))
local GlimIcon = require(script.Parent:WaitForChild("GlimIcon"))

export type IconSpec = IconsData.IconSpec
export type GlyphOpts = { Ghost: boolean?, Color2: Color3? }

local P = Config.Panel
local ICONS = Config.Icons
local ASSET_PREFIX = "icon_"
local TILE = "Tile"
local KIND_BUBBLE = "Bubble"
local KIND_TRAIL = "Trail"
local KIND_TITLE = "Title"

local ItemIcon = {}

-- Fallback when nothing matches: the EmptyPlus glyph in the accent colour.
local function fallbackSpec(): IconSpec
	return { Glyph = ICONS.EmptyPlus.Glyph, Color = Ui.colors.Accent, Key = ICONS.EmptyPlus.Key }
end

function ItemIcon.upgradeSpec(id: string): IconSpec
	return ICONS.Upgrades[id] or fallbackSpec()
end

-- family: the tool's Family (used when the tool Id has no row yet).
function ItemIcon.toolSpec(id: string, family: string?): IconSpec
	local row = ICONS.Tools[id]
	if row then
		return row
	end
	if family ~= nil then
		local fam = ICONS.Families[family]
		if fam then
			return fam
		end
	end
	return fallbackSpec()
end

function ItemIcon.familySpec(family: string): IconSpec
	return ICONS.Families[family] or fallbackSpec()
end

function ItemIcon.charmSpec(id: string): IconSpec
	return ICONS.Charms[id] or ICONS.CharmGeneric
end

-- color: the decor row's Color (the tile colour); the Archetype picks the glyph.
function ItemIcon.decorSpec(archetype: string, color: Color3?): IconSpec
	local row = ICONS.DecorArchetypes[archetype]
	local base = row or fallbackSpec()
	return { Glyph = base.Glyph, Color = color or base.Color, Key = base.Key }
end

function ItemIcon.styleSlotSpec(kind: string): IconSpec
	return ICONS.StyleSlots[kind] or fallbackSpec()
end

-- Square tile filling the holder (centred, aspect 1).
local function makeTile(holder: Frame, color: Color3): Frame
	local tile = Ui.frame({
		Name = TILE,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = color,
		BackgroundTransparency = 0,
	})
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	-- Fit inside the holder (cells give a wider-than-tall icon area): never overflow onto caption/label.
	aspect.AspectType = Enum.AspectType.FitWithinMaxSize
	aspect.Parent = tile
	tile.Parent = holder
	return tile
end

-- Fully rounded ends (circle on a square).
local function makeRound(target: GuiObject)
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(P.IconRoundScale, 0)
	round.Parent = target
end

-- Centred, scaled text without the shared MaxTextSize cap (big side-panel icons must grow with the tile).
local function centredText(parent: Instance, text: string, frac: number, color: Color3): TextLabel
	local label = Ui.label({
		Name = "Glyph",
		Text = text,
		TextColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(frac, frac),
	})
	local cap = label:FindFirstChildOfClass("UITextSizeConstraint")
	if cap then
		cap:Destroy()
	end
	label.Parent = parent
	return label
end

function ItemIcon.glyph(holder: Frame, spec: IconSpec, opts: GlyphOpts?)
	local ghost = opts ~= nil and opts.Ghost == true
	local strokeColor = (opts and opts.Color2) or spec.Color
	local bg = if ghost then P.IconGhostBg else spec.Color:Lerp(P.IconTileDark, P.IconTileDarken)
	local tile = makeTile(holder, bg)
	Ui.corner(tile)
	local stroke = Ui.stroke(tile, strokeColor, if ghost then P.IconGhostStroke else P.IconStroke)
	if ghost then
		stroke.Transparency = P.IconGhostStrokeAlpha
	end

	local image = Assets.get(ASSET_PREFIX .. spec.Key)
	if type(image) == "string" then
		local img = Instance.new("ImageLabel")
		img.Name = "Image"
		img.BackgroundTransparency = 1
		img.BorderSizePixel = 0
		img.Image = image
		img.ScaleType = Enum.ScaleType.Fit
		img.AnchorPoint = Vector2.new(0.5, 0.5)
		img.Position = UDim2.fromScale(0.5, 0.5)
		img.Size = UDim2.fromScale(P.IconGlyphFrac, P.IconGlyphFrac)
		if ghost then
			img.ImageTransparency = P.IconGhostAlpha
		end
		img.Parent = tile
		return
	end

	local glyph = centredText(tile, spec.Glyph, P.IconGlyphFrac, spec.Color)
	if ghost then
		glyph.TextTransparency = P.IconGhostAlpha
	end
end

function ItemIcon.swatch(holder: Frame, color: Color3, color2: Color3?, kind: string)
	if kind == KIND_BUBBLE then
		local bubble = makeTile(holder, color)
		bubble.Name = "Bubble"
		makeRound(bubble)
		local dot = Ui.frame({
			Name = "Highlight",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(P.IconBubbleHighlightPos.X, P.IconBubbleHighlightPos.Y),
			Size = UDim2.fromScale(P.IconBubbleHighlightFrac, P.IconBubbleHighlightFrac),
			BackgroundColor3 = P.IconHighlight,
			BackgroundTransparency = 0,
			Parent = bubble,
		})
		makeRound(dot)
		return
	end

	local tile = makeTile(holder, P.IconTileDark)
	Ui.corner(tile)
	Ui.stroke(tile, color2 or color, P.IconStroke)

	if kind == KIND_TRAIL then
		local bar = Ui.frame({
			Name = "Trail",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(P.IconGlyphFrac, P.IconTrailBarFrac),
			BackgroundColor3 = P.IconHighlight,
			BackgroundTransparency = 0,
			Parent = tile,
		})
		makeRound(bar)
		local gradient = Instance.new("UIGradient")
		gradient.Color = ColorSequence.new(color, color2 or color)
		gradient.Rotation = P.IconTrailRotation
		gradient.Parent = bar
		return
	end

	-- 'Title' (and any unknown kind): "Aa" in the colour with a dark outline.
	local text = centredText(tile, P.IconTitleText, P.IconTitleFrac, color)
	local outline = Instance.new("UIStroke")
	outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	outline.Color = P.IconTileDark
	outline.Thickness = P.IconTitleStroke
	outline.Parent = text
end

-- key: GlimInfo key ("species:variant").
function ItemIcon.glim(holder: Frame, key: string)
	local tile = makeTile(holder, P.JournalUnknownBg)
	Ui.corner(tile)
	local speciesId, variantId = GlimInfo.split(key)
	GlimIcon.create(speciesId, variantId, tile, GlimIcon.JournalView)
end

-- Removes whatever a draw function put into holder (keeps holder itself and its layout objects).
function ItemIcon.clear(holder: Frame)
	for _, child in holder:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

return ItemIcon
