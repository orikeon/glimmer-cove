--!strict
-- All tuning numbers live here. Add a section per system.
local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local Data = script.Parent:WaitForChild("Data")
local Schedule = require(Data:WaitForChild("Schedule"))
local Glims = require(Data:WaitForChild("Glims"))
local Zones = require(Data:WaitForChild("Zones"))
local Upgrades = require(Data:WaitForChild("Upgrades"))
local Quests = require(Data:WaitForChild("Quests"))
local Tools = require(Data:WaitForChild("Tools"))
local Charms = require(Data:WaitForChild("Charms"))
local Mastery = require(Data:WaitForChild("Mastery"))
local Sets = require(Data:WaitForChild("Sets"))
local Cosmetics = require(Data:WaitForChild("Cosmetics"))
local Decor = require(Data:WaitForChild("Decor"))
local Store = require(Data:WaitForChild("Store"))
local Env = require(script.Parent:WaitForChild("Env"))
local Icons = require(Data:WaitForChild("Icons"))
local CoveUpgradeTracks = require(Data:WaitForChild("CoveUpgrades"))
local MarketDays = require(Data:WaitForChild("Market"))
local Promos = require(Data:WaitForChild("Promos"))

-- Tide Market (T121): Kind -> Id -> sorted weekday indexes (1 = Monday) the item is on sale.
local function marketLookup(): { [string]: { [string]: { number } } }
	local lookup: { [string]: { [string]: { number } } } = {}
	for day, refs in MarketDays do
		for _, ref in refs do
			local byId = lookup[ref.Kind]
			if byId == nil then
				byId = {}
				lookup[ref.Kind] = byId
			end
			local days = byId[ref.Id]
			if days == nil then
				days = {}
				byId[ref.Id] = days
			end
			if not table.find(days, day) then
				table.insert(days, day)
			end
		end
	end
	for _, byId in lookup do
		for _, days in byId do
			table.sort(days)
		end
	end
	return lookup
end

-- Decor anchor i unlocks at player level DECOR_LEVELS[i] (8 anchors per plot); also caps owned pieces per decor.
local DECOR_LEVELS: { number } = { 5, 5, 5, 5, 6, 8, 10, 12 }

-- Cove plot layout (GDD 3.6, 8); used by Config.Cove and by the Wonder spot check below (T114).
-- Local offsets are relative to the plot origin on the ground level (plot faces +Z).
-- Pad (T119): COVE_PAD_SIZE_X x COVE_PAD_SIZE_Z studs, NOT centred on the origin: its front edge stays at local
-- +COVE_PAD_FRONT (spawn / path side) and all extra depth goes to the back (room for the T120 annex and fence).
local COVE_PAD_SIZE_X = 50
local COVE_PAD_SIZE_Z = 56
local COVE_PAD_FRONT = 22
local COVE_PAD_MIN = Vector3.new(-COVE_PAD_SIZE_X / 2, 0, COVE_PAD_FRONT - COVE_PAD_SIZE_Z) -- local X -25, Z -34
local COVE_PAD_MAX = Vector3.new(COVE_PAD_SIZE_X / 2, 0, COVE_PAD_FRONT) -- local X 25, Z 22
local COVE_POOL_RADIUS = 10
local COVE_RIM_EXTRA = 3
local COVE_LOCAL = {
	Pool = Vector3.new(0, 0, -4), Clam = Vector3.new(14, 0, 12),
	Sign = Vector3.new(-14, 0, 18), Spawn = Vector3.new(0, 0, 16),
}
local COVE_ANCHORS: { Vector3 } = {
	Vector3.new(-17, 0, -17), Vector3.new(0, 0, -19), Vector3.new(17, 0, -17), Vector3.new(-19, 0, -3),
	Vector3.new(19, 0, -3), Vector3.new(-18, 0, 8), Vector3.new(-4, 0, 19), Vector3.new(6, 0, 19),
}
local COVE_CLAM = Vector3.new(5, 4, 5)
local COVE_SIGN_BOARD = Vector3.new(6, 2.4, 0.3)
-- Plot origins (T119 layout, see Config.Cove); listed here next to the T120 cove layout constants.
local COVE_CENTERS: { Vector3 } = {
	Vector3.new(-81, 6, -62), Vector3.new(-27, 6, -62), Vector3.new(27, 6, -62), Vector3.new(81, 6, -62),
	Vector3.new(-81, 6, -124), Vector3.new(-27, 6, -124), Vector3.new(27, 6, -124), Vector3.new(81, 6, -124),
}

-- Cove upgrades layout (T120), local plot coordinates like COVE_LOCAL (pad top = Y 0, plot faces +Z).
-- Fence: a ring COVE_FENCE_INSET inside the pad edge with an opening of +-COVE_FENCE_FRONT_GAP (X) on the front
-- (spawn / delivery path) and +-COVE_FENCE_BACK_GAP on the back. Runs are the six straight fence pieces
-- (centrelines); Corners = the 4 pad corners, GapPosts = the 4 opening ends, MidPosts = COVE_FENCE_SIDE_POSTS
-- evenly spaced extra posts on each long side run.
local COVE_FENCE_INSET = 0.6
local COVE_FENCE_FRONT_GAP = 11
local COVE_FENCE_BACK_GAP = 9
local COVE_FENCE_SIDE_POSTS = 2
-- Annex (T120): footprint centre / size (X, Z) inside the back strip behind the pool, between decor spots 1 and 3.
local COVE_ANNEX_CENTER = Vector3.new(0, 0, -28)
local COVE_ANNEX_SIZE = Vector3.new(14, 0, 10)
local COVE_BACK_STRIP = 12 -- studs of pad depth behind local Z PadMin.Z + COVE_BACK_STRIP (the T119 extra depth)
-- Worst-case BaseParts per plot and track (T120, colliders included); Pad = the path strip (the pad itself is
-- only recoloured), Clam = 2 (T125: the skin = the pearl-less skin mesh part, or one flattened primitive shell
-- while it has no MeshId, + one pearl ball; the default clam visual is only hidden, never restyled).
local COVE_UPGRADE_PART_CAPS: { [string]: number } = { fence = 24, pool = 16, annex = 30, pad = 1, clam = 2 }
-- Part budget (GDD 8) as fixed declared numbers, deliberately NOT derived from COVE_UPGRADE_PART_CAPS, so
-- MapAudit.coveUpgrades can verify the caps against it: base 1400, T82 kelp raise +205, T120 cove allowance +568,
-- T124 +8 (clam pearl ball), T125 +8 (clam skin shell part) = 584 (8 plots x 73).
local WORLD_PARTS_GDD = 1400
local WORLD_PARTS_KELP_RAISE = 205
local WORLD_PARTS_COVE_UPGRADES = 584

export type FenceRun = { A: Vector3, B: Vector3 }
export type FenceLayout = { Runs: { FenceRun }, Corners: { Vector3 }, GapPosts: { Vector3 }, MidPosts: { Vector3 } }

local function fenceLayout(): FenceLayout
	local minX, maxX = COVE_PAD_MIN.X + COVE_FENCE_INSET, COVE_PAD_MAX.X - COVE_FENCE_INSET
	local minZ, maxZ = COVE_PAD_MIN.Z + COVE_FENCE_INSET, COVE_PAD_MAX.Z - COVE_FENCE_INSET
	local backLeft, backRight = Vector3.new(minX, 0, minZ), Vector3.new(maxX, 0, minZ)
	local frontLeft, frontRight = Vector3.new(minX, 0, maxZ), Vector3.new(maxX, 0, maxZ)
	local frontGapL, frontGapR = Vector3.new(-COVE_FENCE_FRONT_GAP, 0, maxZ), Vector3.new(COVE_FENCE_FRONT_GAP, 0, maxZ)
	local backGapL, backGapR = Vector3.new(-COVE_FENCE_BACK_GAP, 0, minZ), Vector3.new(COVE_FENCE_BACK_GAP, 0, minZ)
	local sides: { FenceRun } = { { A = backLeft, B = frontLeft }, { A = backRight, B = frontRight } }
	local runs: { FenceRun } = {
		sides[1],
		sides[2],
		{ A = backLeft, B = backGapL },
		{ A = backGapR, B = backRight },
		{ A = frontLeft, B = frontGapL },
		{ A = frontGapR, B = frontRight },
	}
	local mids: { Vector3 } = {}
	for _, run in sides do
		for i = 1, COVE_FENCE_SIDE_POSTS do
			table.insert(mids, run.A:Lerp(run.B, i / (COVE_FENCE_SIDE_POSTS + 1)))
		end
	end
	return {
		Runs = runs,
		Corners = { backLeft, backRight, frontLeft, frontRight },
		GapPosts = { frontGapL, frontGapR, backGapL, backGapR },
		MidPosts = mids,
	}
end

-- Decor footprints (studs, square): every non-Wonder decor stays within DECOR_MAX_FOOTPRINT (Grand rows are
-- scaled up but capped there, T114); a Wonder within WONDER_FOOTPRINT.
local DECOR_MAX_FOOTPRINT = 6
local WONDER_FOOTPRINT = 9
-- Wonder spot check (T114): a spot fits a Wonder when, with the Wonder as a circle of radius WONDER_FOOTPRINT / 2
-- (+ Margin), it clears the pool rim, the clam / sign (half their diagonal), a SpawnRadius circle round the spawn
-- point and the decor footprint (half diagonal of DECOR_MAX_FOOTPRINT) on every other anchor, and its square
-- footprint (+ Margin) stays in the Wonder area: |x| and |z| + WONDER_FOOTPRINT / 2 + Margin <= AreaHalf.
-- NOTE (T119): AreaHalf is the pre-T119 44 x 44 pad (centred on the origin). The pad grew to COVE_PAD_MIN..MAX
-- (it still contains this square); deriving the check from the bigger pad would silently add Wonder spots
-- (a design change) and put Wonders in the margins T120 keeps for fences / annex, so the area stays as it was.
local WONDER_CLEARANCE = { Margin = 0.5, SpawnRadius = 4, AreaHalf = 22 }

local function halfDiagonal(x: number, z: number): number
	return math.sqrt(x * x + z * z) / 2
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

-- Anchor indexes (ascending) with room for a Wonder; derived from the layout above, never hand-listed.
local function wonderSpots(): { number }
	local reach = WONDER_FOOTPRINT / 2 + WONDER_CLEARANCE.Margin
	local rim = COVE_POOL_RADIUS + COVE_RIM_EXTRA / 2
	local neighbour = halfDiagonal(DECOR_MAX_FOOTPRINT, DECOR_MAX_FOOTPRINT)
	local obstacles: { { At: Vector3, Radius: number } } = {
		{ At = COVE_LOCAL.Pool, Radius = rim },
		{ At = COVE_LOCAL.Clam, Radius = halfDiagonal(COVE_CLAM.X, COVE_CLAM.Z) },
		{ At = COVE_LOCAL.Sign, Radius = halfDiagonal(COVE_SIGN_BOARD.X, COVE_SIGN_BOARD.Z) },
		{ At = COVE_LOCAL.Spawn, Radius = WONDER_CLEARANCE.SpawnRadius },
	}
	local spots: { number } = {}
	for i, anchor in COVE_ANCHORS do
		local area = WONDER_CLEARANCE.AreaHalf
		local fits = math.abs(anchor.X) + reach <= area and math.abs(anchor.Z) + reach <= area
		for _, o in obstacles do
			if not fits then
				break
			end
			if flatDistance(anchor, o.At) < reach + o.Radius then
				fits = false
				break
			end
		end
		for j, other in COVE_ANCHORS do
			if fits and j ~= i and flatDistance(anchor, other) < reach + neighbour then
				fits = false
			end
		end
		if fits then
			table.insert(spots, i)
		end
	end
	return spots
end

-- T164: Store rows with Id resolved for the current universe (Live -> Id, otherwise StagingId or 0). Studio follows
-- the universe of the opened place. New row tables; Data/Store is never mutated (Contents / Grants are shared,
-- read-only references).
local function resolveStoreRows(rows: { Store.Row }): { Store.Row }
	local out: { Store.Row } = {}
	for _, row in rows do
		local copy = table.clone(row)
		copy.Id = if Env.Universe == "Live" then row.Id else (row.StagingId or 0)
		table.insert(out, copy)
	end
	return out
end

local STORE = {
	Passes = resolveStoreRows(Store.Passes),
	Products = resolveStoreRows(Store.Products),
}

local Config = {
	-- T164: the Env module (Name 'Studio'/'Live'/'Staging'/'Unknown', Universe, IsStudio, IsLive, pick).
	Env = Env,
	Game = { DataStore = "GlimmerCove_v1" },

	Base = { BucketCap = 5, HoldTime = 0.9, WalkSpeed = 16, PoolSlots = 3, ClamCapMinutes = 60, BuddyXpMult = 1.1,
		WalkMin = 8, WalkMax = 40, HumanoidWait = 10, BucketCapMin = 1, DecorSlots = 0, PresetSlots = 0, PetSlots = 0 },

	Remote = { DefaultInterval = 0.2, MaxStringLen = 40, GetStateInterval = 0.5, GetStateRetry = 0.6 },

	Data = { Retries = 3, BackoffBase = 1, AutosaveInterval = 120, CloseWaitSeconds = 20 },

	Ui = {
		Font = Enum.Font.FredokaOne,
		Panel = hex("#17304A"), PanelTransparency = 0.15,
		Accent = hex("#FFD86B"), Good = hex("#6BEA8C"), Bad = hex("#FF5E6C"), Text = hex("#FFFFFF"),
		ToastDuration = 2.5, MaxToasts = 4,
		PopTime = 0.25, PopScale = 1.15,
		MaxTextSize = 48, MinTextSize = 8,
		CornerRadius = 8, StrokeThickness = 2,
	},

	Toasts = {
		DisplayOrder = 20, GapBelowBanner = 64,
		Size = Vector2.new(360, 40), SizeTouch = Vector2.new(420, 48),
		Spacing = 6, Slide = 16, TweenTime = 0.2, StripeWidth = 6, TextPad = 10,
		BannerSize = Vector2.new(520, 60), BannerMaxWidthFrac = 0.9,
		BannerDefaultDuration = 4, BannerMaxDuration = 30, BannerFade = 0.25, BannerTitleFrac = 0.55,
		MaxTextLen = 200,
	},

	Hud = {
		PillSize = Vector2.new(240, 56), PillTopOffset = 16, BannerGap = 12, CountTime = 0.4,
		BarSize = Vector2.new(420, 34), BarBottomOffset = 24,
		TankLabelInset = Vector2.new(8, 4), TankLabelZIndex = 2,
		TankLabelStrokeColor = hex("#10142A"), TankLabelStrokeThickness = 2,
		FullPulseTime = 0.5, FullPulseTransparency = 0.4,
		FillTweenTime = 0.15,
		ImmunityAbove = 44, ImmunityLabelHeight = 12,
		TideRefresh = 0.25,
		DisplayOrder = 5, PillPearlFrac = 0.62, PillPad = 12,
		TideBarHeight = 4, TideRowGap = 2,
		XpBarHeight = 8, XpBarGap = 2, XpColor = hex("#7FD3FF"),
		LevelChipSize = Vector2.new(72, 34), HomeChipSize = Vector2.new(84, 44), ChipGap = 8, ChipNarrowAbove = 48,
		HomeTick = 0.2,
		-- Phone tide card: the TEXT rows (Tide, Spring,
		-- Lighthouse) are TideTextScalePhone times taller, and the card height, vertical padding, bar height,
		-- row gap and corner follow that factor; the card WIDTH is TideWidthScalePhone times the original
		-- (Config.Responsive.GoalSizeTouch.X), capped so TideCardPillGap units stay free beside the centred pill.
		-- Lines that do not fit at that size switch to a shorter format ('Low 2:47', 'Spring 8:17'); truncation
		-- is only a safety net. Desktop = 1 / 1 (unchanged).
		TideTextScalePhone = 2.5, TideWidthScalePhone = 1, TideCardPillGap = 8,
	},

	Goal = { Position = UDim2.fromOffset(16, 72), Size = Vector2.new(300, 72), Pad = 8 },

	SideMenu = { X = 16, ButtonSize = Vector2.new(130, 48), Gap = 8, BadgeSize = 22, DisplayOrder = 6,
		PanelDisplayOrder = 7,
		TweenTime = 0.2, ClosedScale = 0.8,
		BadgeOffset = Vector2.new(-4, 4), BadgeZIndexBoost = 5,
		TitleHeight = 40,
		-- T57: the phone pull-out drawer lists the tabs in rows of DrawerColumns (UIGridLayout, SideOrder order
		-- row by row) inside its vertical ScrollingFrame; the strip widens to fit the columns.
		DrawerColumns = 2,
	},

	-- Shared panel helper (client/Lib/Panel) and the panels built on it. Sizes in UI units.
	Panel = { RowHeight = 56, RowHeightTouch = 72,
		TabHeight = 44, TabHeightTouch = 60, CloseSize = 48, Pad = 12, ButtonMin = Vector2.new(96, 48),
		SideOrder = { Journal = 1, Cove = 2, Gear = 3, Goals = 4, Friends = 5, Store = 6 }, -- side button order (GDD 12.4)
		-- T105 fill rule (every Panel.create): the frame fills the FREE area of its
		-- ScreenGui (UI units): gui size minus, on desktop, the side-menu column (Responsive.leftColumnRight() +
		-- FillGap) on the left so the side buttons stay clickable; nothing on the phone layout (the drawer closes on
		-- tab choice). Then FillMargin (FillMarginTouch on the phone layout) on every side; size = min(free, FillMax)
		-- per axis (caps ultrawide / 4K), centred in the free area; no aspect constraint. Recomputed on
		-- Responsive.onChanged and gui AbsoluteSize changes.
		FillMargin = 16, FillMarginTouch = 8, FillGap = 12, FillMax = Vector2.new(1500, 940),
		TabGap = 6, ListPadding = 6, ScrollBarThickness = 6, RowInset = 4, RowTextPad = 10,
		FriendsHeaderLines = 3, -- Friends panel: header text lines above the player list (gifts, splashes+bonus, hint)
		DarkText = hex("#17304A"), SubText = hex("#B8CCE0"), Disabled = hex("#6E7B88"),
		-- Cove panel, Upgrades tab: Buy button and level column are fixed widths on the right of each row;
		-- the name/line column takes the rest. UpgradeNameFrac = height share of the name inside that column.
		UpgradeNameFrac = 0.55, UpgradeLevelWidth = 96, BuyButtonWidth = 120,
		-- Cove panel, Pool tab (GDD 3.6): header (rate + clam line, hint line) over a SlotGrid of resident slots;
		-- pressing a slot opens the glim Inventory (T107).
		PoolHeaderHeight = 64, PoolHeaderLineFrac = 0.55, PoolHeaderSplit = 0.5,
		PoolRateDecimals = 1,
		-- Pool slot / inventory texts (%d = slot number).
		PoolSlotCaption = "Slot %d", PoolEmptyLabel = "Empty",
		PoolInvTitle = "Slot %d: choose a resident", PoolInvSort = "Sort: pearls/min", PoolInvEmpty = "No Glims caught yet",
		PoolHereText = "Here", PoolOtherSlotText = "Slot %d", PoolAssignText = "Assign to slot %d",
		PoolMoveText = "Move here", PoolRemoveText = "Remove from slot",
		-- Pool rate badge and inventory side-panel lines (%s = formatted number).
		PoolRateBadgeText = "%s/min", PoolCaughtText = "Caught x%s", PoolBondText = "Bond %s/%s",
		PoolInvRateText = "%s pearls/min",
		-- Pool tab 'Pets' row (T161): a title line (PetsTitleHeight px) over a SlotGrid of Config.Pets.MaxSlots pet
		-- slots under the pool slots. PetSlotCaptions[slot] (tostring(slot) past the list). Locked slots show the
		-- Lock glyph + PetLockedLabel and an Action strip (PetUnlockText) that opens the pet pass prompt. The pet
		-- Inventory reuses PoolInvSort / PoolInvEmpty / PoolHereText; its lines add the Config.Pets.BonusMult bonus.
		PetsTitleText = "Pets", PetsTitleHeight = 24,
		PetSlotCaptions = { "Left", "Right" },
		PetLockedLabel = "Locked", PetUnlockText = "Unlock", PetEmptyLabel = "Add pet", PetChangeText = "Change",
		PetInvTitle = "Choose a pet",
		PetInPoolText = "In pool", PetBadgeText = "Pet", -- badges: a pool resident / the other slot's pet
		PetMakeText = "Make pet", PetSendToPoolText = "Send to pool", PetRemoveText = "Remove",
		PetInvRateText = "As a pet: %s pearls/min", -- (pool rate x Config.Pets.BonusMult)
		PetInvTraitText = "As a pet: %s x%s", -- (trait line, Config.Pets.BonusMult)
		-- Journal panel, Glims tab (GDD 9): header line, zone section titles, grid cells (UI units), detail strip
		-- (two lines) at the bottom. Cell: icon area on top (JournalIconFrac of the height), then name and count lines.
		-- Viewport camera looks at the model from the front-right: yaw/pitch in degrees, distance in studs.
		JournalHeaderHeight = 32, JournalSectionHeight = 30, JournalDetailHeight = 64,
		JournalCell = Vector2.new(112, 128), JournalCellTouch = Vector2.new(150, 150), JournalCellGap = 6, JournalCellInset = 4,
		JournalIconFrac = 0.62, JournalNameFrac = 0.2,
		JournalDetailSplit = 0.5, -- detail strip: fraction of its height taken by line 1 (line 2 gets the rest)
		JournalCamDistance = 7, JournalCamYaw = 35, JournalCamPitch = 15,
		JournalGlimScale = 1, -- model scale passed to GlimBuilder.build for the viewport icon
		JournalUnknownBg = hex("#0B1622"), JournalSelectedStroke = 4,
		-- Journal panel, Sets tab (GDD 5.5): rows of JournalSetRowHeight with a top line (name on the left, reward text
		-- in the right JournalSetRewardFrac of the info column), a "Missing:" line and a progress bar (rest of the row);
		-- Claim button / Claimed label in a fixed JournalSetRightWidth column on the right.
		JournalSetRowHeight = 92, JournalSetNameFrac = 0.36, JournalSetMissingFrac = 0.3, JournalSetRewardFrac = 0.5,
		JournalSetRightWidth = 130,
		-- Journal panel, Mastery tab (GDD 5.4): one block per track: title line (name, rank on the right in
		-- JournalMasteryRankWidth), progress bar, "Next:" line, passive line. Fractions of the block height (inner).
		JournalMasteryHeight = 120, JournalMasteryTitleFrac = 0.28, JournalMasteryBarFrac = 0.24,
		JournalMasteryNextFrac = 0.24, JournalMasteryRankWidth = 140, JournalMasteryLockedBg = hex("#3A4652"),
		PercentScale = 100, -- multiplier from a fraction (0.01) to a displayed percent (1)
		-- Goals panel (GDD 6.1-6.3, 6.5, 9): quest rows put the text over a progress bar (GoalsTextFrac = text share
		-- of the row height) with a fixed claim/reward column on the right. Streak: title, a row of day chips (day
		-- label over reward text, GoalsChipLabelFrac), claim button row and a note. Footer countdown refreshed every
		-- GoalsTick seconds while the panel is open. Weekday rows: fixed day column, name over line.
		GoalsTextFrac = 0.5, GoalsRightWidth = 150, GoalsBarBack = hex("#0B1622"), GoalsBarFill = hex("#7FD3FF"),
		GoalsSectionHeight = 34, GoalsChipHeight = 72, GoalsChipGap = 4, GoalsChipLabelFrac = 0.4, GoalsChipStroke = 3,
		GoalsActionWidth = 200, GoalsNoteHeight = 26, GoalsFooterHeight = 30, GoalsTick = 1, GoalsDayColWidth = 64,
		GoalsNameFrac = 0.55, GoalsSecondsPerDay = 86400, GoalsSecondsPerHour = 3600,
		-- Goals panel, Season tab (GDD 6.4): header lines, track title row (title column + note), horizontally
		-- scrolling tier rows of SeasonCell cells. Cell: tier number (SeasonCellTierFrac of the height), reward text
		-- (SeasonCellTextFrac), state/claim area (the rest). Locked cells use SeasonLockedBg.
		SeasonCell = Vector2.new(120, 96), SeasonCellGap = 6, SeasonCellInset = 4, SeasonCellTierFrac = 0.2,
		SeasonCellTextFrac = 0.3, SeasonTrackTitleHeight = 30, SeasonTrackTitleWidth = 110, SeasonLockedBg = hex("#3A4652"),
		SeasonNoteHeight = 40,
		-- Gear panel (GDD 5.2, 5.3, 5.8, 9): Charms footer note; preset rows have a name over line column
		-- (UpgradeNameFrac) and up to two right-aligned GearSmallButtonWidth buttons (Save/Apply).
		-- GearConfirmWindow: seconds after a button press during which an equip/ownership change plays ui_confirm.
		GearNoteHeight = 30, GearSmallButtonWidth = 96, GearConfirmWindow = 3,
		-- Style tab (T111): Star Shells header line of GearHeaderHeight over a SlotGrid with one slot per style type;
		-- pressing a slot opens the Inventory of that type. Texts: %s = slot name / formatted number / source.
		GearHeaderHeight = 34, GearShellsHeader = "Star Shells: %s",
		-- LayoutOrder of the header and the slot grid inside the Style tab list.
		GearStyleHeaderOrder = 1, GearStyleGridOrder = 2,
		-- Inventory sort ranks (lower = earlier): owned, then buyable (by price), then reward-only.
		GearStyleRankOwned = 1, GearStyleRankBuyable = 2, GearStyleRankReward = 3,
		GearStyleNoneLabel = "None", GearStyleInvTitle = "Choose a %s", GearStyleInvEmpty = "Nothing of this type yet",
		GearUnequipText = "Unequip", GearOwnedText = "Owned", GearFromText = "From: %s",
		GearShellsBadge = "%s", GearShellsPriceText = "Price: %s Star Shells", GearShellsBuyText = "Buy %s Star Shells",
		-- Tools tab (T109): a SlotGrid of family slots; pressing one opens that family's tool Inventory.
		-- Texts: %s = family / ability name / formatted price, %d = level.
		GearToolCaption = "%s (%s)",GearToolEmptyLabel = "Empty",
		GearToolLockText = "Lv %d", GearToolLockedText = "Locked",
		GearToolInvTitle = "%s tools", GearToolInvEmpty = "No tools in this family",
		GearEquippedText = "Equipped", GearEquipText = "Equip", GearPriceBadge = "%s pearls",
		GearNeedsLevelText = "Needs level %d", GearPriceText = "Price: %s pearls",
		GearBuyText = "Buy %s pearls", GearLevelText = "Level %d",
		-- Charms tab (T110): a SlotGrid of charm slots; pressing an unlocked slot opens the charm Inventory.
		-- Texts: %d = slot number. Locked / empty texts reuse the GearTool* texts above.
		GearCharmCaption = "Slot %d", GearCharmInvTitle = "Slot %d: choose a charm",
		GearCharmInvEmpty = "No charms yet", GearCharmHereText = "Here", GearCharmSlotBadge = "Slot %d",
		GearCharmEquipText = "Equip in slot %d", GearCharmMoveText = "Move to slot %d", GearCharmRemoveText = "Remove",
		-- Cove panel, Decor tab (GDD 5.7, T108): a hint line of DecorHintHeight over a SlotGrid of decor spots;
		-- pressing a spot opens the decor Inventory. DecorLockedBg = locked slot background (SlotGrid).
		-- DecorConfirmWindow: seconds after a press during which a decor change plays ui_confirm.
		DecorHintHeight = 34, DecorLockedBg = hex("#3A4652"), DecorConfirmWindow = 3,
		-- Decor texts (%d = spot number / count / level, %s = formatted text).
		DecorHintText = "Tap a spot to place decor. Each piece is bought separately.",
		DecorLockedText = "Reach level %d to decorate your cove",
		DecorSlotCaption = "Spot %d", DecorEmptyLabel = "Empty",DecorSlotLockText = "Lv %d",
		DecorInvTitle = "Spot %d: choose decor", DecorInvEmpty = "No decor available yet",
		DecorFreeBadge = "x%d", DecorHereText = "Here",
		DecorPearlsBadge = "%s pearls", DecorShellsBadge = "%s shells", DecorFromText = "From: %s",
		DecorOwnedText = "Owned: %d (free %d)",
		DecorPricePearlsText = "Price: %s pearls", DecorPriceShellsText = "Price: %s Star Shells",
		DecorPlaceText = "Place here", DecorRemoveText = "Remove from spot",
		DecorBuyPearlsText = "Buy 1 for %s pearls", DecorBuyShellsText = "Buy 1 for %s Star Shells",
		DecorMaxText = "Max %d",
		-- T113: level-gated rows (locked look as in the Gear tool inventory) and the tier caption per row Tier.
		DecorNeedsLevelText = "Needs level %d", DecorLevelText = "Level %d",
		DecorTierText = { Starter = "Starter decor", Fine = "Fine decor", Grand = "Grand decor", Wonder = "Wonder decor" },
		-- T114: Wonder rows in a spot that cannot take one (dim, reason line; %s = list of roomy spots, %d = spot).
		DecorWonderRuleText = "One Wonder per cove", DecorWonderSpotText = "Too small for a Wonder (try spot %s)",
		DecorWonderTakenText = "Your Wonder stands in spot %d", DecorWonderBadge = "No room",
		DecorSpotSeparator = ", ",
		-- Friends panel (GDD 3.9, 3.10, 9): header of three FriendsHeaderLine lines (gifts | splashes, bonus, hint);
		-- player rows show name over "Lv n  Cove n" (UpgradeNameFrac) with Visit and Gift buttons of
		-- FriendsButtonWidth on the right; FriendsEmptyHeight = height of the "nobody here" message.
		FriendsHeaderLine = 30, FriendsButtonWidth = 110, FriendsEmptyHeight = 80,
		-- Store panel (GDD 13, 15): cards stack StoreLine-high text lines (name, price, contents, premium rewards)
		-- above a StoreButtonWidth button; status line and footer heights; the Watch button of the rewarded video row
		-- is StoreAdButtonWidth wide. Status refreshed every StoreTick seconds while open.
		StoreLine = 28, StoreButtonWidth = 180, StoreStatusHeight = 30, StoreFooterHeight = 30,
		StoreAdButtonWidth = 120, StoreTick = 1, StoreSecondsPerMinute = 60,
		-- T106 UI kit. ItemIcon (client/Lib/ItemIcon): glyph tile background = spec colour lerped towards IconTileDark
		-- by IconTileDarken; glyph takes IconGlyphFrac of the tile; IconStroke = tile outline. Ghost (empty slot) look:
		-- glyph TextTransparency IconGhostAlpha, tile IconGhostBg, thinner IconGhostStroke outline at IconGhostStrokeAlpha.
		IconTileDark = hex("#0B1622"), IconTileDarken = 0.55, IconGlyphFrac = 0.7, IconStroke = 2,
		IconGhostAlpha = 0.65, IconGhostBg = hex("#26323E"), IconGhostStroke = 1, IconGhostStrokeAlpha = 0.5,
		-- Swatches: Trail = bar of IconTrailBarFrac of the tile height with a gradient at IconTrailRotation degrees;
		-- Bubble = circle with an IconHighlight dot of IconBubbleHighlightFrac at IconBubbleHighlightPos (scale);
		-- Title = IconTitleText (IconTitleFrac of the tile) in the colour with an IconTitleStroke-thick IconTileDark outline.
		IconTrailRotation = 30, IconTrailBarFrac = 0.4, IconHighlight = hex("#FFFFFF"),
		IconBubbleHighlightFrac = 0.28, IconBubbleHighlightPos = Vector2.new(0.32, 0.3),
		IconTitleText = "Aa", IconTitleStroke = 2, IconTitleFrac = 0.6,
		IconRoundScale = 0.5, -- UICorner scale of round shapes (bubble, highlight dot, trail bar ends)
		-- SlotGrid (client/Lib/SlotGrid): square slot cells SlotCell (SlotCellTouch on the phone layout; the cell
		-- side is the larger axis, never under ButtonMin), SlotGap between cells. Inside a cell (SlotInset padding): caption on top (SlotCaptionFrac of the
		-- height), label at the bottom (SlotLabelFrac), icon in the middle; Action strip over the bottom of the icon
		-- area, SlotActionHeight(Touch) tall. Badge chip (top-right): SlotBadgeHeight tall, SlotBadgeTextSize text,
		-- SlotBadgePad side padding, background SlotBadgeBg, SlotZIndexBoost above the icon. Cell outline SlotStroke
		-- in SubText; highlighted cells JournalSelectedStroke in Accent. Locked cells: DecorLockedBg, Lock glyph in
		-- SlotLockGlyphFrac of the icon area, the lock text below it.
		SlotCell = Vector2.new(144, 144), SlotCellTouch = Vector2.new(168, 168), SlotGap = 10,
		SlotCaptionFrac = 0.16, SlotLabelFrac = 0.18, SlotInset = 6,
		SlotActionHeight = 30, SlotActionHeightTouch = 40,
		SlotBadgeHeight = 22, SlotBadgeTextSize = 14, SlotBadgePad = 6, SlotBadgeBg = hex("#0B1622"),
		SlotStroke = 1, SlotLockGlyphFrac = 0.6, SlotZIndexBoost = 2,
		-- Inventory window (client/Lib/Inventory): overlay over the whole panel (ZIndex InvZIndex, above every body)
		-- in InvDim at InvDimAlpha; header bar InvHeaderHeight (Back button InvBackWidth wide, sort text in the right
		-- InvSortFrac of the bar). Item grid cells InvCell (InvCellTouch on the phone layout), gap InvCellGap, widened
		-- so the columns fill the width; icon area InvIconFrac of the cell height; Dim cells get an InvDim shade at
		-- InvDimCellAlpha. Side panel width = clamp(InvSideFrac * overlay width, InvSideMin, InvSideMax); under
		-- InvStackBelow units of overlay width it moves under the grid and takes InvSideHeightFrac of the content
		-- height. Side panel: big icon up to InvSideIconFrac of its height (InvStackIconFrac of its width when
		-- stacked), name InvNameHeight, info lines InvLineHeight each, action buttons InvButtonHeight(Touch)
		-- (>= ButtonMin.Y), in an InvActionWidth column on the right when stacked.
		InvDim = hex("#0B1622"), InvDimAlpha = 0.05, InvZIndex = 20,
		InvCell = Vector2.new(104, 124), InvCellTouch = Vector2.new(124, 144), InvCellGap = 8, InvIconFrac = 0.72,
		InvDimCellAlpha = 0.45,
		InvSideFrac = 0.32, InvSideMin = 240, InvSideMax = 380, InvStackBelow = 560, InvSideHeightFrac = 0.42,
		InvHeaderHeight = 52, InvBackWidth = 110, InvSortFrac = 0.3,
		InvSideIconFrac = 0.38, InvStackIconFrac = 0.22, InvNameHeight = 34, InvLineHeight = 40,
		InvButtonHeight = 48, InvButtonHeightTouch = 60, InvActionWidth = 180,
		InvBackText = "< Back",
		-- Studio-only Dev/InventoryProbe: set this attribute to true on the LocalPlayer to open a test Inventory
		-- with InvProbeCount fake items in the InvProbePanel panel (inert in live servers).
		-- The probe refreshes its items every InvProbeTick seconds (badges change) to exercise the setItems diff;
		-- every InvProbeDimEvery-th item is Dim; InvProbeText = the probe's own labels (BadgePrefix + count = badge).
		InvProbeAttr = "DevInventoryProbe", InvProbeCount = 30, InvProbePanel = "Gear", InvProbeTick = 1,
		InvProbeDimEvery = 4,
		InvProbeText = { Title = "Inventory probe", Sort = "Sort: data order", Empty = "Nothing here",
			Good = "Equip", Plain = "Details", Disabled = "Locked", Close = "Close", BadgePrefix = "x" },
	},

	ToolButton = { Size = 120 },

	-- Ability button (GDD 3.7). DesktopSize/DesktopMargin in UI units; Refresh: seconds between state checks.
	-- CornerScale: UICorner scale (0.5 = round); ReadyColor/CooldownColor: background when usable / cooling down.
	AbilityButton = { DesktopSize = 84, DesktopMargin = 24, Refresh = 0.25, DisplayOrder = 6, CornerScale = 0.5,
		ReadyColor = hex("#FFD86B"), CooldownColor = hex("#7A8590"), DesktopPrefix = "[Q] ",
		-- Charge pips (T80), shown only when MaxCharges > 1, all Scale of the button: PipY = centre of the pip row
		-- from the button top (of its height); PipRowWidth = row width (of the button width); PipSize = pip
		-- diameter (of the button height); PipGap = gap between pips (of the button width). PipFullColor: a full
		-- charge; PipEmptyColor: an empty pip; PipFillColor: the inner fill of the charge that is recharging.
		PipY = 0.18, PipRowWidth = 0.5, PipSize = 0.12, PipGap = 0.04,
		PipFullColor = hex("#FFFFFF"), PipEmptyColor = hex("#3A4450"), PipFillColor = hex("#8CCBFF") },

	-- T162 touch "pick up nearest Glim" hold button, stacked directly above the Ability button slot (same size,
	-- corner and DisplayOrder as Config.AbilityButton; gap Config.Responsive.StackGapPx).
	PickupButton = {
		GuiName = "Pickup", -- ScreenGui name
		ButtonName = "PickupButton", -- button instance name (LayoutAudit / LayoutProbe lookups)
		Text = "Grab", -- button label
		Color = hex("#7FE0C8"), -- button background
		RingColor = hex("#FFFFFF"), -- hold progress ring colour (white)
		RingThickness = 6, -- hold progress ring thickness (UI units, inside the button edge)
		RingZIndexBoost = 1, -- ring container draws this many ZIndex levels above the button
		RingSeam = 0.001, -- width of the hard edge in the ring gradient (gradient fraction)
		ScanInterval = 0.1, -- seconds between nearest-prompt scans
		CancelSlack = 2, -- studs past the prompt MaxActivationDistance before a locked hold cancels
		Kinds = { Glim = true, Shell = true } :: { [string]: boolean }, -- node Kind attributes the button can hold
		Tag = "GlimNode", -- CollectionService tag of catch node anchors (server SpawnService)
		KindAttr = "Kind", -- anchor attribute holding the node kind
		RootName = "HumanoidRootPart", -- character part used as the distance origin for scan / cancel range
		RingName = "HoldRing", -- hold progress ring container instance name
		RingRightName = "Right", -- right ring half clip (0..0.5 of the turn) instance name
		RingLeftName = "Left", -- left ring half clip (0.5..1 of the turn) instance name
		RingCircleName = "Circle", -- stroked circle inside each ring half instance name
	},

	-- Responsive layout: all phone/tablet layout numbers live here (consumed by client/Lib/Responsive).
	-- Pixel values (Px) are real screen pixels; everything else is in UI units (before UIScale).
	Responsive = {
		RefViewport = Vector2.new(1280, 720),
		MinScale = 0.6, MaxScaleTouch = 1.2, MaxScaleDesktop = 1,
		ThumbSidePx = 160, -- horizontal width kept free at each bottom corner (thumbstick / jump) on touch
		JumpZonePx = 130, -- height of the jump-button zone incl. margin (bottom-right)
		StackGapPx = 10, -- gap between the tool button and the HUD stack above the controls
		ToolEdgePx = 24, -- tool button margin from the screen edge / bottom on touch
		ToolThumbMaxPx = 76, -- comfortable thumb size cap for the tool button (px)
		HintMinTextSize = 14,
		HintSizeTouch = Vector2.new(380, 48),
		-- Touch top stack (UI units): pill and goal card
		PillSizeTouch = Vector2.new(170, 40), PillTopTouch = 4, BannerGapTouch = 6,
		GoalSizeTouch = Vector2.new(240, 58), GoalXTouch = 12,
		AuditEnabled = true, AuditTag = "LayoutBlock", AuditDelay = 0.5,
		-- T162: tagged objects with this attribute = true are audited on the phone layout even while hidden
		-- (a reserved slot, e.g. the pickup button above the Ability button).
		AuditForceAttr = "AuditWhenHidden",
		OverlapTolerancePx = 2, -- px of intersection ignored per axis by the layout audit
		SideButtonMaxUnits = Vector2.new(180, 90), -- UISizeConstraint cap for side-menu buttons (UI units)
		SideButtonMinUnits = Vector2.new(80, 32), -- UISizeConstraint floor for side-menu buttons (UI units)
		HintMaxDesktop = Vector2.new(520, 56), -- UISizeConstraint cap for the bottom hint bars on desktop (stops before the side column)
		-- T55 phone layout. A device with TouchEnabled whose shortest viewport side (UI points) is at most
		-- PhoneLayoutMaxShortPx uses the touch/phone layout, mouse or not (Studio emulator == real phone).
		-- Desktop windows without touch always keep the desktop layout.
		PhoneLayoutMaxShortPx = 1024,
		ThumbZoneHeightPx = 160, -- height of the bottom-left thumbstick zone (px, width ThumbSidePx), above the safe bottom
		BarWidthTouch = 340, -- bucket/XP bar width on the touch layout (UI units) so chips fit beside it between the corners
		-- T56: on the phone layout the side-tab buttons, drawer handle (sizes, gaps, padding, corners, text) and the
		-- Level / Home chips (size, gap, corner) are multiplied by PhoneButtonScale. The bar then narrows to keep the
		-- larger chips beside it between the thumbstick and jump corners (667x375: ~324), never below BarMinWidthTouch
		-- (below that the stack goes "narrow" as before).
		PhoneButtonScale = 1.2, BarMinWidthTouch = 280,
		GoalTopTouch = 4, -- top of the tide card on the touch layout (UI units, top-left, beside the centred pill)
		-- Pull-out side-tab drawer (touch layout). UI units unless Px. HandleGap: gap under the tide card;
		-- TrailPad: padding between the strip edge and the buttons (must be >= badge overhang + stroke = 9);
		-- TextSize: fixed tab text size (not scaled); TweenTime: slide time in seconds.
		-- HandleSize: 60x74 units is about 36x44 px on a phone (UIScale 0.6), a comfortable thumb target.
		Drawer = {
			HandleSize = Vector2.new(60, 74), HandleGap = 8, HandleTextSize = 30,
			ArrowClosed = ">", ArrowOpen = "<",
			ButtonSize = Vector2.new(150, 52), ButtonGap = 6, TrailPad = 10, TextSize = 24,
			TweenTime = 0.18, SummaryBadgeOffset = Vector2.new(-4, 4),
		},
		-- Studio-only Dev/LayoutProbe: cycles fake viewports (UI points) and prints LayoutAudit results.
		-- Insets: device safe area in px; TopbarPx: Roblox top-left button area width and top bar height on
		-- touch. Settle: seconds to wait after each change before auditing.
		-- T164: per environment via Env.pick (the probe itself only runs in Studio anyway).
		Probe = Env.pick({ Live = false, Staging = false, Studio = false }),
		ProbeStartDelay = 5, ProbeSettle = 1,
		ProbeTopbarPx = Vector2.new(140, 58),
		ProbeSizes = {
			{ Name = "iPhone 11", Size = Vector2.new(896, 414), Touch = true,
				Insets = { left = 48, top = 0, right = 48, bottom = 21 } },
			{ Name = "iPhone SE", Size = Vector2.new(667, 375), Touch = true,
				Insets = { left = 0, top = 0, right = 0, bottom = 0 } },
			{ Name = "Android 20:9", Size = Vector2.new(915, 412), Touch = true,
				Insets = { left = 32, top = 0, right = 0, bottom = 0 } },
			{ Name = "Desktop 720p", Size = Vector2.new(1280, 720), Touch = false,
				Insets = { left = 0, top = 0, right = 0, bottom = 0 } },
			{ Name = "Desktop 1080p", Size = Vector2.new(1920, 1080), Touch = false,
				Insets = { left = 0, top = 0, right = 0, bottom = 0 } },
		} :: { { Name: string, Size: Vector2, Touch: boolean,
			Insets: { left: number, top: number, right: number, bottom: number } } },
	},

	Sound = {
		SfxVolume = 0.6, SfxFallbackLifetime = 5, SfxLifetimePad = 0.5,
		PitchMin = 0.95, PitchMax = 1.05, RollOffMin = 12, RollOffMax = 140,
		LoopFadeIn = 1.2, -- seconds a looping sound takes to fade from silence to its volume
		LoadTimeout = 5, -- seconds to wait for an AudioPlayer asset before giving up (silence)
		MinPlaybackSpeed = 0.1, -- floor used when computing a one-shot's lifetime from its length
		AnchorSize = 0.2, -- studs; invisible part that carries a position-only AudioEmitter
		AttenuationPoints = 6, -- points in an AudioEmitter's inverse-tapered distance curve
		-- Mix (all sounds go through AudioPlayer -> AudioChannelMixer(Mono) -> AudioFader -> output/emitter).
		Master = 1, -- global multiplier applied to every sound
		TargetLevel = 0.08, -- common RMS target (linear 0..1) used by Dev/SoundCalibrate to compute Gain
		GainMin = 0.1, GainMax = 2, -- clamp for calibrated gains (AudioFader.Volume)
		-- Non-exempt sounds play at Master * Gain[name] (1 when missing) * caller volume (1 when omitted).
		-- These values are the hand-set per-sound levels from before the mono mix, not measurements. Replace
		-- the table with the one Dev/SoundCalibrate prints (Calibrate = true, Play in Studio), then confirm by ear.
		Gain = {
			catch_pop = 1.14, -- rms 0.0701
			rare_reveal = 2.00, -- rms 0.0256
			deliver_chime = 0.75, -- rms 0.1068
			pearl_collect = 0.77, -- rms 0.1036
			level_up = 0.56, -- rms 0.1435
			quest_claim = 1.52, -- rms 0.0525
			tide_bell = 2.00, -- rms 0.0353
			event_fanfare = 1.00, -- rms 0.0798
			ability_whoosh = 1.49, -- rms 0.0536
			ui_click = 2.00, -- rms 0.0064
			ui_panel_open = 1.24, -- rms 0.0646
			ui_confirm = 2.00, -- rms 0.0240
			ui_error = 1.91, -- rms 0.0419
		} :: { [string]: number },
		-- Exempt sounds are not levelled: they keep their own volume (Volumes, caller value or SfxVolume) * Master.
		Exempt = { "lure_chime", "ambience_shore", "ambience_night", "ambience_underwater" } :: { string },
		Volumes = { lure_chime = 0.45 } :: { [string]: number }, -- own volumes of exempt sounds (ambience: Config.Ambience)
		-- Player volume sliders (Settings > Volume, SoundLib.setMasterVolume / setAmbienceVolume): sounds whose name
		-- starts with AmbientPrefix also follow the Ambience slider. DefaultPlayerVolume: both sliders before the
		-- saved values arrive (0..1).
		AmbientPrefix = "ambience_",
		DefaultPlayerVolume = 1,
		-- One-shot sound names measured by Dev/SoundCalibrate (Exempt names are skipped).
		OneShots = {
			"catch_pop", "rare_reveal", "deliver_chime", "pearl_collect", "level_up", "quest_claim", "tide_bell",
			"event_fanfare", "lure_chime", "ability_whoosh", "ui_click", "ui_panel_open", "ui_confirm", "ui_error",
		} :: { string },
		-- Studio-only calibration (src/client/Dev/SoundCalibrate.client.luau); also enabled by the
		-- Workspace attribute "SoundCalibrate" = true. Off by default (T54): when on it plays every one-shot
		-- (pearl_collect included) a few seconds after join, which was the pearl_collect heard on entering the game.
		-- Gain above is already calibrated; set the Workspace attribute to re-measure.
		Calibrate = false,
		CalibrateStartDelay = 3, -- seconds after join before measuring starts
		CalibrateMaxSeconds = 8, -- longest measured playback per sound
		CalibrateFloor = 0.001, -- RMS samples below this (silent head/tail) are ignored
		CalibrateGap = 0.2, -- seconds between measured sounds
		CalibrateMonitorVolume = 0, -- AudioFader.Volume to the speakers while measuring; 0 = the player hears nothing
	},

	-- Ambience beds (GDD 11): one loop audible at a time, cross-faded; zone name toasts.
	Ambience = {
		FadeTime = 1.5, Refresh = 0.5, ZoneToastCooldown = 20,
		Volumes = { ambience_shore = 0.12, ambience_night = 0.1, ambience_underwater = 0.15 } :: { [string]: number },
	},

	-- Settings (T54): round gear button in the top-right HUD corner (UI units, scaled by Responsive) that opens the
	-- Settings panel (Lib/Panel). Tabs: panel tab list (add names here for more tabs); VolumeTab: the tab with the
	-- two sliders. Gear: drawn from Frames: GearTeeth teeth (an even count; bars through the centre), tooth bar
	-- width/length and body/hole diameters as fractions of the button. Slider rows: name + percent line
	-- (SliderLineFrac of the inner row height) over [-] track [+]; Step: one -/+ press (0..1).
	-- SendThrottle: client seconds between two SetVolume sends while dragging (trailing send on release);
	-- RateInterval: server min seconds between accepted SetVolume calls (must stay below SendThrottle);
	-- SaveStep: saved values are rounded to this step. Default: profile value for both sliders (0..1).
	Settings = {
		Title = "Settings", Tabs = { "Volume" } :: { string }, VolumeTab = "Volume",
		MasterLabel = "Sound", AmbienceLabel = "Ambience", PercentSuffix = "%",
		ButtonSize = 48, ButtonSizeTouch = 64, ButtonMargin = 16, ButtonMarginTouch = 12,
		ButtonTop = 16, ButtonTopTouch = 4, CornerScale = 0.5,
		GearTeeth = 8, ToothWidthFrac = 0.2, ToothLengthFrac = 0.8, BodyFrac = 0.58, HoleFrac = 0.24,
		SliderRowHeight = 104, SliderRowHeightTouch = 132, SliderLineFrac = 0.4, SliderGap = 8,
		TrackHeight = 12, KnobSize = 28,
		Step = 0.1, SendThrottle = 0.5, RateInterval = 0.25, SaveStep = 0.01, Default = 1,
		TrackColor = hex("#0B1622"),
	},

	-- World cost tuning. NOTE: StreamingEnabled/TargetRadius/MinRadius live only in default.project.json
	-- (Workspace properties are not script-writable), so they are deliberately not duplicated here.
	Perf = {
		ShadowMaxExtent = 12, -- decor whose largest side is at or below this (studs) casts no shadow
		-- Server warns when World + Nodes BaseParts exceed MaxWorldParts (GDD 8 part budget): the base 1400, +205 for
		-- the denser kelp zones, + a declared cove upgrade allowance of 584 (8 plots x 73, see WORLD_PARTS_* at the
		-- top of this file). The allowance is a fixed number, not summed from CoveUpgrades.PartCaps:
		-- MapAudit.coveUpgrades flags it when the caps x plots outgrow it.
		BaseWorldParts = WORLD_PARTS_GDD + WORLD_PARTS_KELP_RAISE,
		CoveUpgradeParts = WORLD_PARTS_COVE_UPGRADES,
		MaxWorldParts = WORLD_PARTS_GDD + WORLD_PARTS_KELP_RAISE + WORLD_PARTS_COVE_UPGRADES,
		BudgetCheckDelay = 15, -- seconds after WorldService.start before the part budget is counted
		BudgetRecheckDebounce = 10, -- seconds: node spawns after the first count trigger at most one recount per window
		-- T126: Workspace streaming lives in default.project.json (StreamingTargetRadius 512, StreamingMinRadius 160,
		-- StreamOutBehavior Opportunistic); documented here only, not read by code. Walkable pieces of every zone and
		-- the hub sit in a child Model of this name with ModelStreamingMode Persistent (the map silhouette never
		-- streams out); decor (kelp, rocks, coral, mesas, hub props) and nodes stream with the radius.
		GroundModelName = "Ground",
	},

	Loading = {
		MaxSeconds = 20, MinVisibleSeconds = 1.5, FadeTime = 0.5,
		-- Read before Config replicates (Loading.client mirrors them): ConfigWait bounds the Shared/Config waits,
		-- DisplayOrder of the LoadingScreen gui.
		ConfigWait = 5, DisplayOrder = 1000000,
		-- Progress shares (sum to 1): string preload, SpawnReady, stream around spawn, near-instance preload, HUD.
		PreloadShare = 0.3, SpawnShare = 0.15, StreamShare = 0.2, NearShare = 0.25, HudShare = 0.1,
		PreloadPendingFactor = 0.5, BarCap = 0.97, BarEaseSpeed = 8,
		Poll = 0.1, FinishHold = 0.15, FadeTail = 0.05, SharedWait = 10, AssetsWait = 5,
		-- T129: after SpawnReady the screen streams the world around the character and preloads nearby meshes.
		-- StreamMaxSeconds caps those steps together (from SpawnReady); StreamTimeout goes to RequestStreamAroundAsync;
		-- NearRadius: studs around the character whose parts are preloaded; HubReadyAttr: Workspace attribute
		-- WorldService sets after hub decoration; HubReadyWait: max seconds to wait for it. WorldRootName mirrors
		-- the server Geometry root folder (Workspace.World).
		-- T130: HubDecorTag: CollectionService tag on every hub palm / lantern post / rock Model (ModelStreamingMode
		-- Atomic); the screen waits until a tagged model's pivot is within PropMatchRadius studs (horizontal) of each
		-- Config.World Palms/Lanterns/Rocks position inside NearRadius of the character.
		-- HubReadyWait stays <= StreamMaxSeconds so the hub wait fits inside the stream cap.
		StreamMaxSeconds = 14, StreamTimeout = 8, NearRadius = 160,
		HubReadyAttr = "HubDecorReady", HubReadyWait = 14, WorldRootName = "World",
		HubDecorTag = "HubDecor", PropMatchRadius = 6,
		NearPropsFrac = 0.5, -- part of NearShare filled by the hub props arriving; the rest by preload + queue drain
		StreamRequestFrac = 0.5, -- part of StreamShare shown once the first stream request returned
		-- T131: CoverTransparency: Background frame transparency (visually solid, but not a fully opaque cover, so the
		-- engine keeps drawing the 3D scene behind it). WarmupSeconds: extra time the screen stays after every wait
		-- is done, so meshes/textures near the spawn get their first draw (GPU upload, LOD) before the fade; counts
		-- against MaxSeconds and is skipped once that cap is reached.
		CoverTransparency = 0.03, WarmupSeconds = 1.5,
		-- T132 load probe (diagnostics only): '[LoadProbe] t=+X.XXs' Output log of hub props (HubDecorTag models, their
		-- MeshPart asset fetch status and property changes) around the loading screen. ProbeStopAfter: seconds after the
		-- screen is hidden before the probe prints its summary and disconnects. ProbeMarkKey: key that prints a MARK
		-- line. ProbeKinds: lowercase name fragments that classify a model for the summary. Set Probe false when done.
		-- T164: per environment via Env.pick; e.g. set Staging = true to run the probe in the staging experience only.
		Probe = Env.pick({ Live = false, Staging = false, Studio = false }),
		ProbeStopAfter = 20, ProbeMarkKey = Enum.KeyCode.Equals,
		ProbeKinds = { "palm", "lantern", "rock" },
		Background = hex("#17304A"), Accent = hex("#FFD86B"), Text = hex("#FFFFFF"), BarBack = hex("#0E2033"),
	},

	-- World geometry helpers (server/World/Geometry). RampThickness: studs of a tilted ramp slab.
	-- Props: sizes (studs, before `scale`) of the decorative props in server/World/Props
	-- (mesh target sizes and primitive fallbacks from assets.json). LeafDroop is degrees.
	-- Hub layout (GDD 8): bounds are X/Z extents, Top/Bottom are Y. Skirt: cliff slabs around the island
	-- (TopInset = studs below Island.Top). SpawnSize: SpawnLocation size. FlatsRockScale: Flats decorator rock scale range.
	-- Lighthouse: Base = rock cylinder, Tiers = primitive fallback tower (diameters bottom to top, each TierHeight),
	-- Lamp = Neon ball LampSize above the base top at LampHeight.
	-- PlateauTiltDeg: degrees every zone floor slab descends towards its seaward side (1-2, GDD 3.1 tide sweep);
	-- a slab may override it with TiltDeg in Data/Zones. SeamEpsilon: studs under which two seam heights count
	-- as equal (ramp ends snapping onto slab tops, flat vs twisted ramp ends).
	World = {
		RampThickness = 2,
		PlateauTiltDeg = 1.5,
		SeamEpsilon = 0.001,
		-- Intended Seaward of every Slab per zone Id (T76 ridge rule, Data/Zones header): every slab descends away
		-- from the Z -60 ridge, so the north row descends -Z; zones not listed descend "+Z". MapAudit.tilt checks
		-- each slab against it and reports a Valley where slabs of different Seaward meet below a high edge.
		SeawardByZone = { mangrove_maze = "-Z", sunset_reef = "-Z" } :: { [string]: string },
		-- Studs a fill block stays inside a twisted piece's footprint and under its lowest corner, so no two
		-- visible faces are coplanar (T62).
		FillInset = 0.05,
		-- Twisted ramps / quads (T68): a vertical-sided base of strip wedges + columns stays inside the footprint,
		-- under a thin skin of two exact triangles. Strips are added (up to RampStripMax) until the surface is at
		-- most RampMaxGap studs above the base; the skin is that gap + RampSkin thick, but never reaches below the
		-- sea floor's underside.
		RampSkin = 0.5,
		RampMaxGap = 1,
		RampStripMax = 32,
		-- Smooth twisted ramps (T74): largest angle (degrees) between the normals of two neighbouring skin facets
		-- of a twisted Ramp; strips are capped by RampStripMax.
		FacetMaxDeg = 2,
		-- Hip corners (T69): a seabed corner quad with one high corner and three on the sea floor is built from
		-- strips whose base stays at most HipMaxGap studs under the surface; the skin (gap + RampSkin) then stays
		-- inside the sea floor's thickness at the low corners.
		HipMaxGap = 1.4,
		-- Studs a sunken pad / plaza top sits above the ground it is flush with (T68), just over Audit.ZFightGap
		-- so the two faces do not z-fight.
		SurfaceLift = 0.05,
		-- NOTE (T69): GDD 8 gives the sea floor Z -190..300. The north zone edges (Z -186) had only a 4 stud strip
		-- of sea floor, too short for a walkable ramp down from 4.25 to -10, so MinZ moved to -226: the seabed
		-- ramps there run 30 studs (as long as the east / west ones) and leave a 10 stud walkable band.
		SeaFloor = { MinX = -360, MaxX = 360, MinZ = -226, MaxZ = 300, Top = -10, Thickness = 2 },
		Island = { MinX = -110, MaxX = 110, MinZ = -160, MaxZ = 50, Top = 6, Bottom = -10 },
		-- TopInset keeps the skirt top clearly under the sand aprons (0.46 below Island.Top one stud out; T63).
		Skirt = { Thickness = 1, TopInset = 1 },
		-- CollectionService tag of every walkable world part (sea floor, island, skirts, zone pieces; T62, T67).
		PieceTag = "MapPiece",
		-- CollectionService tag of collidable decor whose flat top is a valid node surface (Terraces mesas without
		-- coral, T86); SpawnService onDecor ignores it like PieceTag.
		SpawnSurfaceTag = "SpawnSurface",
		-- Attribute ZoneBuilder sets true on Workspace.World once every zone's pieces AND decorators are built (T71).
		BuiltAttribute = "ZonesBuilt",
		-- The ONLY rectangles where the bare sea floor may show and where a platform edge may drop to it
		-- (open water). Anywhere else an edge that drops to bare sea floor is an exposed side (MapAudit).
		-- Walk = true: the rect is a walkable zone floor (the Shell Flats shelf), so an edge dropping onto it
		-- is a step, not an open-water cliff.
		SeaFloorOpen = {
			{ Id = "shelf", MinX = -120, MaxX = 120, MinZ = 220, MaxZ = 290, Walk = true },
			{ Id = "south", MinX = -360, MaxX = 360, MinZ = 290, MaxZ = 300 },
			{ Id = "southwest", MinX = -360, MaxX = -120, MinZ = 112, MaxZ = 290 },
			{ Id = "west", MinX = -360, MaxX = -320, MinZ = -190, MaxZ = 112 },
			{ Id = "east", MinX = 320, MaxX = 360, MinZ = -190, MaxZ = 290 },
			{ Id = "north", MinX = -360, MaxX = 360, MinZ = -226, MaxZ = -186 },
		} :: { { Id: string, MinX: number, MaxX: number, MinZ: number, MaxZ: number, Walk: boolean? } },
		-- Map audit (server/World/MapAudit), printed once at server start in Studio only.
		Audit = {
			Enabled = true,
			Sample = 1, -- studs between samples along an edge
			Probe = 0.1, -- studs a sample is moved inside / outside the edge
			MaxStep = 0.5, -- largest height difference (studs) a Humanoid may meet without a ramp
			Grid = 2, -- studs between coverage grid points
			GridOffset = 0.37, -- studs the coverage grid is offset from the sea floor's min corner
			MaxLines = 40, -- cap of printed findings (MapAudit and MapProbe each)
			CreaseMinWidth = 20, -- Ramps at least this wide (studs) must be smooth (MapAudit.creases, T74)
			-- Tide sweep (MapAudit.sweep, T77): seconds between level samples of one phase, seconds of the window
			-- the waterline speed is measured over, and the largest allowed peak waterline speed (studs/s) across
			-- a zone area for normal and Spring phases (WalkSpeed is 16).
			TideStep = 0.5,
			TideWindow = 2,
			TideMaxSpeed = 15,
			TideSpringMaxSpeed = 17,
			-- Ray probe over the BUILT world (server/Dev/MapProbe, T67), Studio only.
			ProbeEnabled = true, -- run the ray probe at all
			ProbeDelay = 3, -- seconds after Workspace.World exists before the probe starts
			ProbeGrid = 4, -- studs between downward surface rays (grid starts at GridOffset)
			RayTop = 60, -- Y every downward surface ray starts at
			RayLength = 120, -- studs a downward surface ray travels
			Tolerance = 0.3, -- studs a hit may differ from the designed height (also the min drop that gets void rays)
			EdgeSkip = 0.5, -- a surface sample also passes when it matches the design this far away along +-X / +-Z
			VoidStart = 1, -- studs outside an edge where a horizontal void ray starts
			VoidDepth = 1, -- studs behind the edge plane within which a wall must be hit
			VoidStep = 1, -- vertical spacing (studs) of the void rays under one edge sample
			ZFightGap = 0.02, -- two faces closer than this (studs) with parallel normals count as z-fighting
			ZFightDot = 0.999, -- minimum dot product of the two normals for z-fighting
			YieldEvery = 2000, -- rays between task.wait() calls
		},
		Plaza = { MinX = -60, MaxX = 60, MinZ = -20, MaxZ = 50, Thickness = 0.4 },
		WallHeight = 122,
		WallThickness = 4,
		Spawn = Vector3.new(0, 6.5, 30),
		SpawnSize = Vector3.new(12, 1, 12),
		FlatsRockScale = { Min = 0.5, Max = 1.1 },
		-- Kelp decorator rock scale range (rocks inside the zone's first area).
		KelpRockScale = { Min = 0.5, Max = 1 },
		-- Kelp thicket / maze layout (T82, shared/KelpLayout; DECISIONS 2026-11-14). Counts per zone live in
		-- Data/Zones Params (Stalks, Hedges, HedgeLength, Clumps, ClumpSize, ShapeWeights, Color / Color2).
		Kelp = {
			Scale = { Min = 0.85, Max = 1.25 }, -- uniform base scale of the 4 x 7.44 x 3.11 kelp_stalk mesh
			-- Proportion multipliers on the mesh's X, Y, Z (height = 7.44 * Scale * Y):
			-- Tall 11.1-16.3, Standard 7.0-10.2, Bushy 4.4-6.5, Sprig 3.8-5.6 studs (player is ~5).
			Shapes = {
				Tall = Vector3.new(0.9, 1.75, 0.9),
				Standard = Vector3.new(1, 1.1, 1),
				Bushy = Vector3.new(1.35, 0.7, 1.35),
				Sprig = Vector3.new(0.6, 0.6, 0.6),
			} :: { [string]: Vector3 },
			-- Default shape pick weights (a zone may override with Params.ShapeWeights).
			ShapeWeights = { Tall = 0.3, Standard = 0.35, Bushy = 0.25, Sprig = 0.1 } :: { [string]: number },
			LeanMaxDeg = 9, -- largest lean (degrees) about the stalk's foot
			SinkDepth = 0.35, -- studs (times Scale) the base is pushed into the floor so the leaning foot never floats
			EdgeInset = 3, -- studs stalks stay inside the zone's first area
			MinGap = 1.6, -- smallest horizontal distance (studs) between two stalk centres
			PlaceAttempts = 6, -- retries of a candidate closer than MinGap before it is dropped
			ClumpRadius = 7, -- studs: clump stalks lie uniformly in a disc of this radius
			HedgeStep = 3.2, -- studs between neighbouring stalks of a hedge (maze wall) random walk
			HedgeTurn = math.rad(28), -- largest heading change (radians) per hedge step
			TintShare = 0.25, -- share of stalks built untextured in a palette colour
			TintJitter = 0.12, -- largest lerp of a tint towards white (+) or black (-)
			Palette = { hex("#3FA66B"), hex("#2B7A55") } :: { Color3 }, -- tint / block fallback colours (Params.Color / Color2 override)
			DetailShare = 0.45, -- share of non-hedge stalks hidden on low graphics (tagged KelpDetailTag)
			MinQuality = 4, -- Detail stalks are hidden on the client below this graphics level (1..10)
			CastShadow = false, -- no kelp casts shadows (hundreds of tall thin casters)
			RockSeedOffset = 1000, -- rocks use Random.new(Params.Seed + RockSeedOffset), separate from the stalk layout
			-- Glims in Kelp-archetype zones spawn next to a non-Detail stalk: with probability Chance, up to Attempts
			-- candidates at MinDist..MaxDist * stalk.Scale * max(SizeMult.X, SizeMult.Z) studs from its centre.
			Hide = { Enabled = true, Chance = 0.85, MinDist = 1.5, MaxDist = 4.5, Attempts = 8 },
		},
		-- CollectionService tag of low-graphics detail kelp stalks (client KelpDetail hides them below MinQuality).
		KelpDetailTag = "KelpDetail",
		-- Terraces decorator: coral cluster scale on mesa tops; coral goes on mesas where
		-- (ix + TerracesCoralRowStride * iz) % TerracesCoralEvery == 0.
		TerracesCoralScale = 0.7,
		TerracesCoralEvery = 3,
		TerracesCoralRowStride = 2,
		Lighthouse = {
			Position = Vector3.new(-84, 6, 20),
			Size = Vector3.new(24, 42, 24),
			LampHeight = 40.5, MeshLampFraction = 0.78,
			BaseHeight = 3, BaseDiameter = 30,
			TierHeight = 10, Tiers = { 14, 12.5, 11, 9.5 },
			LampSize = 6, LightRange = 60, LightBrightness = 1.5,
		},
		-- The last two palms and the last two rocks sit at Z -32 to stay clear of the front-row pads (edge Z -40,
		-- Cove.PadClearance); MapAudit.pads checks every prop.
		Palms = {
			Vector3.new(-56, 6, -16), Vector3.new(56, 6, -16), Vector3.new(-100, 6, 40),
			Vector3.new(100, 6, 40), Vector3.new(-100, 6, -32), Vector3.new(100, 6, -32),
		} :: { Vector3 },
		Lanterns = {
			Vector3.new(-30, 6, 46), Vector3.new(30, 6, 46), Vector3.new(-58, 6, 10),
			Vector3.new(58, 6, 10), Vector3.new(-12, 6, -20), Vector3.new(12, 6, -20),
		} :: { Vector3 },
		Rocks = {
			Vector3.new(-96, 6, 6), Vector3.new(-74, 6, 34), Vector3.new(96, 6, 10),
			Vector3.new(88, 6, -30), Vector3.new(-40, 6, -32), Vector3.new(40, 6, -32),
		} :: { Vector3 },
		Props = {
			Rock = { Size = Vector3.new(7, 4, 6) },
			-- Invisible cylinder colliders (T100, T101). Collider specs below: Offset (X, Z), Diameter and Height are in
			-- NATIVE mesh units (studs = native * fitted scale k), relative to the mesh bounding-box centre, because
			-- MeshFactory pivots a mesh model on its bounding-box centre, not on the post / trunk. Height is above
			-- the base; Sink is studs below the base (not scaled by k) so no gap shows on uneven ground.
			-- Debug view (T102, Studio only): every collider is tagged ColliderTag; while the Workspace attribute
			-- DebugAttribute is true each one gets a DebugColor AlwaysOnTop handle adornment (DebugTransparency,
			-- DebugZIndex) that shows through the meshes; the colliders themselves stay Transparency 1. Toggle live:
			-- workspace:SetAttribute("DebugColliders", true). DebugColliders is the start value. Keep false in commits.
			DebugColliders = false,
			DebugAttribute = "DebugColliders",
			ColliderTag = "PropCollider",
			DebugTransparency = 0.4,
			DebugZIndex = 5,
			DebugColor = Color3.fromRGB(255, 0, 0),
			-- Lantern collider probe (T102, server/World/PropProbe): a PreciseConvexDecomposition copy of the uploaded
			-- mesh at the fitted size is built far away at Origin and measured by raycasts (studs). Heights: fractions
			-- of the built height (from the bottom) where the post is measured; the lowest also records the footprint
			-- that verify() checks. Step: Z sweep step; YStep: row step of the arm scan. Pad: added to the measured
			-- diameter / arm thickness. ArmFactor: a row is part of the arm when the mesh run connected to the post is
			-- wider than ArmFactor x Diameter. TopFallback: Post.Top (fraction of height) when no arm is found.
			-- RayMargin: rays start this far outside the box. Tolerance: max collider axis offset from the measured post.
			Probe = {
				Origin = Vector3.new(0, 2000, 0),
				Step = 0.1,
				YStep = 0.5,
				Pad = 0.15,
				Heights = { 0.1, 0.25, 0.4 },
				ArmFactor = 2,
				TopFallback = 0.5,
				RayMargin = 1,
				Tolerance = 0.5,
			},
			-- Fallback (primitive) colliders: centred on the post / trunk, PrimitivePad studs wider.
			PrimitivePad = 0.2,
			Palm = {
				Size = Vector3.new(9, 14, 9),
				TrunkHeight = 10, TrunkDiameter = 1.6, Leaf = Vector3.new(6, 1.2, 3),
				LeafReach = 2.6, LeafDroop = 15, LeafCount = 4,
				-- Trunk only (k = 1): base ~2.0 wide, ~1.7 mid, bends ~0.4 to +Z; leaves start ~5.9 above the base, so
				-- 5.0 stops under the crown on purpose and players walk freely under the leaves.
				-- The primitive fallback (zero asset IDs) uses this same spec with k = scale; its trunk + crown are
				-- centred on Offset so Diameter 1.9 fully covers TrunkDiameter 1.6 (keep Diameter > TrunkDiameter).
				Collider = { Offset = Vector2.new(0.02, 0.3), Diameter = 1.9, Height = 5.0, Sink = 0.5 },
			},
			Lantern = {
				-- The mesh is fitted by its tightest axis: its lantern arm sticks out 2.4 studs, so a 2.4 wide target
				-- capped the height at 5.2. X/Z are loose limits; Y (7 studs) is what actually sets the scale.
				Size = Vector3.new(8, 14, 8),
				PostHeight = 6, PostDiameter = 0.6, LampDiameter = 1.4,
				LightRange = 24, LightBrightness = 1,
				-- Mesh lanterns get an L-shaped collider (post + arm) measured from the uploaded mesh at server start
				-- (T102, PropProbe); Collider.Sink is still used there. The rest of this spec is only the FALLBACK when
				-- the probe fails. UNVERIFIED: taken from assets_local/meshes/lantern_post.obj, whose axes do not match
				-- the uploaded asset (T101 put it under the lamp). Native units: centre (0, +0.59), ~0.58 wide.
				Collider = { Offset = Vector2.new(0, 0.59), Diameter = 0.62, Height = 2.5, Sink = 0.5 },
			},
			Kelp = { Size = Vector3.new(4, 13, 4), Segment = Vector3.new(1.2, 4, 1.2), Offsets = { 0, 0.5, -0.3 } },
			Coral = { Size = Vector3.new(8, 6, 8), Heights = { 5, 3.5, 2.5 }, Diameter = 1.6, Spacing = 2 },
		},
	},

	-- Cove plots (GDD 3.6, 8). Centers: plot origins (top of the island), plots 1-4 then 5-8. Only X/Z are used:
	-- the pad top is flush with ZoneUtil.groundY there (+ World.SurfaceLift, T68).
	-- Local offsets are relative to the plot origin on the ground level (plot faces +Z).
	-- Pad (T119): PadSizeX x PadSizeZ, local extents PadMin..PadMax (X/Z; not centred: front edge at local +22,
	-- 12 studs of extra depth at the back). Centers: 4 pads of 50 with 4-stud gaps (outer edges X +-106, inside
	-- the island +-110); front row pads Z -96..-40, back row Z -158..-102 (2 studs before the back ramp at -160).
	-- PadClearance: min studs between a pad and a hub prop footprint / rescue point (MapAudit.pads);
	-- PadIslandInset: min studs between a pad and the island edge.
	Cove = {
		PadSizeX = COVE_PAD_SIZE_X, PadSizeZ = COVE_PAD_SIZE_Z, PadMin = COVE_PAD_MIN, PadMax = COVE_PAD_MAX,
		PadThickness = 0.4, PoolRadius = COVE_POOL_RADIUS, ResidentRadius = 6.5,
		PadClearance = 2, PadIslandInset = 2,
		Centers = COVE_CENTERS, -- defined at the top of this file (T120 part budget counts the plots)
		-- Local / Anchors / RimExtra / Clam / SignBoard are defined at the top of this file (Wonder spot check, T114).
		Local = COVE_LOCAL,
		Anchors = COVE_ANCHORS,
		-- Piece sizes (studs). RimExtra: rim diameter beyond 2 * PoolRadius. PoolTopAbove: pool top above ground.
		RimHeight = 0.8, RimExtra = COVE_RIM_EXTRA, PoolHeight = 0.6, PoolTopAbove = 1, PoolTransparency = 0.25,
		Clam = COVE_CLAM, ClamShell = Vector3.new(5, 1.4, 5), ClamPearl = 1.6, ClamLidTilt = 35,
		SignPostHeight = 5, SignPostDiameter = 0.5, SignBoard = COVE_SIGN_BOARD,
		FreeText = "Free cove",
		-- Delivery and clam (GDD 3.5, 3.6). DeliverRadius/ClamPromptDistance in studs; intervals in seconds.
		-- OfflineRate: share of the pool rate earned while away, for at most OfflineMaxSeconds.
		-- FullBonus: pearl multiplier for a full bucket. AutoCollectInterval: seconds between automatic clam collections.
		-- PearlBoostMult: pool production multiplier while profile.boosts.pearlUntil is active.
		DeliverRadius = 16, DeliverInterval = 0.5, AccrueInterval = 5,
		OfflineRate = 0.5, OfflineMaxSeconds = 604800, FullBonus = 1.25,
		AutoCollectInterval = 60, ClamPromptDistance = 10, PearlBoostMult = 2,
	},
	-- Cove upgrade tracks (T120, pearl sink): Data/CoveUpgrades (Id, Name, Pearls, Line, icon per level).
	CoveUpgradeTracks = CoveUpgradeTracks,
	-- Cove upgrades (T120): purely visual plot upgrades built by server/World/CoveUpgradeBuilder into the plot's
	-- Folder FolderName (one Model per track). Local plot coordinates (pad top = Y 0, plot faces +Z); every size is
	-- in studs, angles in degrees. Materials are Enum.Material names. Nothing here touches pool production, the
	-- clam, the bucket, DeliverRadius, ResidentRadius or any Derived stat.
	-- PartCaps: max BaseParts per track (colliders included; the builder warns above it). Visual parts never
	-- collide; Collider parts (invisible boxes, ColliderName) do, only where a player can walk into a fence or an
	-- annex wall. Pool shapes replace the round rim / water (hidden, rim collision off) with their own low rims.
	-- Tags (client/Controllers/CoveVisuals): DetailTag = annex detail Model, hidden on OTHER players' plots below
	-- DetailMinQuality; NightLampTag = lamp parts: LampNightMaterial + PointLight at night, LampDayMaterial by day;
	-- ShimmerTag = water parts whose Transparency the client waves by +-Shimmer.Amplitude (cascade only).
	-- RateInterval: seconds between two accepted Buy / Show remotes per player. ShowOnBuy: a bought level is shown.
	CoveUpgrades = {
		FolderName = "Upgrades", ColliderName = "Collider", DetailName = "Detail", LampName = "Lamp",
		ColliderMaterial = "SmoothPlastic", ColliderColor = hex("#FFFFFF"), PlainMaterial = "SmoothPlastic",
		-- T122: Collider parts sit in ColliderGroup (registered on the server by CoveUpgradeBuilder), which does not
		-- collide with RayGroup; the client follower ground rays (CoveVisuals.groundAt) cast in RayGroup, so they
		-- pass through the invisible boxes. Characters stay in Default and still collide with them.
		ColliderGroup = "CoveCollider", RayGroup = "CoveGroundRay",
		PartCaps = COVE_UPGRADE_PART_CAPS,
		-- Build-time check (warn only): studs a part may stick out of its track's area (pad / pool reach / annex).
		BuildTolerance = 0.05,
		-- Plot model attribute prefix holding the shown level id per track (Prefix .. trackId, "" = default).
		ShownAttributePrefix = "Upgrade_",
		RateInterval = 0.4, ShowOnBuy = true,
		DetailTag = "CoveAnnexDetail", DetailMinQuality = 4,
		-- LampCheckInterval: client seconds between two day / night checks of the lamps.
		NightLampTag = "CoveNightLamp", LampDayMaterial = "SmoothPlastic", LampNightMaterial = "Neon", LampCheckInterval = 1,
		ShimmerTag = "CoveShimmer",
		Shimmer = { Amplitude = 0.12, Speed = 2.2, PhaseStep = 1.7, MinQuality = 4, MaxDistance = 200 },
		-- Fence ring (layout at the top of this file). Thickness = collider / audit footprint across a run.
		Fence = {
			Layout = fenceLayout(), Inset = COVE_FENCE_INSET, FrontGap = COVE_FENCE_FRONT_GAP, BackGap = COVE_FENCE_BACK_GAP,
			Thickness = 0.8, ColliderHeight = 5,
			-- 12 posts (corners, gap ends, mid posts) + 6 ropes.
			RopePosts = { PostHeight = 3, PostDiameter = 0.6, RopeHeight = 2.4, RopeDiameter = 0.2,
				PostMaterial = "Wood", PostColor = hex("#9C6B3F"), RopeMaterial = "Fabric", RopeColor = hex("#E8D3A8") },
			-- 12 square posts + 6 woven panels.
			WovenFence = { PostHeight = 3.2, PostSize = 0.7, PanelHeight = 2.4, PanelBottom = 0.3, PanelThickness = 0.3,
				PostMaterial = "Wood", PostColor = hex("#8A5A33"), PanelMaterial = "Fabric", PanelColor = hex("#D9B77E") },
			-- 6 wall runs + a coral knob on all 12 post points (Knob X/Z <= 2 * Inset so corner knobs stay on the pad).
			CoralWall = { Height = 2.6, Thickness = 0.8, Knob = Vector3.new(1.2, 1, 1.2),
				WallMaterial = "Limestone", WallColor = hex("#FF9EAE"), KnobMaterial = "Pebble", KnobColor = hex("#FF6F8A") },
			-- 8 posts (corners, gap ends) + 6 rails + a night lamp on each of the 4 gap posts.
			PearlRail = { PostHeight = 3.2, PostDiameter = 0.5, RailHeight = 2.9, RailDiameter = 0.35, Lamp = 0.9,
				PostMaterial = "SmoothPlastic", PostColor = hex("#F5F0FF"), RailMaterial = "Metal", RailColor = hex("#E8D9A0"),
				LampColor = hex("#FFE9A8"), LightRange = 12, LightBrightness = 1.5 },
		},
		-- Pool shapes, centred on Cove.Local.Pool; every part stays within Reach of the pool centre (the default
		-- rim radius), so delivery and residents are unchanged. Water tops at Cove.PoolTopAbove; overlapping water
		-- pieces are lifted StackLift each against z-fighting.
		Pool = {
			Reach = COVE_POOL_RADIUS + COVE_RIM_EXTRA / 2,
			RimMaterial = "Sand", RimColor = hex("#E6C79A"), WaterMaterial = "SmoothPlastic", WaterColor = hex("#4FD0E0"),
			WaterTransparency = 0.25, StackLift = 0.02,
			-- 4 rim lobes + 4 water lobes on the axes, 4 shell inlays between them on ShellRadius.
			Clover = { Lobes = 4, LobeOffset = 4.5, RimDiameter = 14, WaterDiameter = 12, ShellRadius = 9,
				Shell = Vector3.new(1.4, 0.8, 1.4), ShellMaterial = "SmoothPlastic", ShellColor = hex("#FFE2C2") },
			-- Lower basin, raised upper tier in the middle (inside the resident ring), a waterfall over its front
			-- edge (FallZ in front of the pool centre), foam at the fall foot and Rocks on RockRadius.
			Cascade = { LowerRim = 23, LowerWater = 20, UpperRim = 7, UpperRimHeight = 2.2, UpperWater = 5.6,
				UpperWaterTop = 2.4, Fall = Vector3.new(2.4, 1.6, 0.3), FallZ = 3.4, FallColor = hex("#BFEFFF"),
				FallTransparency = 0.3, Foam = Vector3.new(3, 0.5, 1.4), FoamColor = hex("#FFFFFF"),
				Rocks = 4, RockRadius = 10.6, Rock = Vector3.new(1.6, 1.2, 1.6), RockMaterial = "Slate", RockColor = hex("#8D8478"),
				UpperMaterial = "Limestone", UpperColor = hex("#D8CFC0") },
			-- Round pool, central column with a bowl and spout, arch over the back (pillars at +-PillarOffset.X,
			-- PillarOffset.Z from the pool centre, on the rim), Urns on UrnRadius at 45 degrees.
			Fountain = { Rim = 23, Water = 20, ColumnHeight = 4, ColumnDiameter = 1.6, BowlHeight = 0.6,
				BowlDiameter = 5, BowlWater = 4.4, Spout = 1.2, PillarOffset = Vector3.new(6, 0, -8.8),
				PillarDiameter = 1.2, PillarHeight = 9, Beam = Vector3.new(12.4, 1.2, 1.2), Keystone = 1.6,
				Urns = 4, UrnRadius = 10.75, Urn = Vector3.new(1.2, 1.4, 1.2), UrnAngle = 45,
				StoneMaterial = "Marble", StoneColor = hex("#F2EDE4"), AccentMaterial = "SmoothPlastic", AccentColor = hex("#FFD86B") },
		},
		-- Annex: one building in Center / Size (X, Z), its front facing +Z (the pool). Building offsets are local to
		-- Center. BackStrip: pad depth behind the pool the annex must stay in (from PadMin.Z).
		Annex = {
			Center = COVE_ANNEX_CENTER, Size = COVE_ANNEX_SIZE, BackStrip = COVE_BACK_STRIP,
			-- Plank body, door, 2 windows, pitched roof + ridge, porch deck, 2 posts and awning; detail: surfboard,
			-- night lantern, barrel.
			BeachHut = { Body = Vector3.new(9, 4.6, 6.4), BodyZ = -1, Door = Vector3.new(1.8, 3.2, 0.2),
				Window = Vector3.new(1.6, 1.3, 0.2), WindowX = 2.8, WindowY = 2.8, RoofPitch = 28, RoofOverhang = 0.4,
				RoofWidth = 10.4, RoofThickness = 0.35, Ridge = 0.5, Porch = Vector3.new(9, 0.3, 2.4),
				PorchPost = Vector3.new(0.4, 3.4, 0.4), Awning = Vector3.new(9, 0.25, 2.6),
				Surfboard = Vector3.new(1.2, 4, 0.3), SurfboardTilt = 12, SurfboardX = -5.6, Lantern = 0.8,
				BarrelHeight = 1.4, BarrelDiameter = 1.2, BarrelX = 5.6,
				WallMaterial = "WoodPlanks", WallColor = hex("#C99A6B"), RoofMaterial = "Grass", RoofColor = hex("#D8B45E"),
				TrimMaterial = "Wood", TrimColor = hex("#7A4E2D"), WindowColor = hex("#8FD8FF"),
				SurfboardColor = hex("#FF8A5B"), LampColor = hex("#FFE9A8"), LightRange = 10, LightBrightness = 1.2 },
			-- 4 legs, platform, 4 railings, 4 roof posts, domed roof, flag pole + flag, ladder (2 rails, Rungs).
			LookoutTower = { Leg = Vector3.new(0.8, 10, 0.8), LegSpread = 2.8, Platform = Vector3.new(8, 0.6, 8),
				RailHeight = 1.2, RailThickness = 0.3, RoofPostHeight = 3.6, RoofPost = 0.4, RoofPostSpread = 3.6,
				Roof = Vector3.new(9, 2.4, 9), FlagPoleHeight = 3, FlagPoleDiameter = 0.25, Flag = Vector3.new(2, 1.2, 0.1),
				LadderRail = 0.3, LadderWidth = 1.6, Rungs = 5, Rung = 0.2,
				WoodMaterial = "Wood", WoodColor = hex("#8A5A33"), RoofMaterial = "SmoothPlastic", RoofColor = hex("#3E8FB0"),
				FlagMaterial = "Fabric", FlagColor = hex("#FFD86B") },
			-- Base, 4 glass walls, 2 glass roof panes + ridge, 4 corner posts, door frame; detail: 3 planters with
			-- glowing plants, 2 hanging night lamps.
			GlimGreenhouse = { Base = Vector3.new(12, 0.5, 8), WallHeight = 4.5, Glass = 0.2, RoofPitch = 30,
				RoofOverhang = 0.2, RoofWidth = 12.4, Ridge = 0.4, Post = 0.4, Door = Vector3.new(2.2, 3.6, 0.25),
				Planter = Vector3.new(2.6, 0.8, 1.4), PlanterX = 3.5, PlanterZ = -1.5, Plant = 1.6, LampX = 3, Lamp = 0.7,
				LampDrop = 1, BaseMaterial = "Limestone", BaseColor = hex("#D8CFC0"), GlassMaterial = "Glass", GlassColor = hex("#CFF6FF"),
				GlassTransparency = 0.55, FrameMaterial = "SmoothPlastic", FrameColor = hex("#FFFFFF"),
				PlanterMaterial = "Wood", PlanterColor = hex("#8A5A33"), PlantMaterial = "Neon",
				PlantColors = { hex("#7CFFC4"), hex("#C77DFF"), hex("#7FD3FF") } :: { Color3 },
				LampColor = hex("#E9FFF4"), LightRange = 10, LightBrightness = 1 },
			-- Floor (collides, T122: players stand on it, no sunk feet), back and side walls, front pillars + lintel,
			-- pitched roof + ridge; detail: boat hull and 2 seats,
			-- 2 oars, 2 crates, 2 buoys on the side walls, rope coil, night lantern under the lintel.
			BoatShed = { Floor = Vector3.new(13, 0.3, 9.4), WallHeight = 5, Wall = 0.4, Width = 13.6, Depth = 9.2,
				-- RoofOverhang 0.3: Depth / 2 + overhang + the tilted slab edge stays inside Annex.Size.Z / 2.
				Pillar = 0.8, Lintel = Vector3.new(13.6, 1, 0.6), RoofPitch = 25, RoofOverhang = 0.3, RoofWidth = 14,
				RoofThickness = 0.35, Ridge = 0.5, Hull = Vector3.new(3.2, 1.4, 7), HullLift = 0.9,
				Seat = Vector3.new(2.8, 0.25, 0.8), SeatZ = 1.6, Oar = Vector3.new(0.25, 0.15, 4), OarX = 4.6, OarTilt = 70,
				Crate = 1.6, CrateX = 4.8, CrateZ = -2.8, Buoy = 1.2, BuoyY = 3, CoilHeight = 0.4, CoilDiameter = 1.4,
				CoilX = -4.6, Lantern = 0.7,
				WallMaterial = "WoodPlanks", WallColor = hex("#7C93A6"), RoofMaterial = "CorrodedMetal", RoofColor = hex("#5B6B8C"),
				TrimMaterial = "Wood", TrimColor = hex("#5A3B22"), HullMaterial = "Wood", HullColor = hex("#C0603A"),
				CrateColor = hex("#B9814F"), BuoyColor = hex("#FF5A5A"), CoilColor = hex("#E8D3A8"),
				LampColor = hex("#FFE9A8"), LightRange = 10, LightBrightness = 1.2 },
		},
		-- Pad styles: the pad part's Material / Color, plus a flat path strip (PathWidth wide, centred on PathX
		-- between front decor spots 7 and 8) from the pad front edge to the pool rim. Default = the T119 sand pad.
		Pad = {
			PathX = 1, PathWidth = 4, PathThickness = 0.1, PathLift = 0.02,
			Styles = {
				planks = { Material = "WoodPlanks", Color = hex("#C08A55"), PathMaterial = "Slate", PathColor = hex("#9AA3AD") },
				shell_mosaic = { Material = "Pebble", Color = hex("#F7E6D6"), PathMaterial = "SmoothPlastic", PathColor = hex("#F5F0FF") },
				gold_sand = { Material = "Sand", Color = hex("#FFD27A"), PathMaterial = "Sandstone", PathColor = hex("#E8935A") },
			},
		},
		-- Clam skins (T125): the default clam Visual (CoveBuilder) is never recoloured or
		-- retextured; while a skin shows its BaseParts are only hidden (Transparency 1, the original Transparency kept
		-- in the HiddenAttr attribute on each part and put back from it). The skin is built into the clam track
		-- Model: SkinMesh (pearl_clam without the pearl, Cove.Clam size, no texture) at the default Visual's pivot,
		-- every part in the style's Material / Color, plus ONE pearl ball (PearlName, Cove.ClamPearl diameter,
		-- PearlMaterial / PearlColor) at the skin pivot + PearlOffset (studs, skin local space; retune in Studio so it
		-- sits in the shell). Without a SkinMesh MeshId the skin is one flattened Cove.ClamShell ball + the pearl
		-- half sunk into it (CoveBuilder's fallback look). PartCaps.clam = 2.
		Clam = {
			SkinMesh = "pearl_clam_shell",
			HiddenAttr = "SkinHiddenTransparency",
			ShellName = "Shell", PearlName = "Pearl",
			PearlMaterial = "Neon", PearlColor = hex("#FFFFFF"),
			PearlOffset = Vector3.new(0, 0.2, 0.4),
			Styles = {
				clam_pearl = { Material = "SmoothPlastic", Color = hex("#F5F0FF") },
				clam_moon = { Material = "Foil", Color = hex("#9FB8FF") },
				clam_gold = { Material = "Foil", Color = hex("#FFC94A") },
			},
		},
		-- MapAudit.coveUpgrades: the spawn keep-out circle and the delivery path (DeliveryWidth wide from the spawn
		-- to the pool rim, straight along Z) nothing may overlap.
		Audit = { SpawnRadius = WONDER_CLEARANCE.SpawnRadius, DeliveryWidth = 4 },
		-- Server toasts (%s = level name).
		BoughtText = "%s added to your cove!", NoPearlsText = "Not enough pearls", MaxedText = "Every level owned",
		-- Cove panel "Upgrade cove" tab: a hint line over one row per track ([icon][name / showing + next]
		-- [Look][Buy]); Look opens the Inventory of the track's looks (default + every level).
		Ui = {
			TabName = "Upgrade cove", HintHeight = 34, LookButtonWidth = 110,
			HintText = "Cove upgrades only change how your cove looks.",
			ShowingText = "Showing: %s", NextText = "  |  Next: %s", AllOwnedText = "  |  All owned",
			LookText = "Look", MaxText = "Max", InvTitle = "%s: choose a look", InvEmpty = "Nothing here",
			ShownBadge = "Shown", OwnedBadge = "Owned", DefaultBadge = "Free", PriceBadge = "%s",
			ShowText = "Show this look", ShownText = "Showing now", BuyText = "Buy for %s pearls",
			LockedText = "Buy %s first", PriceText = "Price: %s pearls", OwnedText = "Owned",
			ConfirmWindow = 3,
		},
	},
	Travel = { Cooldown = 10 },
	-- Social (GDD 3.9). Splash: SplashMinutes of pool production for the owner, SplashXp + SplashStars for the
	-- visitor, once per owner per UTC day, at most SplashPerDay. SplashHold in seconds, SplashDistance in studs.
	-- Gift: target gets GiftPearlsPerLevel * level pearls + GiftStarsTarget, sender GiftStarsSender; GiftPerDay max.
	-- Friends: PoolMult *= 1 + min(FriendBonusMax, FriendBonus * friends in server).
	-- Texts: {name} = DisplayName, {n} = number.
	Social = {
		SplashMinutes = 2, SplashXp = 10, SplashStars = 1, SplashPerDay = 5, SplashHold = 0.3, SplashDistance = 12,
		GiftPerDay = 3, GiftPearlsPerLevel = 25, GiftStarsTarget = 2, GiftStarsSender = 1,
		FriendBonus = 0.05, FriendBonusMax = 0.2,
		FriendCheckAttempts = 3, FriendCheckRetryDelay = 5, -- friendship lookup retries on error (seconds between)
		SplashAction = "Splash", SplashObject = "Pool",
		SplashOwnerText = "{name} splashed your pool: +{n} minutes of pearls!",
		SplashVisitorText = "Splash! +{n} XP",
		SplashRepeatText = "You already splashed this pool today",
		SplashLimitText = "No splashes left today",
		GiftReceivedText = "{name} sent you a Friendship Shell!",
		GiftSentText = "Friendship Shell sent to {name}",
		GiftRepeatText = "You already sent {name} a gift today",
		GiftLimitText = "No gifts left today",
	},
	Character = { DataWait = 10, SpawnLift = 3, DataPoll = 0.1 }, -- DataPoll: seconds between profile checks on spawn
	-- Invisible safety net (T66): players under the floor or stranded in an off-map pit go to the nearest rescue point.
	Safety = {
		CheckInterval = 1, -- seconds between checks of all players
		BelowFloorDepth = 4, -- studs the feet may be under the designed ground before an instant rescue
		PitDepth = 6, -- on bare off-map sea floor: feet more than this many studs below the nearest rescue point's ground = pit
		PitSeconds = 15, -- unbroken seconds in a pit before the rescue (long enough to walk to a ramp)
		-- T68: the walk-out ramps let players climb out of the pits, so the stranded rescue is off; only the
		-- below-the-floor / void rescue runs. Set true to bring back the PitDepth / PitSeconds rescue.
		PitRescue = false,
		Cooldown = 3, -- seconds after a rescue during which the player is not checked
		RayTop = 60, -- Y where the downward landing ray starts
		RayLength = 120, -- length in studs of the downward landing ray
		Lift = 3.5, -- studs above the hit (or the designed ground) where the player lands
		Toast = "The tide carried you back to shore",
		-- Rescue points (X and Z are used, Y is ignored): one per zone plus two on the island.
		Spawns = {
			Vector3.new(0, 0, 30), -- plaza
			Vector3.new(0, 0, -30), -- lawn in front of the plots (T119: the back row pads now fill the old back lawn)
			Vector3.new(0, 0, 87), -- Shell Flats shore
			Vector3.new(220, 0, 26), -- Kelp Shallows
			Vector3.new(-126, 0, 26), -- Coral Terraces
			Vector3.new(220, 0, -127), -- Mangrove Maze
			Vector3.new(-126, 0, -127), -- Sunset Reef
			Vector3.new(220, 0, 160), -- Glass Flats
		} :: { Vector3 },
	},

	Materials = { VariantTint = Color3.fromHex("#FFFFFF") },

	-- Client Glim models (client/Lib/GlimBuilder, GDD 10). Sizes in studs at scale 1.
	-- MeshSizes: target size per archetype for the glim_<archetype> mesh upgrade.
	-- EyeInset: share of the eye diameter sunk into the body; ShineOffset: shine offset per eye size (x, y, -z).
	-- MeshAccent: diameter of the accent Ball on top of a mesh body. Fallback: colour of the unknown-species Ball.
	Glim = {
		EyeSize = 0.45, EyeShine = 0.16,
		EyeInset = 0.25, ShineOffset = Vector3.new(0.18, 0.22, 0.42),
		EyeX = 0.55, EyeY = 0.35, MeshAccent = 0.7,
		FallbackSize = 3, Fallback = hex("#B8C4CC"),
		MeshSizes = {
			Blob = Vector3.new(3, 3, 3), Shell = Vector3.new(3.4, 3, 3.4), Puff = Vector3.new(3.2, 3, 3.2),
			Star = Vector3.new(3.4, 3.4, 1.6), Fin = Vector3.new(2.6, 3, 4),
		} :: { [string]: Vector3 },
		-- Primitive archetype geometry (GDD 10), scale-1 studs in model space, front is -Z.
		-- Body: ellipsoid Ball (eyes sit on its front surface). Parts: Shape "Ball" | "Wedge";
		-- Kind "Accent" | "Body" picks the colour. Ring: Count Balls on a circle in the XY plane.
		Shapes = {
			Blob = {
				Body = { Size = Vector3.new(3, 2.7, 3), Pos = Vector3.zero },
				Parts = {
					{ Name = "Tuft", Shape = "Ball", Kind = "Accent", Size = Vector3.new(0.8, 0.8, 0.8), Pos = Vector3.new(0, 1.5, 0) },
					{ Name = "Foot", Shape = "Ball", Kind = "Accent", Size = Vector3.new(0.8, 0.8, 0.8), Pos = Vector3.new(-0.7, -1.3, 0) },
					{ Name = "Foot", Shape = "Ball", Kind = "Accent", Size = Vector3.new(0.8, 0.8, 0.8), Pos = Vector3.new(0.7, -1.3, 0) },
				},
			},
			Shell = {
				Body = { Size = Vector3.new(2.2, 2.2, 2.2), Pos = Vector3.new(0, -0.3, -0.5) },
				Parts = {
					{ Name = "Dome", Shape = "Ball", Kind = "Accent", Size = Vector3.new(3, 2.6, 3), Pos = Vector3.new(0, 0.2, 0.5) },
					{ Name = "Curl", Shape = "Ball", Kind = "Body", Size = Vector3.new(0.9, 0.9, 0.9), Pos = Vector3.new(0, 0.6, 1.6) },
				},
			},
			Puff = {
				Body = { Size = Vector3.new(2.4, 2.4, 2.4), Pos = Vector3.zero },
				Parts = {
					{ Name = "Puff", Shape = "Ball", Kind = "Accent", Size = Vector3.new(1.5, 1.5, 1.5), Pos = Vector3.new(-1.1, 0.5, 0.2) },
					{ Name = "Puff", Shape = "Ball", Kind = "Accent", Size = Vector3.new(1.5, 1.5, 1.5), Pos = Vector3.new(1.1, 0.5, 0.2) },
					{ Name = "Puff", Shape = "Ball", Kind = "Accent", Size = Vector3.new(1.5, 1.5, 1.5), Pos = Vector3.new(0, 1.2, 0.3) },
				},
			},
			Star = {
				Body = { Size = Vector3.new(2, 2, 2), Pos = Vector3.zero },
				Parts = {},
				Ring = { Name = "Arm", Kind = "Accent", Size = Vector3.new(1.1, 1.1, 1.1), Radius = 1.4, Angles = { 90, 162, 234, 306, 18 } },
			},
			Fin = {
				Body = { Size = Vector3.new(2.4, 2.4, 3.4), Pos = Vector3.zero },
				-- WedgePart: tall face at +Z, slope descends to -Z (fin and tail sweep backwards).
				Parts = {
					{ Name = "Fin", Shape = "Wedge", Kind = "Accent", Size = Vector3.new(0.4, 1.2, 1.6), Pos = Vector3.new(0, 1.65, 0.2) },
					{ Name = "Tail", Shape = "Wedge", Kind = "Accent", Size = Vector3.new(0.4, 1.4, 1.2), Pos = Vector3.new(0, 0, 2.1) },
				},
			},
		} :: { [string]: {
			Body: { Size: Vector3, Pos: Vector3 },
			Parts: { { Name: string, Shape: string, Kind: string, Size: Vector3, Pos: Vector3 } },
			Ring: { Name: string, Kind: string, Size: Vector3, Radius: number, Angles: { number } }?,
		} },
	},

	-- Rare-Glim sparkle aura (T156, client/Lib/GlimFx; used by CoveVisuals residents and pets). A species whose
	-- Rarity is true in Rarities gets an Attachment + ParticleEmitter + PointLight on its model's PrimaryPart.
	-- Rate (particles/s), Lifetime (s, min..max), Size (studs, shrinks to 0), Speed (studs/s, min..max) are scaled
	-- by the model scale passed to GlimFx.attach (Rate too, so smaller models emit fewer). Spread: SpreadAngle in
	-- degrees. Colour = species Accent lerped toward the rarity colour by ColorBlend (0 = accent, 1 = rarity);
	-- LightEmission 0..1. LightRange (studs, scaled) / LightBrightness: the soft PointLight. Below MinQuality
	-- (Enum.SavedQualitySetting 1..10) the emitters run at Rate 0; the light stays.
	GlimFx = {
		MinQuality = 4,
		Rate = 6,
		LifetimeMin = 0.8, LifetimeMax = 1.6,
		Size = 0.35,
		SpeedMin = 0.5, SpeedMax = 1.5,
		Spread = Vector2.new(180, 180),
		LightEmission = 1,
		ColorBlend = 0.5,
		LightRange = 6,
		LightBrightness = 0.8,
		Name = "GlimFxAura",
		-- Assets.get key for the sparkle particle texture; nil ID keeps the default ParticleEmitter texture.
		TextureKey = "fx_sparkle",
		-- Warning when Quality.onChanged fails to subscribe; %s = the error.
		WarnWatch = "[GlimFx] graphics level changes not watched: %s",
		Rarities = { Legendary = true } :: { [string]: boolean },
	},

	-- Client effects (client/Lib/Fx). Pools are instance counts; TextRise in studs, TextTime in seconds.
	Fx = {
		EmitterPool = 12, RingPool = 6, TextPool = 8, TextRise = 3, TextTime = 0.8,
		BurstLifeMin = 0.4, BurstLifeMax = 0.8, BurstSpeedMin = 6, BurstSpeedMax = 12,
		BurstSpread = Vector2.new(180, 180), BurstSize = 0.5, BurstLight = 0.6, BurstMax = 100,
		RingHeight = 0.2, RingStartDiameter = 1, RingStartTransparency = 0.4,
		TextSize = Vector2.new(160, 40), TextStroke = 2,
		-- Idle pooled parts are parked at this Y; the Cylinder axis (X) is rolled by RingRoll degrees to stand vertical.
		HiddenY = -10000, RingRoll = 90,
		-- Shell node drill-up (T78, client/Controllers/NodeVisuals; Kind "Shell" only). Seconds, studs, turns.
		-- T104: shells are drawn only within Radius of the camera (+Hysteresis to hide), the same radius the drill-up
		-- uses (Glim / Bubble nodes keep Config.Visuals.NodeRadius). A shell drills up only on its first build, within
		-- Window seconds of the anchor's Config.Spawn.SpawnTimeAttribute, while fewer than MaxActive emerges + sinks
		-- run and at graphics level >= MinQuality; every other shell (old shell entering the radius, rebuild, over
		-- the cap, low quality, missing spawn time) fades in over FadeIn instead. A shell leaving the radius, or
		-- removed by the tide when it cannot sink, fades out over FadeOut; at most MaxFading fade-outs run at once
		-- (overflow is removed at once). LockPrompt: the client keeps the node's prompt off while the shell is not
		-- shown, until PromptAt of the drill-up or FadePromptAt of the fade-in alpha.
		-- A late build joins at progress age / Duration, capped at JoinMax. Over Duration the shell rises
		-- from Depth below its rest pose to Overshoot above it by RiseFrac (ease-out cubic), then settles (in-out
		-- sine) while spinning SpinTurns turns about its vertical axis, decelerating to its rest yaw. When its top
		-- crosses the rest surface: one Fx.burst of BurstCount and an Fx.ring (RingRadius, RingTime) in SandColor,
		-- WetColor when the tide level is above the surface; Sound (name, "" = silent) at SoundVolume within
		-- SoundRadius, at most MaxSoundsPerSecond. Clip: hide the shell while it is fully under the surface.
		-- MinQuality: Enum.SavedQualitySetting level 1..10 (UserGameSettings.SavedQualityLevel); Automatic counts as 1
		-- on touch-only devices, 10 otherwise. Sink: a shell removed within SinkWindow of a tide group / Spring change
		-- drills back down over SinkDuration (SinkTurns turns) under the same cap / MinQuality rule, else fades out.
		-- Enabled = false: shells appear instantly within Config.Visuals.NodeRadius as before T78.
		ShellNodeEmerge = {
			Enabled = true, Duration = 1.0, SpinTurns = 1.5, Depth = 2.4, Overshoot = 0.25, RiseFrac = 0.7, Window = 1.5,
			JoinMax = 0.5, Radius = 90, Hysteresis = 12, MaxActive = 12, PromptAt = 0.6, LockPrompt = true, Clip = false,
			BurstCount = 8, RingRadius = 1.8, RingTime = 0.35, SandColor = hex("#E8CFA0"), WetColor = hex("#BFEFFF"),
			Sound = "", SoundVolume = 0.35, SoundRadius = 40, MaxSoundsPerSecond = 2,
			MinQuality = 2,
			FadeIn = 0.4, FadeOut = 0.3, FadePromptAt = 0.5, MaxFading = 24,
			Sink = true, SinkDuration = 0.5, SinkTurns = 0.75, SinkWindow = 3,
		},
	},

	-- World clock (GDD 3.1). Seconds; levels are the Y of the water surface.
	Tide = {
		Cycle = 600, LowDur = 270, RiseDur = 30, HighDur = 270, FallDur = 30, SpringEvery = 3,
		LevelHigh = 4.5, LevelLow = -6, LevelSpring = -12, WarnTide = 30, WarnSpring = 120,
		-- Band-weighted eased tide curve (T77, WorldClock.tideLevel). Inside the plateau band BandBottom..BandTop
		-- (Y, union of all zone slab tops, checked by MapAudit.sweep) every stud of level takes weight 1, more than
		-- Blend studs outside it OutsideWeight (linear in between), so the level spends about 1 / OutsideWeight
		-- more time per stud on the plateaus and rushes over ramp tops and seabed depth. Phase timing is unchanged.
		-- EaseFrac: fraction of a phase spent accelerating (and decelerating) in the trapezoid ease; 0 = linear.
		-- Samples: height steps of the memoised cumulative-weight table per (from, to) level pair.
		Curve = { BandTop = 4.25, BandBottom = -5.3, OutsideWeight = 0.2, Blend = 0.3, EaseFrac = 0.08, Samples = 256 },
	},
	Day = { Cycle = 2400, DayDur = 1680, ClockStart = 6, ClockEnd = 18 },
	-- Seasons (GDD 6.4). RolloverInterval: seconds between season rollover checks for every loaded player.
	Season = { Epoch = 1767571200, Length = 1209600, StarsPerTier = 30, Tiers = 10, RolloverInterval = 30 },
	Glow = { XpMult = 2, PearlMult = 2, Duration = 180 },
	-- Co-op lighthouse (GDD 3.8): Goal = BaseGoal + PerPlayer * players; Rewards go to every contributor of a fill.
	-- BannerColor/BannerDuration: the "lit" banner; TickInterval: seconds between Tide Haul phase checks.
	Lighthouse = {
		BaseGoal = 40, PerPlayer = 15,
		Rewards = { { Kind = "Stars", Amount = 3 }, { Kind = "PearlsPerLevel", Amount = 20 } },
		BannerColor = hex("#FFD86B"), BannerDuration = 6, TickInterval = 1,
		-- Pearl donations (T117, pearl sink): each press adds PointsPerPress raw points (no LighthouseMult/WorldMods) for
		-- PearlsPerPoint pearls each. All donations in one fill (all players together) are capped at
		-- floor(goal * MaxShare) points; the rest must come from deliveries. A press adds at most the points left
		-- under the cap and to the goal, and only those are charged. Donors count as contributors of the fill.
		-- PromptName: ProximityPrompt WorldService puts on the lighthouse Base (tag Lighthouse); PromptDistance in
		-- studs from the Base centre (World.Lighthouse.BaseDiameter 30 = radius 15, so about 7 studs past the rock
		-- edge); HoldDuration in seconds; RateInterval: seconds between two accepted presses of one player.
		-- TitleAt: total donated points (profile.stats.donations) that grant TitleId once.
		-- Texts: ActionText %s = points, %s = pearls (digits grouped by Separator); DonatedText %s = DisplayName, %d = points.
		Donate = {
			PearlsPerPoint = 300, PointsPerPress = 10, MaxShare = 0.5,
			PromptName = "DonatePrompt", PromptDistance = 22, HoldDuration = 0.5, RateInterval = 0.5,
			TitleAt = 500, TitleId = "title_lightkeeper", RewardSource = "lighthouse_donate",
			ObjectText = "Lighthouse",
			ActionText = "Add %s points (%s pearls)",
			CapText = "Deliveries must fill the rest",
			NoPearlsText = "Not enough pearls",
			DonatedText = "%s added %d points to the lighthouse",
			RewardText = "Lighthouse reward: %s",
			Separator = ",",
		},
	},
	-- Client event moments (GDD 3.1, 3.8, 9; client/Controllers/EventBanner). SpringBannerDuration: seconds the Spring
	-- Tide banner stays; PollInterval: seconds between Spring warning / Glow Hour checks; WeekdayToastDelay: seconds
	-- after the first state sync before the weekday toast. Beam: client-only Glow Hour lighthouse beam (one end at the
	-- lamp, spinning around Y at SpinDegPerSec).
	Events = {
		SpringBannerDuration = 6, PollInterval = 1, WeekdayToastDelay = 6, SecondsPerMinute = 60,
		Beam = { Size = Vector3.new(60, 2, 2), Color = hex("#FFD86B"), Transparency = 0.5, SpinDegPerSec = 40 },
	},
	-- Tide Haul (GDD 3.8): top hauler with at least MinCatches gets TopStars, everyone else with MinCatches gets Stars.
	Haul = { MinCatches = 3, TopStars = 2, Stars = 1 },

	-- Lighting (GDD 10). Technology is a place property and is never set by script.
	Lighting = {
		Brightness = 2, Ambient = hex("#8FA6B8"), OutdoorAmbient = hex("#B8C7D6"), ColorShiftTop = hex("#FFF1D0"),
		EnvironmentDiffuseScale = 0.6, EnvironmentSpecularScale = 0.4, ShadowSoftness = 0.4, Exposure = -0.3,
		-- Atmosphere is the only distance fog (FogStart/FogEnd are ignored while it exists). It must hide the streaming
		-- edge (kelp/props popping at ~450-512 studs, T126) while the client-only T92 horizon islands at 550-950 studs
		-- stay soft silhouettes. Final numbers are tuned by Reign in Studio (Play, Client view, Lighting > Atmosphere,
		-- day and night) and copied here. LightingService writes all six onto the Atmosphere at startup, overriding
		-- whatever the place file holds (T128): Config is the single source of truth.
		Atmosphere = { Density = 0.5, Offset = 1.888, Color = hex("#CFEFFF"), Decay = hex("#9ED8F0"), Glare = 0.2, Haze = 1.6 },
		-- Terrain Clouds (T94), created once by the server and replicated. Roblox scales cloud rendering with the graphics level.
		Clouds = {
			Enabled = true, -- false: LightingService neither creates nor touches a Terrain Clouds instance
			Cover = 0.45, -- 0..1 share of sky covered
			Density = 0.4, -- 0..1 cloud opacity / thickness
			Color = hex("#FFFFFF"), -- white; the engine darkens it at night with the sky
		},
		Bloom = { Intensity = 0.25, NightIntensity = 0.4, Size = 20, Threshold = 1.5 },
		Grade = { Saturation = 0.1, Contrast = 0.1, Tint = hex("#FFF8EC"), UnderwaterTint = hex("#9ED8FF"), GlowTint = hex("#FFE9C2") },
	},
	-- Client water plane (GDD 8). UpdateInterval: seconds between Heartbeat updates; BlendSpeed: per-second blend rate;
	-- EffectWait: seconds the client waits for the replicated Lighting.Bloom / Lighting.Grade effects.
	Water = { Size = Vector3.new(2048, 60, 2048), Color = hex("#3EC6D8"), NightColor = hex("#2B5C9E"), Transparency = 0.45,
		UpdateInterval = 0.05, BlendSpeed = 4, EffectWait = 10 },
	-- Horizon islands (T92, client/Controllers/Horizon, layout in shared/Data/Horizon). Client-only decor in
	-- Workspace.Horizon: no collisions, no queries, outside the boundary walls. T95: islands are meshes that ride the
	-- tide (every static piece's bottom sits Sink below WorldClock.tide().Level), no geometry under the waterline.
	Horizon = {
		FolderName = "Horizon", -- client-local Workspace folder (never created on the server)
		BaseFolder = "Base", -- child folder always shown
		DetailFolder = "Detail", -- child folder shown only at Quality.level() >= DetailQuality
		Sink = 1.5, -- T95: studs every static horizon piece's bottom sits below the current tide level
		TideStep = 0.25, -- T95: studs the tide level must move before all pieces are re-placed (one BulkMoveTo)
		RayMargin = 10, -- T95: studs above / below an island box the surface-snap ray starts / ends
		FitTolerance = 0.7, -- T95/T96: warn when a stretch factor hit MaxStretch and the box is still below this fraction of its target
		MaxStretch = 5, -- T96: max per-axis stretch of an island mesh beyond its uniform fit (factors clamped to [1, MaxStretch])
		DetailQuality = 4, -- graphics level (1..10) from which the Detail folder is shown
		ClearMargin = 80, -- studs every footprint stays outside the SeaFloor rect expanded by WallThickness
		SeaMargin = 40, -- studs every footprint stays inside the client Sea edge (Water.Size / 2)
		-- T95 part counts (mesh layout). With meshes: Base 10 (8 island MeshParts + lighthouse + lamp), Detail 27
		-- (8 beach_rock stacks + 7 palms x 2 MeshParts + 5 windows), Ship 7, Gulls 22 -> full graphics 66 (Base only 10,
		-- Base + Detail + Ship 44). Zero mesh ids: Base 28 (8 islands x (Block + 2 ridge Wedges) = 24, lighthouse 3
		-- Cylinders, lamp Ball), Detail 42 (8 stacks x 2 Wedges = 16, 7 palms x (trunk Cylinder + 2 crown Wedges) = 21,
		-- 5 windows), Ship 7, Gulls 22 -> full graphics 99 (Base only 28, Base + Detail + Ship 77).
		MaxParts = 110, -- T95: budget for the mesh horizon (66 full / 99 zero ids); warn when the built total exceeds it
		LifeInterval = 0.1, -- T93: seconds between boat / gull moves (one throttled Heartbeat accumulator)
		ShipName = "Ship", -- T93: boat Model under Workspace.Horizon (Detail tier)
		GullFolder = "Gulls", -- T93: gull folder under Workspace.Horizon (Gulls.MinQuality, day only)
		-- Material of every non-light horizon part (and of lights while off); Reflectance is forced to 0.
		-- Plastic is rougher than SmoothPlastic (less highlight and sky reflection) and its surface detail is a very
		-- fine, nearly uniform noise that does not distort mesh textures. A part material's colour variation /
		-- normal map is laid over a MeshPart's TextureID, so a patterned material smears the island textures. If
		-- Plastic still shows a pattern in playtests, set this to SmoothPlastic (clean textures, slight gloss).
		-- Never use Sand, Concrete, Slate, Grass or any other patterned material on textured horizon meshes.
		Material = Enum.Material.Plastic,
		Colors = {
			Sand = hex("#F4D9A0"), -- dry beach, fallback island block (GDD 10)
			Grass = hex("#7ED36F"), -- fallback island ridge (GDD 10)
			Rock = hex("#8D8478"), -- fallback rocky block, sea stacks (GDD 10)
			-- No distance colour: every island mesh keeps its texture, distance haze comes only from Lighting.Atmosphere.
		},
		-- T95 primitive island when a mesh has no ids: a flat Block plus two WedgeParts back to back (a ridge) inside the
		-- piece's target box, total height Size.Y. Stacks use the Wedge pair alone, filling the whole box.
		Fallback = {
			BlockHeight = 0.2, -- block height as a fraction of Size.Y
			BlockDepth = 0.8, -- block depth as a fraction of Size.Z (block width = Size.X)
			RidgeLength = 0.8, -- ridge length as a fraction of Size.X
			RidgeDepth = 0.7, -- ridge depth (both Wedges) as a fraction of the block depth
		},
		Palm = {
			Size = Vector3.new(16, 20, 16), -- target box for MeshFactory.build("palm_tree")
			FootSink = 0.5, -- T95: studs the palm foot sits below the snapped island surface (no floating on slopes)
			TrunkHeight = 16, -- primitive fallback: trunk Cylinder length (crown sits on its top)
			TrunkDiameter = 2.5, -- primitive fallback: trunk Cylinder diameter
			TrunkColor = hex("#B9814F"), -- wood (GDD 10)
			CrownSize = 10, -- primitive fallback: crown two-Wedge ridge width / depth (no Ball)
			CrownHeight = 4, -- primitive fallback: crown two-Wedge ridge height
			CrownColor = hex("#3FA66B"), -- kelp light green (GDD 10)
		},
		Window = {
			Size = Vector3.new(6, 5, 1.5), -- village window block (width, height, depth), faces the cove
			FootSink = 1, -- T95: studs the window bottom sits below the snapped island surface (no floating on slopes)
			DayColor = hex("#FFF6E5"), -- SmoothPlastic by day
			NightColor = hex("#FFD86B"), -- Neon at night
		},
		Tower = {
			Height = 42, -- lighthouse tower height (mesh target and primitive stack)
			MeshWidth = 12, -- X / Z of the MeshFactory.buildPart("lighthouse") target box
			Diameters = { 12, 10.5, 9 } :: { number }, -- primitive fallback: bottom / stripe / top Cylinders
			Colors = { hex("#FFF6E5"), hex("#FF6B5E"), hex("#FFF6E5") } :: { Color3 }, -- white / red stripe / white
		},
		Lamp = {
			Size = 8, -- Ball diameter on the tower top
			Color = hex("#FFD86B"), -- Neon colour while lit
			DimColor = hex("#E8DDB8"), -- SmoothPlastic colour by day and between night blinks
			OnTime = 1.2, -- seconds lit in each blink
			BlinkPeriod = 4, -- seconds between blink starts
		},
		Stack = {
			Size = Vector3.new(1, 0.8, 0.9), -- T95: beach_rock target box = Size * s (no plinth)
			YawStep = 137.5, -- T95: degrees of yaw per stack index (deterministic, golden-angle spread)
		},
		-- T93 sailboat (Detail tier). Circles the origin counter-clockwise (seen from above); angle =
		-- (WorldClock.now() / LapSeconds) * 2pi + Phase so every client agrees. Local frame: forward -Z, pivot at the
		-- hull bottom centre. Path sampled every SampleDeg at build against the walls + ClearMargin rectangle and every
		-- Data/Horizon footprint (warn when closer than Clearance).
		Ship = {
			Radius = 620, -- studs from the world origin (XZ)
			LapSeconds = 900, -- seconds per lap
			Phase = 0, -- radians added to the lap angle
			Draft = -1.2, -- hull bottom Y relative to WorldClock.tide().Level (negative = sunk below the surface)
			BobAmp = 0.35, -- studs of vertical bob
			BobHz = 0.12, -- bob cycles per second
			RollDeg = 4, -- max roll in degrees
			RollHz = 0.08, -- roll cycles per second
			Clearance = 15, -- min studs between the path and any island / stack footprint or the walls rectangle
			SampleDeg = 2, -- degrees between path samples of the build-time clearance check
			Hull = Vector3.new(7, 3, 20), -- hull block (width, height, length); deck at Hull.Y
			BowLength = 6, -- Wedge bow length in front of the hull (same width / height as the hull)
			Cabin = Vector3.new(5, 2.5, 6), -- cabin block on the deck
			CabinZ = 5, -- cabin centre Z (aft = +Z)
			MastZ = -2, -- mast Z (forward = -Z)
			MastHeight = 20, -- mast Cylinder length above the deck
			MastDiameter = 0.7, -- mast Cylinder diameter
			SailLift = 3, -- studs between the deck and the sail feet (clears the cabin)
			MainSail = Vector3.new(0.2, 16, 10), -- main sail Wedge (thickness, height, length aft of the mast)
			Jib = Vector3.new(0.2, 13, 9), -- jib Wedge (thickness, height, length forward of the mast)
			LanternSize = 1.6, -- lantern Ball diameter on the mast top
			WoodColor = hex("#B9814F"), -- hull and bow (GDD 10 wood)
			CabinColor = hex("#FFF6E5"), -- cabin block
			MastColor = hex("#8A5E36"), -- mast
			SailColor = hex("#FFFFFF"), -- main sail and jib
			LanternColor = hex("#FFD86B"), -- Neon colour at night
			LanternDimColor = hex("#E8DDB8"), -- SmoothPlastic colour by day
		},
		-- T93 gulls: 2 WedgePart wings each (V silhouette), moved with one workspace:BulkMoveTo per LifeInterval.
		-- Shown only at Quality.level() >= MinQuality and by day. Flock direction alternates (odd flocks CCW).
		Gulls = {
			MinQuality = 7, -- graphics level (1..10) from which the gulls exist
			Span = 6, -- wingspan in studs (each wing Span / 2)
			WingChord = 1.6, -- wing root chord (Wedge tapers to a swept-back tip)
			WingThickness = 0.15, -- wing plate thickness
			Color = hex("#FFFFFF"), -- wing colour
			DihedralDeg = 12, -- wing angle above level while gliding (V silhouette)
			FlapHz = 1.2, -- flap cycles per second
			FlapDeg = 25, -- flap amplitude in degrees
			GlideFrac = 0.4, -- fraction of each flap cycle with level wings (0..<1)
			FlapPhaseStep = 0.37, -- flap / bob cycle offset per bird (deterministic from the index)
			BobAmp = 2, -- studs of height bob
			BobHz = 0.2, -- bob cycles per second
			SpacingDeg = 40, -- degrees between birds of a flock along its circle
			RadiusJitter = 12, -- max per-bird radius offset (studs, sin of index * JitterStep)
			HeightJitter = 6, -- max per-bird height offset (studs, cos of index * JitterStep)
			JitterStep = 2.4, -- radians per bird index for the deterministic offsets
			CullDistance = 500, -- skip a flock whose centre is farther than this from the camera
			-- Over Shell Flats, Coral and Kelp; all above the lighthouse top (~58) and clear of it in XZ.
			Flocks = {
				-- Dir: 1 = counter-clockwise seen from above, -1 = clockwise (alternates per flock).
				{ Centre = Vector3.new(0, 70, 240), Radius = 90, Count = 4, Speed = 14, Dir = 1 },
				{ Centre = Vector3.new(260, 60, -30), Radius = 70, Count = 3, Speed = 12, Dir = -1 },
				{ Centre = Vector3.new(-280, 80, 160), Radius = 110, Count = 4, Speed = 15, Dir = 1 },
			} :: { { Centre: Vector3, Radius: number, Count: number, Speed: number, Dir: number } },
		},
	},
	-- Deep water float (T89, shared/SwimUtil + client/Controllers/SwimController; T90 server speed). The sea stays the
	-- client-local Part: no Terrain water, no Humanoid Swimming state. Depth = tide level minus the ground Y under the root.
	Swim = {
		Enabled = true, -- false = never float (players walk on the seabed as before T89)
		-- T91: per-avatar thresholds (SwimUtil.shouldFloat). standHeight = HipHeight + root.Size.Y / 2.
		-- Enter when depth > standHeight + HeadAbove + EnterMargin (at least exit + MinGap); exit when
		-- depth < standHeight + FloatDepth (feet reach the ground while floating). Typical R15: enter ~5.0 (MinGap applies), exit 4.6.
		HeadAbove = 1.5, -- studs from the root centre to the top of the head (approx.)
		EnterMargin = 0.3, -- studs the head must be under water before floating starts
		MinGap = 0.4, -- min studs between the enter depth and the exit depth (hysteresis, prevents flicker)
		FloatDepth = 1.6, -- studs the HumanoidRootPart rests below the water surface (head stays above water)
		RayLength = 40, -- studs of the downward ray from the root that finds the ground (no hit = deep)
		Gain = 6, -- vertical controller: vy = clamp((targetY - rootY) * Gain, -MaxRise, MaxRise)
		MaxRise = 14, -- studs/s cap of the controller's vertical velocity (up and down)
		MaxForce = 60000, -- LinearVelocity MaxForce (Line mode along world Y): limited so falling in stops softly instead of instantly
		SurfaceBand = 0.6, -- studs: above targetY + SurfaceBand the controller is off (gravity, jumps and Updraft work)
		JumpVelocity = 34, -- studs/s upward velocity of a jump out of the water
		JumpGrace = 0.5, -- seconds the controller stays off after a water jump (lets players climb onto a ledge)
		SpeedMult = 0.6, -- walk speed multiplier while floating (applied by the server in T90)
		CheckInterval = 0.1, -- seconds between depth checks (Heartbeat accumulator)
		ServerCheckInterval = 0.2, -- seconds between the server's shared swim-flag checks of all players (T90, StatService)
		IdleSpeed = 1, -- horizontal studs/s below which the swim idle animation plays instead of the swim stroke
		Debug = false, -- Studio-only print on every float start / stop with depth, level and position
	},

	Weekdays = Schedule.Weekdays,
	Seasons = Schedule.Seasons,

	-- Content data (GDD 4.2-4.5, 7.1, 7.2)
	Glims = Glims,
	Zones = Zones,
	Upgrades = Upgrades,
	-- Tide Rank (T115): endless cosmetic rank bought with pearls once every Upgrades row is at Max. Changes no stat.
	-- Cost of the next rank = floor(Base * Growth ^ tideRank + Round). Rewards: rank -> Reward rows (Cosmetic only),
	-- granted once when reached and re-granted on load if missing. Star* = the overhead title star (rank >= 1).
	-- Texts: Name/Rank take %d (rank), RewardText takes %s (cosmetic name).
	TideRank = {
		Base = 50000,
		Growth = 1.4,
		Round = 0.5,
		RateInterval = 0.5,
		MinShownRank = 1,
		Rewards = {
			[5] = { { Kind = "Cosmetic", Id = "trail_tide" } },
			[10] = { { Kind = "Cosmetic", Id = "bubble_tide" } },
			[15] = { { Kind = "Cosmetic", Id = "title_tide_master" } },
			[20] = { { Kind = "Cosmetic", Id = "trail_tide_gold" } },
			[25] = { { Kind = "Cosmetic", Id = "title_tide_legend" } },
		} :: { [number]: { { [string]: any } } },
		StarText = "★%d",
		StarColor = Color3.fromRGB(255, 216, 107),
		StarSeparator = "  ",
		NameText = "Tide Rank %d",
		LineText = "Endless rank: a star on your title, no stat bonus",
		LockedLine = "Max every upgrade to unlock",
		LockedButton = "Locked",
		RankText = "Rank %d",
		LockedToast = "Max every upgrade first",
		NoPearlsText = "Not enough pearls",
		RewardText = "Tide Rank reward: %s",
		LeaderstatName = "Rank",
		IconId = "tide_rank",
	},
	Tools = Tools, -- tool sidegrades per family (GDD 5.2)
	Charms = Charms, -- charms with a plus and a minus (GDD 5.3)
	Icons = Icons, -- UI icon specs (glyph, colour, Assets key suffix) drawn by client/Lib/ItemIcon (T106)
	-- Loadout (GDD 5.8): Presets = preset slots once Unlocks.Presets is reached; Families = tool families.
	-- RateInterval: min seconds between BuyGear/EquipGear/SavePreset/ApplyPreset calls per player.
	Loadout = { Presets = 2, Families = { "Net", "Bell", "Wand" } :: { string }, RateInterval = 0.25 },
	Mastery = Mastery, -- mastery thresholds, Care pool bonus and per-rank rewards per track (GDD 5.4)
	-- Mastery sync throttle: SyncInterval = min seconds between "mastery" state syncs per player (rank-ups sync at once).
	-- PointsPerEvent: mastery points added per qualifying Bus event (Catch / Deliver / CollectPearls).
	MasteryRules = { SyncInterval = 2, PointsPerEvent = 1 },
	Sets = Sets, -- collection sets with members or a rule (GDD 5.5)
	-- ClaimSet remote: RateInterval = min seconds between calls per player; CompleteText prefixes the set name.
	-- UnavailableText: toast when a set reward kind has no handler yet (claim refused, set stays claimable).
	SetRules = { RateInterval = 0.25, CompleteText = "Set complete: ",
		UnavailableText = "This set's rewards aren't available yet. Try again later!" },
	Quests = Quests, -- daily pool, weekly challenges and their rewards (GDD 6.1, 6.2)
	-- Quest assignment (GDD 6.1): daily RNG seed = dayIndex * SeedMult + userId;
	-- EnsureInterval: seconds between rollover checks for every loaded player.
	QuestRules = { SeedMult = 7919, EnsureInterval = 30 },
	-- Login streak (GDD 6.3). GraceDays: missed days that still continue the streak; Days: rewards for streak
	-- days 1 to 7; Weeks: extra rewards when the completed-week count reaches the key. SyncInterval: seconds
	-- between day-rollover checks (re-syncs "streak" at UTC midnight).
	Streak = {
		GraceDays = 2,
		Days = {
			{ { Kind = "PearlsPerLevel", Amount = 20 } },
			{ { Kind = "Stars", Amount = 5 } },
			{ { Kind = "PearlsPerLevel", Amount = 40 } },
			{ { Kind = "StarShells", Amount = 5 } },
			{ { Kind = "PearlsPerLevel", Amount = 60 } },
			{ { Kind = "Stars", Amount = 10 } },
			{ { Kind = "StarShells", Amount = 20 }, { Kind = "PearlsPerLevel", Amount = 100 } },
		} :: { { { Kind: string, Amount: number?, Id: string? } } },
		Weeks = {
			[1] = { { Kind = "Cosmetic", Id = "title_regular" } },
			[2] = { { Kind = "StarShells", Amount = 30 } },
			[4] = { { Kind = "StarShells", Amount = 60 } },
			[8] = { { Kind = "StarShells", Amount = 120 } },
		} :: { [number]: { { Kind: string, Amount: number?, Id: string? } } },
		SyncInterval = 60,
	},
	-- Rested XP (GDD 3.6): after MinAwaySeconds offline the next Catches catches get Config.Catch.RestedMult XP.
	Rested = { MinAwaySeconds = 21600, Catches = 20 },
	-- Welcome-back toasts: seconds after the profile loads.
	Welcome = { Delay = 4 },
	-- Onboarding hints (GDD 2, First 60 seconds). Refresh/FinalHintSeconds/ButtonPulse in seconds; BeamWidth in studs.
	-- AboveBar: UI units between the bucket bar top and the hint bar. ShellZone: Step A target zone.
	-- DoneInterval: server rate limit for TutorialDone (seconds). TextPad: hint text inset (UI units).
	Tutorial = { Refresh = 0.5, BeamWidth = 1.2, MinCatchesToReturn = 3, FinalHintSeconds = 8, ButtonPulse = 2,
		DisplayOrder = 9, AboveBar = 120, BeamTransparency = 0.3, TextPad = 10, ShellZone = "shell_flats",
		DoneInterval = 5 },

	-- XP and levels (GDD 4.4): xpToNext(level) = floor(XpBase * level ^ XpPower); NewMult = XP multiplier for a new journal entry.
	-- MaxLevelUpsPerCall: safety bound on one addXp call; leftover XP carries to the next call.
	Levels = { XpBase = 40, XpPower = 1.6, NewMult = 3, MaxLevelUpsPerCall = 100 },
	-- Catching (GDD 3.4, 3.5). MaxDistance/BuddyRadius/PromptDistance in studs; MinInterval and FullToastInterval in seconds.
	-- RestedMult: XP multiplier while profile.rested > 0. MasteryXpPerRank: XP bonus per mastery rank of the zone family.
	Catch = { MaxDistance = 14, MinInterval = 0.25, FullToastInterval = 3, BuddyRadius = 30, RestedMult = 1.5,
		MasteryXpPerRank = 0.01, PromptDistance = 10,
		-- Families whose catch hold uses Quick Hands (HoldTime upgrades) and the equipped tool's HoldMult; every other
		-- family uses Config.Base.HoldTime flat (T83: kelp Glims need Chime). Adding Bell = true restores the old rule.
		HoldBonusFamilies = { Net = true } :: { [string]: boolean } },
	-- Shy Lure nodes (GDD 3.4, Kelp Shallows). FleeRadius: horizontal studs a player must be within; FleeDelay: seconds
	-- they must stay before the node darts; SafeDistance: min studs from every player for the new point;
	-- PromptDistance: prompt MaxActivationDistance (studs).
	-- HoldCheck (T83): the server ignores a Lure prompt trigger unless it was held for the player's hold time of the
	-- node's family; Tolerance = seconds of slack for network jitter. T85: measured HoldBegan -> hold end (or trigger
	-- time), with a fallback range timer (how long the player's root stayed within PromptDistance + RangeSlack of the
	-- node, 3D); RangeSlack = studs added to PromptDistance (covers anchor vs root height and server position lag).
	-- Approach (T84, Chime makes kelp Glims curious): each Chime charm steps the Glim towards the ringer once.
	-- MaxStep: studs of the longest step; StopDistance: horizontal studs it never ends closer than to the ringer;
	-- MinStep: studs below which no step is taken. Targets tried at step, then step / 2 (same spawn checks).
	Lure = { FleeRadius = 12, FleeDelay = 0.6, SafeDistance = 30, PromptDistance = 9,
		HoldCheck = { Enabled = true, Tolerance = 0.15, RangeSlack = 2 },
		Approach = { Enabled = true, MaxStep = 4, StopDistance = 6, MinStep = 1 } },
	-- Rising Bubble nodes (GDD 3.4, Coral Terraces). RiseSpeed: studs/s; TopY: world Y where the bubble pops;
	-- PopRadius: 3D studs from a character root that catches it; StartLift: studs above the area floor at spawn.
	-- MinRise (T86): studs a bubble must have between its spawn height (rest + StartLift) and TopY; candidates
	-- above TopY - MinRise (e.g. level-4 Terraces mesa tops) are rejected.
	Bubble = { RiseSpeed = 2.2, TopY = 34, PopRadius = 5.5, StartLift = 1, MinRise = 10,
		-- Seconds after an unclaimed pop at TopY (node.Expire) before the area may spawn again (T88).
		-- Catches (node.Consume) still wait the zone Respawn.
		ExpireRespawn = 1,
		-- Gentle spawn (T87, Bubble-kind areas only): most new bubbles appear around players inside the area rect.
		NearPlayer = {
			Enabled = true, -- false = every Bubble spawn uses SpawnService.randomPoint as before T87
			Chance = 0.8, -- probability a spawn tries the near-player path first
			MinRadius = 9, -- horizontal (X/Z) studs from the chosen root, and 3D studs from every root (> PopRadius: no free catch)
			MaxRadius = 26, -- horizontal (X/Z) studs: outer edge of the spawn ring around the chosen root
			MaxPerPlayer = 4, -- alive bubbles of this area within MaxRadius (X/Z) of a player before they get no more near spawns
			Attempts = 12, -- candidate tries in the ring before falling back to randomPoint
			EdgeInset = 6, -- studs a near-player candidate must stay inside the area rect (no edge spawns)
			MaxAbove = 6, -- max studs a candidate's rest Y may be above the chosen root Y (below is fine: it rises toward them)
			MaxWaterDepth = 3, -- reject a candidate whose surface (rest - half height - LiftMargin) is more than this below the tide level
		},
	},
	-- Abilities per tool family (GDD 3.7), scaled by CatchService.toolMods. Seconds, studs, studs/s, walk speed.
	Abilities = {
		Net = { Id = "Dash", Name = "Dash", Cooldown = 12, SpeedAdd = 9, Duration = 2.5 },
		Bell = { Id = "Chime", Name = "Chime", Cooldown = 7, Radius = 26, Duration = 5 },
		Wand = { Id = "Updraft", Name = "Updraft", Cooldown = 5, Velocity = 85 },
	},
	-- Ability charges (T80). Kept outside Config.Abilities, which AbilityService iterates as family -> row.
	-- One charge = one full effective cooldown (Abilities[family].Cooldown * tool CooldownMult) of recharge.
	AbilityCharges = {
		Base = 1, -- charges every unlocked ability starts with
		Max = 3, -- hard cap on max charges
		-- max(family) = min(Max, Base + count of Levels[family] entries <= profile.level).
		RefundFraction = 1 / 3, -- share of one charge (= of the full effective cooldown) refunded per catch in a zone of that family
		RefundInterval = 0.2, -- min seconds between two refunds of one player (anti-exploit, on top of Catch.MinInterval)
		Epsilon = 0.001, -- tolerance for the charges >= 1 check (server/client clock jitter)
		MinCooldown = 0.1, -- seconds; lower clamp of the effective cooldown used for recharge (no divide by ~0)
		SyncPrecision = 1000, -- Charges sent to the client are floored to 1 / SyncPrecision of a charge
		-- Player levels that each add +1 max charge (T81). Each entry must be above the family's unlock level and
		-- Base + #Levels[family] <= Max (AbilityService.init warns otherwise). On reaching one of these levels the
		-- family also gains +1 stored charge at once; the matching LevelUnlocks line announces it.
		Levels = { Net = { 11, 18 }, Bell = { 15, 19 }, Wand = { 17, 21 } } :: { [string]: { number } },
		LevelGrant = 1, -- stored charges granted at once on reaching a Levels entry (capped at maxCharges)
	},
	-- UseAbility remote min interval (s); AbilityFx ring radius/duration when the ability has none; ring colours per Id.
	AbilityRules = { RateInterval = 0.3, FxRadius = 8, FxDuration = 0.6,
		FxColors = { Dash = hex("#FFFFFF"), Chime = hex("#FFD86B"), Updraft = hex("#8CCBFF") } :: { [string]: Color3 } },
	-- Node spawning (GDD 3.3). TickInterval/StepInterval in seconds; MinSpacing (studs) between nodes of an area;
	-- Attempts: random point tries per spawn; AnchorSize: edge of the invisible anchor cube (studs).
	-- Seabed areas (T69, Area.Seabed in Data/Zones): a point is used only on bare sea floor (no zone piece, no
	-- island) at least SeabedMargin studs from any piece and from the boundary walls, and outside the
	-- SeaFloorOpen rects named in SeabedExclude (empty since T74: the pit behind the plots became the grass back
	-- ramp); MinSpacing there holds across all areas.
	-- Resting height (T71): a node's centre = the surface under its own centre
	-- (server: the surface ray below; client: ZoneUtil.groundY, which matches it) + its half height
	-- (ZoneUtil.nodeHalfHeight) + LiftMargin (ZoneUtil.nodeRestY).
	-- Footprint ring (T72): the surface ray is cast at
	-- the centre plus FootRays points on a circle of the kind's foot radius (ZoneUtil.nodeFootRadius, derived from
	-- the visual sizes) and FootRays points on an inner circle of InnerRingFraction times that radius. A spawn point is retried when any ring
	-- ray lands on decor or when (max - min ring Y) / (2 * radius) > tan(MaxSlopeDeg, degrees); the node rests on
	-- the HIGHEST ring hit, so its flat-bottomed visual never sinks into the uphill side.
	-- GlimHalfHeight: lowest point of a Glim model below its pivot (studs, GlimBuilder bodies/meshes ~3.4 tall).
	-- Surface ray (T71): one downward ray from RayStartHeight above ZoneUtil.groundY
	-- through the whole map down to RayEndDepth under the sea floor's underside, onto the World folder only (CanCollide
	-- parts; nodes, players and the client water are never in it). The node rests on the hit (up AND down); a
	-- correction over RayWarnLift warns once per area, a ray that hits nothing warns once per area.
	-- DecorTolerance: a spawn point whose ray hits non-map decor (rock, mesa) more than this above groundY is retried.
	-- WorldWaitTimeout: wait chunk (seconds) for ZoneBuilder (pieces + decorators); SpawnService warns after each
	-- chunk and keeps waiting, it never spawns before the world is built.
	-- RestAttribute: anchor attribute holding the resting centre Y (a Bubble rises above it; NodeAudit reads it).
	-- SpawnTimeAttribute: anchor attribute holding WorldClock.now() at spawn (T78; only the client's shell
	-- emerge reads it, to tell a fresh node from an old one streaming in).
	Spawn = {
		TickInterval = 1, StepInterval = 0.1, MinSpacing = 8, Attempts = 8, AnchorSize = 3,
		SeabedMargin = 2, SeabedExclude = {} :: { string },
		LiftMargin = 0.15, GlimHalfHeight = 1.75, FootRays = 8, MaxSlopeDeg = 8,
		InnerRingFraction = 0.5,
		RayStartHeight = 40, RayEndDepth = 2, RayWarnLift = 0.5, DecorTolerance = 0.2,
		WorldWaitTimeout = 30, RestAttribute = "RestY", SpawnTimeAttribute = "SpawnT",
		-- PropClearance (T100, T101): min X/Z distance (studs) from a node point to the configured World.Lanterns /
		-- World.Palms position (the mesh bounding-box centre, not the post). Thin colliders can slip between the
		-- footprint rays, so this is explicit. Formula = collider offset from the position (|Offset| * k) + collider
		-- radius (Diameter * k / 2) + a 2.5 stud node footprint allowance + margin; UPDATE when World.Props.*.Size /
		-- Collider change:
		--   Lantern = 1.6 + 0.85 + 2.5 + 0.25 (k 2.69);  Palm = 0.3 + 0.95 + 2.5 + 0.45 (k 1).
		PropClearance = { Lantern = 5.2, Palm = 4.2 },
	},
	-- Studio dev tools (T71). NodeAudit (server/Dev/NodeAudit): off by default; runs when NodeAudit is true or the
	-- workspace attribute NodeAuditAttribute is set true (also mid-session). NodeAuditDelay: seconds after the world
	-- is built (and after each tide group / spring change) before a run, so nodes have spawned. NodeAuditPoll:
	-- seconds between tide checks. NodeAuditTolerance: max |rest bottom - ray Y| in studs before a node is flagged.
	-- NodeAuditMoveEpsilon: studs a resting (non-Bubble) anchor may differ from its RestY attribute.
	-- NodeAuditTolerance also bounds 'sink' (T72): highest footprint ring hit - node bottom; above it = SINK.
	Dev = {
		NodeAudit = false, NodeAuditAttribute = "NodeAudit",
		NodeAuditDelay = 15, NodeAuditPoll = 5, NodeAuditTolerance = 0.2, NodeAuditMoveEpsilon = 0.01,
		-- T163 PromptProbe (client/Dev/PromptProbe): Studio-only; logs ProximityPrompt shown/hidden/hold/trigger events
		-- and a per-hold summary while this LocalPlayer attribute is true. HoldEpsilon: seconds; NodeVisuals writes a
		-- prompt's HoldDuration only when the new value differs from the current one by more than this.
		PromptProbeAttr = "DevPromptProbe", HoldEpsilon = 0.001,
	},
	-- Client node visuals and catch feedback (GDD 3.4, 9). Radii in studs, times in seconds, speeds per second.
	-- NodeRadius: visuals exist only for nodes this close to the camera; CullInterval: seconds between range checks.
	-- FollowSpeed: exponential approach rate of moving visuals; BobHeight: bob amplitude (studs).
	-- CardTime / CardTimeRare: seconds the catch reveal card stays up (Rare or better uses CardTimeRare).
	-- MaxNodeVisuals: at most this many node visuals alive at once (the nearest in range win).
	Visuals = { NodeRadius = 220, CullInterval = 0.5, MaxNodeVisuals = 40, FollowSpeed = 12, BobHeight = 0.25, MaxFollowers = 6, FollowerSpacing = 3,
		FollowerScale = 0.6, ResidentScale = 0.8, PlotRadius = 260, CardTime = 1.6, CardTimeRare = 2.4,
		-- Node looks (GDD 3.4). Sizes in studs, times in seconds, Wiggle/Bob angles in radians.
		-- ShellGap: vertical offset between the two fallback shell halves; Wiggle*: random pause range, tween length, yaw.
		-- Glow*: Glow-tier shell disc/light/sparkle; Charm*: charmed-Glim outline; Pop*: burst and volume on node removal.
		-- BobRate: radians per second of the bob sine; FaceEpsilon: horizontal studs per frame before the facing updates.
		Look = {
			ShellSize = Vector3.new(3.5, 2, 3.5), ShellHalf = Vector3.new(3.5, 1, 3.5), ShellGap = 0.5,
			ShellBottom = Color3.fromHex("#FFE2C2"), ShellTop = Color3.fromHex("#FFB98A"),
			WiggleMin = 2, WiggleMax = 4, WiggleTime = 0.15, WiggleYaw = math.rad(10),
			GlowColor = Color3.fromHex("#FFD86B"), GlowDisc = Vector3.new(4, 0.3, 4), GlowTransparency = 0.4,
			GlowLightRange = 10, GlowFxInterval = 1.5, GlowFxCount = 3,
			-- Charm*: Highlight outline on a charmed Lure Glim (fill mostly see-through, solid outline, drawn on top).
			CharmColor = Color3.fromHex("#FF9EC4"), CharmFillTransparency = 0.85, CharmOutlineTransparency = 0,
			CharmDepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
			BubbleDiameter = 5, BubbleColor = Color3.fromHex("#BFEFFF"), BubbleTransparency = 0.6, BubbleGlimScale = 0.6,
			PopCount = 10, BobRate = 2.5, FaceEpsilon = 0.005,
			-- BobPhaseMax: upper bound of the random bob phase (radians) so nearby Glims don't bob in sync.
			BobPhaseMax = 10,
			-- T84 charmed Lure Glims: CharmTurnSpeed = radians/s a resting charmed Glim turns to face the ringer;
			-- CharmFollowSpeed = exponential follow rate used instead of FollowSpeed while charmed (the approach reads
			-- as a ~0.7 s walk); CharmFaceMinDistance = horizontal studs to the ringer below which it does not turn.
			CharmTurnSpeed = 8, CharmFollowSpeed = 4, CharmFaceMinDistance = 0.5,
		},
		-- Catch/deliver reveal card (GDD 9, 12.5). UI units. Gap: above the bucket bar; LineFrac: name line share of
		-- the inner height (the other two lines split the rest); FloatAbove: studs above the root for "+XP";
		-- LevelBannerTime: seconds the level-up banner stays.
		Card = {
			DisplayOrder = 8, Size = Vector2.new(300, 84), Gap = 28, Pad = 8, LineFrac = 0.4,
			FloatAbove = 4, LevelBannerTime = 5,
			-- Catch card Glim picture (client/Lib/GlimIcon): the icon square is Size.Y - 2 * Pad on a side, close to
			-- the Journal icon height, so it uses the same framing. IconYaw/IconPitch in degrees, IconDistance in studs,
			-- IconGlimScale = model scale; IconBg = icon square colour behind the picture (catches only).
			IconGlimScale = 2, IconYaw = 35, IconPitch = 15, IconDistance = 7,
			IconBg = Color3.fromHex("#0B1622"),
		},
		-- Cove plot visuals (client/Controllers/CoveVisuals, GDD 3.6, 8). ChildWait: seconds to wait for Pool/Clam;
		-- Slots: resident spots on the circle (Config.Cove.ResidentRadius), SlotAngle degrees apart; Lift: studs above
		-- the pool top. ClamGui*: pending-pearls billboard (pixels / studs). BurstCount: particles when a resident appears.
		Plot = {
			ChildWait = 10, Slots = 12, SlotAngle = 30, Lift = 0.8, BurstCount = 6,
			ClamGuiSize = Vector2.new(120, 36), ClamGuiOffset = Vector3.new(0, 4, 0), ClamGuiMaxDistance = 60,
			ClamText = Color3.fromHex("#FFFFFF"), ClamStroke = 2, PendingSuffix = " pearls",
			-- Sound played on every owner clam prompt press with pearls pending (T54).
			ClamSound = "pearl_collect",
		},
		-- Carried-Glim followers (GDD 3.5, 5.6). BubbleColor: default when no Bubble cosmetic applies.
		-- Lift: studs above the root's ground level; RootWait: seconds to wait for HumanoidRootPart/Humanoid.
		-- Carried-Glim followers (client/Controllers/CoveVisuals). Each follower sits Lift studs above the ground under
		-- its OWN X/Z (T73): one downward ray from feet + RayUp, RayDepth long, on Workspace.World (fallback
		-- ZoneUtil.groundY). Lift 1.5 with the 1.3 bubble radius keeps the sphere clear of slopes up to ~30 deg with a
		-- centre ray. RayInterval: seconds between rays per follower for OTHER players (the local player rays every frame).
		Follower = {
			BubbleDiameter = 2.6, BubbleTransparency = 0.6, BubbleColor = Color3.fromHex("#BFEFFF"),
			Lift = 1.5, BurstCount = 6, RootWait = 10,
			RayUp = 6, RayDepth = 40, RayInterval = 0.1,
		},
	},
	-- Glim info card (T155, client/Controllers/GlimCard): click / tap a resident Glim at any cove pool to see a small
	-- BillboardGui above it. Pool rate and bond lines reuse Config.Panel.PoolRateBadgeText / PoolRateDecimals /
	-- PoolBondText (the Cove panel formats).
	GlimCard = {
		PickDistance = 160, -- studs: max ray length from the camera to a picked Glim
		PickRadius = 2, -- studs: radius of the pick sphere around each resident model pivot
		TapTime = 0.3, -- seconds: a touch that ends later than this is a drag/hold, not a tap
		TapSlop = 12, -- pixels: a touch that moves farther than this from its start is a camera drag
		AutoHide = 8, -- seconds the card stays open without a new pick
		CloseDistance = 120, -- studs: the card closes when the camera is farther than this from the Glim
		CheckInterval = 0.25, -- seconds between close checks (model unbuilt, distance, timeout)
		Width = 230, -- card width (pixels)
		Pad = 8, -- inner padding (pixels) on every side of the card
		Gap = 2, -- vertical gap (pixels) between rows
		NameHeight = 28, -- name row height (pixels)
		RowHeight = 22, -- rarity / rate / bond row height (pixels)
		TraitHeight = 34, -- trait row height (pixels, wraps to two lines)
		ActionsHeight = 0, -- Actions row height (pixels) with no buttons; T160 sizes it from the button count
		StudsOffset = Vector3.new(0, 3, 0), -- card offset above the Glim's PrimaryPart (studs)
		MaxDistance = 200, -- studs: the BillboardGui stops drawing beyond this (CloseDistance closes it first)
		Background = Color3.fromHex("#10263A"), -- card background colour
		BackgroundTransparency = 0.15, -- card background transparency
		Text = Color3.fromHex("#FFFFFF"), -- rarity / rate / bond text colour
		SubText = Color3.fromHex("#B8CCE0"), -- trait line colour
		NameFallback = Color3.fromHex("#FFFFFF"), -- name / stroke colour when the species has no rarity row
		RarityVariantText = "%s · %s", -- rarity line with a non-normal variant (rarity, variant name)
		RateText = "Pool %s", -- own pool rate line (%s = Config.Panel.PoolRateBadgeText result)
		Name = "GlimCard", -- BillboardGui name in PlayerGui
		-- T159.5: picks under drawn HUD are rejected; rarity outlines on the hovered Glim and the open card's Glim.
		PassThroughGuis = {} :: { string }, -- ScreenGui names drawn over the world that never block a Glim pick
		HoverInterval = 0.1, -- seconds between desktop hover checks (throttled, not per frame)
		OutlineMinQuality = 1, -- outlines hidden when Quality.level() is below this (1 = always shown)
		OutlineFillTransparency = 0.9, -- outline Highlight fill transparency (near 1 = outline-only look)
		OutlineTransparency = 0, -- Selected outline transparency (Glim whose card is open)
		HoverOutlineTransparency = 0.35, -- Hover outline transparency (a bit fainter than Selected)
		OutlineDepthMode = Enum.HighlightDepthMode.AlwaysOnTop, -- outlines read through decor
		HoverName = "GlimHoverOutline", -- Hover Highlight instance name (under Workspace.CurrentCamera)
		SelectedName = "GlimSelectedOutline", -- Selected Highlight instance name (under Workspace.CurrentCamera)
		-- T160 pet actions (own pool only). Preview: x Config.Pets.BonusMult pool rate (Config.Panel.PoolRateDecimals)
		-- and the trait line; PetPreviewNoTraitText when the species has no trait. Buttons stack vertically in the
		-- Actions row (ButtonHeight each, ButtonGap between); colours come from Config.Ui (via Ui.colors) and
		-- Config.Panel.DarkText. UnlockNextText takes SlotOrdinals[slot] (tostring(slot) past the list).
		PreviewHeight = 34, -- 'As a pet' preview row height (pixels, wraps to two lines)
		PetPreviewText = "As a pet: +%s/min, %s x%s", -- (rate, trait line, Config.Pets.BonusMult)
		PetPreviewNoTraitText = "As a pet: +%s/min", -- (rate)
		ButtonHeight = 30, -- action button height (pixels)
		ButtonGap = 4, -- vertical gap (pixels) between action buttons
		TakeText = "Take as pet",
		SwapText = "Swap with %s", -- (pet display name)
		UnlockFirstText = "Unlock pet slot",
		UnlockNextText = "Unlock %s slot", -- (ordinal of the next slot)
		SlotOrdinals = { "1st", "2nd", "3rd" },
		PetTakenText = "%s is now your pet", -- toast after Take / Swap (Glim display name)
		PetSoonText = "Pet slots are coming soon",
		PetToastKind = "good", -- Toasts kind of PetTakenText
		PetSoonToastKind = "info", -- Toasts kind of PetSoonText
	},
	-- Juice pass (GDD 9 Feedback, client/Controllers/CatchFx + Badges). Pearl*: pooled UI icons flying from the bucket
	-- bar to the pill (size in UI units, times in seconds). EdgeGlow*: full-screen rarity stroke on Rare+/NEW catches
	-- (Thickness in pixels, faded from EdgeGlowTransparency to 1). PoolBurst*: particles at the home pool on delivery
	-- (Lift: studs above the pool top). LevelBurst*: bursts above the character on level up. BadgeWait: seconds to
	-- wait for a side button before giving up.
	Juice = {
		PearlIcons = 6, PearlFlyTime = 0.6, PearlStagger = 0.05, PearlSize = 18, PearlColor = Color3.fromHex("#FFFFFF"),
		EdgeGlowTime = 0.8, EdgeGlowTransparency = 0.55, EdgeGlowThickness = 14, EdgeGlowDisplayOrder = 9,
		PoolBurstColor = Color3.fromHex("#4FD0E0"), PoolBurstCount = 12, PoolBurstLift = 1,
		LevelBursts = 3, LevelBurstGap = 0.15, LevelBurstCount = 14,
		BadgeWait = 10,
	},
	Unlocks = { Goals = 2, Charm1 = 3, Decor = 5, Charm2 = 6, Presets = 9 },
	-- Charm slots granted once the named Unlocks level is reached (highest reached wins).
	CharmSlots = { Charm1 = 1, Charm2 = 2 },
	-- Level-up announcement lines (zones are announced separately).
	LevelUnlocks = {
		[2] = { "Daily quests", "Weekly quest", "Login streak", "Season track" },
		[3] = { "Charm slot 1", "First three charms" },
		[4] = { "Brass Bell (Chime)", "Pearl Diver charm" },
		[5] = { "Cove decor (4 slots)", "Swift Net", "Heavy Net", "Night Owl charm" },
		[6] = { "Charm slot 2", "Caretaker charm", "Beacon charm", "Decor slot 5" },
		[7] = { "Reed Wand (Updraft)", "Buddy charm" },
		[8] = { "Wide Bell", "Long Bell", "Decor slot 6" },
		[9] = { "Loadout presets (2)" },
		[10] = { "Gust Wand", "Breeze Wand", "Decor slot 7", "Title \"Tidewalker\"" },
		[11] = { "Dash: +1 charge" },
		[13] = { "Echo Bell and Quick Bell" },
		[15] = { "Chime: +1 charge" },
		[16] = { "Storm Wand and Feather Wand", "Lamplight charm" },
		[17] = { "Updraft: +1 charge" },
		[18] = { "Dash: +1 charge" },
		[19] = { "Chime: +1 charge" },
		[20] = { "Feather Net and Scholar Net" },
		[21] = { "Updraft: +1 charge" },
	} :: { [number]: { string } },
	-- Rewards granted on reaching a level (map level -> array of Reward, GDD 12.3). Filled by later tasks.
	LevelRewards = {
		[10] = { { Kind = "Cosmetic", Id = "title_tidewalker" } },
	} :: { [number]: { { [string]: any } } },
	-- Cosmetic rows (GDD 5.6): { Id, Slot, Name, Color, Color2?, Price?, Pearls?, Source }. Rows without Price are not
	-- sold for Star Shells; rows with Pearls are Tide Market rows (Market, T121).
	Cosmetics = (Cosmetics :: any) :: { { [string]: any } },
	-- Look of equipped cosmetics on the character (GDD 5.6).
	CosmeticLook = { TitleOffset = 2.4, TitleMaxDistance = 80, TrailLifetime = 0.6, TrailHalfHeight = 0.9,
		TitleWidth = 200, TitleHeight = 36, TrailBackOffset = 0.6, TrailLightEmission = 0.3,
		TitleStrokeThickness = 2, HeadWait = 10, RootWait = 10 },
	-- BuyCosmetic/EquipCosmetic: min seconds between calls per player; valid slot names; failure toast.
	CosmeticRules = { RateInterval = 0.25, Slots = { "Title", "Trail", "Bubble" } :: { string },
		NoShellsText = "Not enough Star Shells" },
	-- Cove decor rows (GDD 5.7): { Id, Name, Archetype, Color, Color2, Pearls?, Shells?, Source?, Tier?, Level? }.
	-- Rows in Market.Lookup.Decor are sold only through BuyMarket (T121).
	Decor = (Decor :: any) :: { { [string]: any } },
	-- Decor anchor i unlocks at player level Levels[i] (8 anchors per plot).
	DecorSlots = { Levels = DECOR_LEVELS },
	-- BuyDecor/SetDecor: min seconds between calls per player; failure toasts. Decor is owned per piece (T108):
	-- MaxPieces = most pieces of one decor a player can own (one per anchor; more would be useless).
	-- Pearl copy curve (T113, shared/DecorPrice): the next piece of a pearl row costs
	-- floor(Pearls * CopyGrowth ^ owned + PriceRound); Star Shell rows have no curve. Rows without Tier / Level
	-- use DefaultTier / DefaultLevel; BuyDecor below the row Level toasts LevelText (%d = level).
	-- FallbackLevel = player level assumed when a profile has no numeric level (ProfileTemplate starts at 1).
	DecorRules = {
		RateInterval = 0.25, NoPearlsText = "Not enough pearls", NoShellsText = "Not enough Star Shells",
		MaxPieces = #DECOR_LEVELS, MaxPiecesText = "You have enough of these for every spot",
		CopyGrowth = 1.5, PriceRound = 0.5,
		DefaultTier = "Starter", DefaultLevel = DECOR_LEVELS[1], LevelText = "Reach level %d",
		FallbackLevel = 1,
		-- Grand / Wonder tiers (T114). A row's own MaxPieces (Data/Decor) lowers MaxPieces for that row (Wonders: 1).
		-- NoCurveTiers: tiers whose pearl price never rises per piece. At most one Wonder is placed per cove, only
		-- on WonderSpots (anchor indexes with room for DecorShapes.WonderFootprint, derived at the top of this file).
		GrandTier = "Grand", WonderTier = "Wonder",
		NoCurveTiers = { Wonder = true } :: { [string]: boolean },
		WonderSpots = wonderSpots(),
		WonderSpotText = "This spot is too small for a Wonder",
		WonderTakenText = "Your cove already has a Wonder",
		WonderOwnedText = "You already own this Wonder",
	},
	-- Primitive decor archetypes (server/World/DecorBuilder). All sizes in studs; cylinders are
	-- { height, diameter }; Y is up from the ground point, -Z is the model's facing direction.
	-- Footprint stays within MaxFootprint x MaxFootprint studs.
	DecorShapes = {
		Material = "SmoothPlastic", GlowMaterial = "Neon", MaxFootprint = DECOR_MAX_FOOTPRINT, FallbackBall = 2,
		-- Most parts per normal archetype (Grand accent included); builds above it, or wider than their footprint
		-- + FootprintTolerance studs (bounding boxes of round parts), warn.
		MaxParts = 8, FootprintTolerance = 0.2,
		-- Grand tier (T114): the row's archetype scaled by GrandScale about its ground point, but never beyond
		-- MaxFootprint (the scale is capped per build from the model's X/Z extents), plus a Neon accent ring
		-- (Ring: { height, diameter }) on the ground. LightArchetypes get a PointLight on their "Glow" part.
		GrandScale = 1.25,
		Grand = { RingHeight = 0.15, RingDiameter = 4.5, LightRange = 18, LightBrightness = 1.5,
			LightArchetypes = { Lantern = true, Fountain = true } :: { [string]: boolean } },
		-- Wonder tier (T114): at most WonderMaxParts parts within WonderFootprint x WonderFootprint studs.
		WonderMaxParts = 14, WonderFootprint = WONDER_FOOTPRINT,
		-- Client-only motion of placed decor (client/Controllers/CoveVisuals): Models tagged SpinTag turn round their
		-- pivot's Y axis at SpinSpeed degrees/s when the graphics level >= SpinMinQuality and the camera is within
		-- SpinMaxDistance studs; parts tagged BlinkTag (with a PointLight) are lit BlinkOn s, dark BlinkOff s.
		Motion = { SpinTag = "DecorSpin", BlinkTag = "DecorBlink", SpinSpeed = 30, SpinMinQuality = 4,
			SpinMaxDistance = 200, BlinkOn = 1.2, BlinkOff = 0.8, BlinkOffMaterial = "SmoothPlastic" },
		-- Mini lighthouse: rock Plinth, then the `Mesh` fitted into MeshSize (MeshFactory) or, with no mesh ids, Tiers
		-- (diameters bottom to top, each TierHeight, alternating Color / Color2), a Gallery disc and a Roof ball.
		-- A blinking Lamp (LampColor) sits on top.
		Lighthouse = { Mesh = "lighthouse", PlinthHeight = 0.8, PlinthDiameter = 7, PlinthColor = hex("#8D8478"),
			MeshSize = Vector3.new(5, 9, 5), Tiers = { 4.2, 3.6, 3 } :: { number }, TierHeight = 3,
			GalleryHeight = 0.4, GalleryDiameter = 3.8, Roof = Vector3.new(3.2, 2, 3.2), Lamp = 1.4,
			LampColor = hex("#FFE9A8"), LightRange = 24, LightBrightness = 2 },
		-- Carousel: solid Base disc and Pole, then the spinning top (Roof disc, Cap ball, SeatCount rods and seats on
		-- SeatRadius, seat bottoms SeatLift above the base, one colour per seat from SeatColors).
		Carousel = { BaseHeight = 0.6, BaseDiameter = 8.5, PoleHeight = 7, PoleDiameter = 0.6,
			RoofHeight = 0.6, RoofDiameter = 8, Cap = Vector3.new(5, 2.2, 5), SeatCount = 4, SeatRadius = 3,
			Seat = Vector3.new(1.2, 1, 1.6), SeatLift = 1.6, RodDiameter = 0.2,
			SeatColors = { hex("#FF6B5E"), hex("#2FB8A6"), hex("#FFD86B"), hex("#C77DFF") } :: { Color3 } },
		-- Pearl gazebo: solid Floor disc, PillarCount pillars on PillarRadius, a Ring disc on top, a flattened Dome
		-- and a glowing Finial pearl. Pillars do not collide (nobody can get stuck between them).
		Gazebo = { FloorHeight = 0.5, FloorDiameter = 8.4, PillarCount = 6, PillarRadius = 3.4, PillarHeight = 5,
			PillarDiameter = 0.6, RingHeight = 0.6, RingDiameter = 8.4, Dome = Vector3.new(7.6, 4, 7.6), Finial = 1 },
		-- Used only when a row's Color/Color2 is not a Color3 (bad data).
		FallbackColor = hex("#FFFFFF"),
		Lantern = { PostHeight = 5, PostDiameter = 0.6, Bulb = 1.6, LightRange = 14, LightBrightness = 1.2 },
		Flag = { PoleHeight = 8, PoleDiameter = 0.4, Cloth = Vector3.new(3, 2, 0.2), Tip = 0.6 },
		-- LeafOffset: horizontal distance of each leaf centre from the trunk axis (keeps the crown in 6 x 6).
		Palm = { TrunkHeight = 7, TrunkDiameter = 1.2, Leaf = Vector3.new(4.5, 0.9, 2.2), LeafCount = 4,
			LeafStep = 90, LeafTilt = 20, LeafOffset = 0.85 },
		Bench = { Seat = Vector3.new(5, 0.5, 1.6), SeatHeight = 1.5, Leg = Vector3.new(0.5, 1.5, 1.4),
			Backrest = Vector3.new(5, 1.2, 0.4) },
		Buoy = { Ball = 2.4, BandHeight = 0.5, BandDiameter = 2.5, TopHeight = 1, TopDiameter = 0.5 },
		Sandcastle = { Base = Vector3.new(4, 1.5, 4), TowerHeight = 2.5, TowerDiameter = 1.2,
			KeepHeight = 3.5, KeepDiameter = 1.6, Flag = Vector3.new(1, 0.6, 0.1) },
		Arch = { PillarHeight = 6, PillarDiameter = 1, PillarGap = 3.5, Beam = Vector3.new(5.5, 1, 1.2), Ball = 1.2 },
		Fountain = { BasinHeight = 1, BasinDiameter = 5, WaterHeight = 0.3, WaterDiameter = 4.2,
			WaterTransparency = 0.3, PillarHeight = 2.5, PillarDiameter = 0.8, Ball = 1.2 },
	},
	-- Glim statues (T116): a pearl sink, cosmetic only (no income, no odds). shared/StatueInfo:
	-- price = floor(Base * RarityFactor[rarity] * variant factor), variant factor = VariantFactor[variant], else
	-- SeasonFactor for a season variant (Data/Schedule), else VariantDefault. profile.statues[key] = true, one per
	-- caught glim key, commissioned once (CommissionStatue). A statue fills a decor spot as the slot value
	-- SlotPrefix .. key and never counts toward DecorRules.MaxPieces.
	-- The server builds the Pedestal (primitive, sizes in studs, stacked Base / Plinth / Top from the ground); the Top
	-- part carries Tag and the SpeciesAttribute / VariantAttribute attributes. The client (CoveVisuals) builds the
	-- Glim with GlimBuilder at Scale on the Top, every part in the variant's statue Look (Looks[variant], else
	-- SeasonLook for season variants, else DefaultLook). Below graphics level FullQuality the client shows a
	-- Placeholder ball (diameter in studs) in the Look instead.
	-- Titles: statues owned -> reward-only cosmetic title, granted once (re-granted on load when missing).
	Statues = {
		Base = 2000,
		RarityFactor = { Common = 1, Uncommon = 2, Rare = 5, Epic = 15, Legendary = 50 } :: { [string]: number },
		VariantFactor = { normal = 1, pearly = 2, moonlit = 2, golden = 5 } :: { [string]: number },
		SeasonFactor = 3,
		VariantDefault = 2,
		RateInterval = 0.5,
		SlotPrefix = "statue:",
		Scale = 3,
		FullQuality = 4,
		Placeholder = 3,
		Tag = "GlimStatue",
		SpeciesAttribute = "StatueSpecies",
		VariantAttribute = "StatueVariant",
		Pedestal = {
			Base = Vector3.new(4.6, 0.4, 4.6),
			Plinth = Vector3.new(3.6, 1.6, 3.6),
			Top = Vector3.new(4, 0.4, 4),
			Material = "Slate",
			Color = hex("#8E969E"),
			TopColor = hex("#A7AFB6"),
		},
		Looks = {
			normal = { Material = "Slate", Color = hex("#A3A8AE") },
			pearly = { Material = "Marble", Color = hex("#F4F1EC") },
			moonlit = { Material = "Marble", Color = hex("#EEF1F8") },
			golden = { Material = "Foil", Color = hex("#FFC53D") },
		} :: { [string]: { Material: string, Color: Color3 } },
		SeasonLook = { Material = "Metal", Color = hex("#B0793E") },
		DefaultLook = { Material = "Slate", Color = hex("#A3A8AE") },
		Titles = {
			{ Count = 10, Id = "title_curator" },
			{ Count = 25, Id = "title_grand_curator" },
			{ Count = 50, Id = "title_museum" },
		} :: { { Count: number, Id: string } },
		RewardSource = "statues",
		-- Server toasts (RewardText: %s = cosmetic name, CommissionedText: %s = glim name).
		NotCaughtText = "Catch this Glim first",
		OwnedText = "You already have this statue",
		NoPearlsText = "Not enough pearls",
		CommissionedText = "Statue commissioned: %s",
		RewardText = "Curator reward: %s",
		-- Decor Inventory (CovePanel). NameText: %s = glim name; prices %s = formatted pearls; OtherSpotText %d = spot.
		NameText = "%s Statue",
		SectionText = "Statue",
		UnplacedText = "Ready to place",
		OtherSpotText = "Stands in spot %d",
		OtherSpotBadge = "Spot %d",
		PriceText = "Commission: %s pearls",
		PriceBadge = "%s pearls",
		CommissionText = "Commission for %s pearls",
		MoveText = "Move here",
		InfoText = "Unique, does not count toward decor pieces",
		-- Journal species detail: %s = owned statue variant names.
		JournalText = "Statue: %s",
		JournalSeparator = ", ",
	},
	-- Decor dye shop (T118): a pearl sink, cosmetic only (no income, no odds). A placed decor piece (any row,
	-- Wonders included; statues are not decor rows) takes a palette colour for its main (c1) and/or accent (c2)
	-- colour. profile.decor.Dyes = { [tostring(spot)] = { c1 = paletteIndex?, c2 = paletteIndex? } }; the dye
	-- belongs to the spot and is cleared when the spot's item changes. Palette rows with Rank are rare: they need
	-- that Tide Rank (T115) and cost RareMult times more. Price per change (shared/DecorPrice.dyePrice, always
	-- pearls) = max(MinPrice, floor(base * PriceFrac)) * (RareMult if rare); base = the row's Pearls (first piece)
	-- or NoPearlBase for Star Shell / reward-only rows. ResetIndex (0) puts a channel back to the row colour for
	-- free; Which = ResetAll with ResetIndex resets both channels. A pearl / Star Shell row may never end up with
	-- exactly the Color / Color2 pair of a reward-only (Set, season, pass) row, unless that pair is its own.
	Dye = {
		Palette = {
			{ Name = "Coral", Color = hex("#FF6B5E") },
			{ Name = "Sunset", Color = hex("#FF9E5E") },
			{ Name = "Sand", Color = hex("#F4D9A0") },
			{ Name = "Lemon", Color = hex("#FFE45C") },
			{ Name = "Lime", Color = hex("#A8E05F") },
			{ Name = "Kelp", Color = hex("#5DBB63") },
			{ Name = "Seafoam", Color = hex("#9FF0D0") },
			{ Name = "Teal", Color = hex("#2FB8A6") },
			{ Name = "Sky", Color = hex("#8CCBFF") },
			{ Name = "Ocean", Color = hex("#2E6FD8") },
			{ Name = "Midnight", Color = hex("#23406B") },
			{ Name = "Lavender", Color = hex("#BFA8FF") },
			{ Name = "Orchid", Color = hex("#C77DFF") },
			{ Name = "Blush", Color = hex("#FF8FA3") },
			{ Name = "Shell White", Color = hex("#FFF6E5") },
			{ Name = "Driftwood", Color = hex("#B9814F") },
			{ Name = "Gold", Color = hex("#FFC53D"), Rank = 5 },
			{ Name = "Pearl", Color = hex("#F4F1EC"), Rank = 10 },
			{ Name = "Neon Teal", Color = hex("#00FFD5"), Rank = 15 },
		} :: { { Name: string, Color: Color3, Rank: number? } },
		PriceFrac = 0.1,
		MinPrice = 1000,
		RareMult = 3,
		NoPearlBase = 5000,
		RateInterval = 0.5,
		Main = "c1",
		Accent = "c2",
		ResetAll = "all",
		ResetIndex = 0,
		-- Server toasts (LockedText: %d = Tide Rank).
		NoPearlsText = "Not enough pearls",
		LockedText = "Reach Tide Rank %d for this colour",
		ForbiddenText = "Those colours belong to a special decor",
		DyedText = "Decor dyed",
		-- Decor Inventory side panel (CovePanel), on the piece placed in the open spot. A swatch press selects a
		-- colour; the Apply action buys it. PriceText: %s = normal price, %s = rare price. ApplyText: %s = channel
		-- name, %s = colour name, %s = price. RankText: %s = colour name, %d = Tide Rank (one line per locked rare).
		SectionText = "Dye",
		MainText = "Main colour",
		AccentText = "Accent colour",
		MainShort = "main",
		AccentShort = "accent",
		PriceText = "Dye: %s pearls (rare %s)",
		ApplyText = "Dye %s %s: %s",
		ResetText = "Reset to original (free)",
		RankText = "%s: Tide Rank %d",
		ForbiddenLine = "Not allowed: matches a special decor",
		OriginalText = "Original",
		Ui = {
			Swatch = 22,
			SwatchGap = 4,
			LabelHeight = 18,
			SelectedStroke = 3,
			Stroke = 1,
			LockedAlpha = 0.65,
			LockedGlyph = "🔒",
			OriginalGlyph = "↺",
		},
	},
	-- Tide Market (T121): a pearl sink of cosmetics and Fine decor recolours, cosmetic only (no income, no odds, never
	-- Star Shells or Robux). Days[i] = item refs { Kind, Id } on sale on UTC weekday i - 1 (WorldClock.weekday, Monday
	-- = index 1, same clock as the weekday themes). Lookup[Kind][Id] = sorted weekday indexes of that item (derived;
	-- also marks a row as a market row: BuyCosmetic / BuyDecor refuse it). BuyMarket(kind, id) buys one of today's
	-- items: cosmetics once (row Pearls), decor one piece by the normal piece rules (DecorPrice copy curve, Level,
	-- MaxPieces). No countdowns, timers, urgency words, badges or pop-ups anywhere (GDD 13, 15.6).
	Market = {
		Days = MarketDays,
		Lookup = marketLookup(),
		CosmeticKind = "Cosmetic",
		DecorKind = "Decor",
		RateInterval = 0.5,
		DayNames = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" } :: { string },
		-- Server toasts (failures only; a buy is confirmed in the panel).
		NotTodayText = "That item is not in today's Tide Market",
		NoPearlsText = "Not enough pearls",
		OwnedText = "You already own this",
		-- Cove panel "Market" tab: a hint, a "today" header over one card per item of today ([icon][name / kind +
		-- days][Buy]), then a "this week" header over one row per weekday (day name over its item names; today has
		-- an Accent stroke). DayPoll: seconds between client checks of the UTC weekday (rebuilds the cards on a new
		-- day; nothing is shown about it). Texts: TodayText %s = day name; AlsoOnText %s = other day names joined by
		-- DaySeparator; EveryText %s = today's name (item sold on one day only); prices %s = formatted pearls;
		-- DecorOwnedText %d = owned pieces, %d = max pieces; LevelText %d = level; MaxText %d = max pieces.
		Ui = {
			TabName = "Market",
			HintHeight = 34,
			HeaderHeight = 30,
			HintText = "Pearl-only cosmetics and decor. Each weekday has its own stalls; every item returns next week.",
			TodayText = "Today: %s",
			WeekText = "Weekly schedule",
			AlsoOnText = "Also on %s",
			EveryText = "Every %s",
			DaySeparator = ", ",
			ItemSeparator = ", ",
			KindText = { Title = "Title", Trail = "Trail", Bubble = "Bubble", Decor = "Decor" } :: { [string]: string },
			LineSeparator = "  |  ",
			OwnedText = "Owned",
			DecorOwnedText = "Owned %d/%d",
			LevelText = "Lv %d",
			MaxText = "Max %d",
			DayPoll = 30,
			ConfirmWindow = 3,
		},
	},
	-- Store rows (GDD 13): { Passes, Products }, each row { Key, Id, Price, Name, Line, Contents, Grants? }. Id 0 = disabled.
	-- T164: Id is resolved per universe (Live -> Data/Store Id, Staging / Unknown -> StagingId or 0).
	Store = STORE,
	-- Monetization tuning (GDD 13). OwnershipBackoff: base seconds, multiplied by OwnershipBackoffFactor per retry.
	-- SnackSeconds / BellSeconds: product durations. PremiumPoolMult: Roblox Premium perk.
	-- Receipts in profile.purchases are kept forever (no record cap): Roblox redelivers unconfirmed receipts
	-- with no time bound, so dropping one could grant its product twice.
	Monetization = {
		OwnershipRetries = 3,
		OwnershipBackoff = 1,
		OwnershipBackoffFactor = 2,
		SnackSeconds = 600,
		BellSeconds = 180,
		PouchShells = 60,
		BigBucketAdd = 3,
		KeeperClamMult = 2,
		LoadoutProPresets = 3,
		PremiumPoolMult = 1.1,
		PremiumBubble = "bubble_premium",
		-- PendingWindow (T52 telemetry only): seconds after an ad starts during which a receipt for ProductKey
		-- from that player counts as the ad reward and is kept out of the Store funnel.
		RewardedAds = { Enabled = false, Cooldown = 600, ProductKey = "tide_snack", PendingWindow = 300 },
		NoAdText = "No video available right now",
		-- "{name}" is replaced with the buyer's DisplayName.
		BellBanner = { Title = "{name} rang the Glow Bell!", Text = "Glow Hour for everyone: double XP and pearls",
			Color = hex("#FFD86B"), Duration = 6 },
	},
	-- Promo codes (T165, PromoService + StorePanel 'Codes' tab). Codes: Data/Promos rows keyed by UPPERCASE code.
	-- MaxLength: max code length after trimming; MaxInputLength: raw string length cap before trimming (cheap reject).
	-- RedeemInterval: seconds between accepted RedeemPromo / ClaimPromoCheckIn calls per player. Source: EconomyService
	-- grant source. Text: every player-facing string (%s = granted list / name, %d = counts).
	Promos = {
		Codes = Promos.Codes,
		MaxLength = 20,
		MaxInputLength = 64,
		RedeemInterval = 2,
		Source = "promo",
		Text = {
			Unknown = "Unknown code",
			Expired = "This code has expired",
			AlreadyUsed = "You already used this code",
			NotSaved = "Your progress can't be saved right now, so codes are paused. Try rejoining!",
			TooFast = "One moment, then try again",
			Success = "Code redeemed! You got: %s",
			SuccessPlain = "Code redeemed!",
			ListSeparator = ", ",
			CheckInItem = "%s (%d daily check-ins)",
			CheckInClaimed = "Check-in %d/%d claimed!",
			-- Store 'Codes' tab.
			Tab = "Codes",
			Intro = "Have a code? Enter it here.",
			Placeholder = "Enter code",
			Redeem = "Redeem",
			Redeeming = "...",
			NoReply = "Couldn't reach the server. Try again.",
			-- Goals -> Today check-in strips (T166). StripHeader: %s = title, %d = claimed, %d = days.
			-- StripClaimedCell: second line of a claimed day cell; StripClaim: %d = next day.
			StripHeader = "%s: check-in %d/%d",
			StripClaimedCell = "Claimed",
			StripClaim = "Claim day %d",
			StripLater = "Come back tomorrow",
			-- Welcome card (T166, PromoWelcome). "{code}" is replaced with the Welcome code.
			WelcomeTitle = "Welcome to Glimmer Cove!",
			WelcomeBody = "Thanks for joining us at launch! Here is a gift code: {code}. It unlocks a launch-week "
				.. "check-in: 10 Star Shells every day for 7 days. Redeem it now?",
			WelcomeRedeem = "Redeem",
			WelcomeLater = "Later",
		},
		CodePlaceholder = "{code}", -- token in the Welcome* texts replaced with the code
		-- PromoWelcomeSeen: seconds between accepted calls per player.
		WelcomeSeenInterval = 2,
		-- Store 'Codes' tab layout (UI units): input row height = Panel.ButtonMin.Y + 2 * Panel.RowInset; the result
		-- line is ResultLines Panel.StoreLine lines high (wraps on phones). BoxBg / BoxPlaceholder: TextBox colours.
		Ui = { ResultLines = 2, BoxBg = hex("#0B1622"), BoxPlaceholder = hex("#6E7B88") },
		-- Welcome card (UI units): Width x Height, capped to the screen minus ScreenMargin on each side (phones).
		-- TitleHeight / ButtonsHeight rows, Pad inner padding, ButtonGap between the two buttons; the body takes the
		-- rest. Backdrop: dim colour/transparency behind the card. DisplayOrder: above panels (Config.SideMenu
		-- PanelDisplayOrder) and below toasts. Retry: seconds between checks while waiting for the tutorial / a
		-- closed panel; StartDelay: seconds after the conditions first hold before the card shows (lets the HUD
		-- settle after a rejoin). ActionPriority: ContextActionService priority of the ButtonB binding (above
		-- GamepadNav's default-priority close action).
		Welcome = {
			Width = 460, Height = 300, ScreenMargin = 12, TitleHeight = 40, ButtonsHeight = 56, Pad = 16,
			ButtonGap = 12, ButtonWidth = 150,
			Backdrop = hex("#000000"), BackdropTransparency = 0.45,
			DisplayOrder = 8, Retry = 1, StartDelay = 2, ActionPriority = 3000,
		},
	},
	-- Pets (T157): a Glim from the own collection carried on a shoulder (slot 1 = left, slot 2 = right).
	-- Each owned pass in PassKeys unlocks one slot (counted, not tied to a pass), clamped to MaxSlots.
	-- Attribute: player attribute with the comma list of pet keys in the unlocked slots.
	-- NOTE: the pass prices live in Data/Store.luau rows (Store is required by Config, so it cannot read Config).
	Pets = {
		MaxSlots = 2,
		Attribute = "Pets",
		-- Separator of the comma list in the 'Pets' attribute (one Glim key per slot, '' = empty).
		ListSeparator = ",",
		PassKeys = { "pet_slot_1", "pet_slot_2" },
		-- T158: a pet in an unlocked slot gives BonusMult x what the same Glim gives as a pool resident:
		-- its pool rate (GlimInfo.poolRate, before PoolMult / WorldMods / boost) and its archetype trait values.
		BonusMult = 2,
		-- T159 client visuals (client/Controllers/PetVisuals): every player's pets as small Glims at the shoulders.
		-- Scale: GlimBuilder / GlimFx scale. Offsets[slot]: HumanoidRootPart-space offset (left = -X, right = +X,
		-- +Y up, +Z back). FollowSpeed: exp-lerp rate (1/s); SnapDistance: studs from the target before snapping
		-- (teleport, respawn). BobHeight studs, BobRate radians/s; BobPhaseMax: random bob phase bound (radians).
		-- SwayAngle: degrees of slow yaw sway either side of the look direction, SwayRate radians/s.
		-- RenderRadius: studs from the camera inside which other players' pets render. FirstPersonDistance: camera
		-- within this many studs of the own Head hides the own pets. SpawnBurst: Fx.burst particles when a pet appears.
		-- RootWait: seconds to wait for HumanoidRootPart / Head. FolderName: client Workspace folder for the models.
		-- ModelNamePrefix: pet model name = prefix .. UserId .. "_" .. slot. BuildFailWarn: string.format template
		-- (pet key, error) warned when GlimBuilder.build errors.
		Scale = 0.4,
		Offsets = { Vector3.new(-1.8, 2.2, 0.5), Vector3.new(1.8, 2.2, 0.5) },
		FollowSpeed = 12,
		SnapDistance = 25,
		BobHeight = 0.15,
		BobRate = 3,
		BobPhaseMax = 10,
		SwayAngle = 12,
		SwayRate = 0.8,
		RenderRadius = 200,
		FirstPersonDistance = 1.5,
		SpawnBurst = 6,
		RootWait = 10,
		FolderName = "PetVisuals",
		ModelNamePrefix = "Pet_",
		BuildFailWarn = "[PetVisuals] pet build failed for %s: %s",
	},
	-- Creator Analytics (T51). Server only, never changes gameplay. Currency: the single reported currency
	-- (the API allows 5 per experience). MinInterval: seconds between two custom events of one name per player.
	Telemetry = {
		Enabled = true,
		Currency = "Pearls",
		-- Profile balance field -> analytics currency name. Only the entry equal to Currency is reported.
		CurrencyByField = {
			pearls = "Pearls",
			shells = "StarShells",
		},
		OnboardingLevel = 5,
		MinInterval = 1,
		RateKeyPrefix = "Telemetry:",
		-- Onboarding funnel, each step logged once per player lifetime. OnJoin: logged from the profile load.
		-- Bus: event that completes the step. NeedsLevel: also requires ctx.Level >= OnboardingLevel.
		Onboarding = {
			{ Step = 1, Name = "Joined", OnJoin = true },
			{ Step = 2, Name = "FirstCatch", Bus = "Catch" },
			{ Step = 3, Name = "BucketFull", Bus = "FullBucket" },
			{ Step = 4, Name = "FirstDelivery", Bus = "Deliver" },
			{ Step = 5, Name = "FirstUpgrade", Bus = "BuyUpgrade" },
			{ Step = 6, Name = "Level5", Bus = "LevelUp", NeedsLevel = true },
			{ Step = 7, Name = "FirstQuestClaim", Bus = "QuestClaim" },
		},
		-- Custom event names sent to LogCustomEvent. Only these are ever sent.
		Events = {
			SessionStart = "SessionStart",
			CatchGlim = "CatchGlim",
			Delivery = "Delivery",
			LevelUp = "LevelUp",
			QuestClaim = "QuestClaim",
			LighthouseLit = "LighthouseLit",
			AbilityUsed = "AbilityUsed",
			Splash = "Splash",
			Gift = "Gift",
			PanelOpen = "PanelOpen",
		},
		-- Server Bus event names the telemetry listens to.
		Bus = {
			Catch = "Catch",
			Deliver = "Deliver",
			LevelUp = "LevelUp",
			QuestClaim = "QuestClaim",
			LighthouseLit = "LighthouseLit",
			Ability = "Ability",
			Splash = "Splash",
			Gift = "Gift",
		},
		-- Field values and the per-event count value.
		CountValue = 1,
		NewValue = "new",
		DupeValue = "dupe",
		-- Economy transaction types (Source from addPearls, Sink from spendPearls).
		Transactions = {
			Other = "Other",
			Upgrade = "Upgrade",
			Decor = "Decor",
			Cosmetic = "Cosmetic",
			Loadout = "Loadout",
			TideRank = "TideRank",
			Statue = "Statue",
			Lighthouse = "Lighthouse",
			Dye = "Dye",
			CoveUpgrade = "CoveUpgrade",
			Market = "Market",
		},
		-- Economy transaction type for Robux purchases (T52), logged with itemSku = the store row Key.
		Tx = {
			IAP = "IAP",
		},
		-- Panel telemetry (T52). The client fires PanelEvent(panelName) on each open; the server drops any name
		-- that is not a string, is longer than MaxNameLength or is missing from Panels. PanelInterval: seconds
		-- between two accepted PanelEvents of one player.
		MaxNameLength = 32,
		PanelInterval = 0.5,
		PanelRateKey = "Telemetry:PanelEvent",
		Panels = {
			Journal = true,
			Cove = true,
			Gear = true,
			Goals = true,
			Friends = true,
			Store = true,
			Settings = true,
		} :: { [string]: boolean },
		-- Store funnel (LogFunnelStepEvent). Panel: the panel whose open starts a new funnel session.
		StoreFunnel = {
			Name = "Store",
			Panel = "Store",
			Opened = { Step = 1, Name = "Opened" },
			PromptShown = { Step = 2, Name = "PromptShown" },
			Purchased = { Step = 3, Name = "Purchased" },
		},
	},
}

return Config
