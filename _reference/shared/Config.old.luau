--!strict
local function hex(s: string): Color3
	return Color3.fromHex(s)
end

export type LightningCfg = { Interval: number }
export type FrostCfg = { Radius: number, SpeedMult: number }
export type ZoneCfg = {
	Id: number,
	Name: string,
	StormName: string,
	Center: Vector3,
	Radius: number,
	UnlockCost: number,
	ShardValue: number,
	ShardScale: number,
	ShardColor: Color3,
	ChargedColor: Color3,
	StormColor: Color3,
	StormFxColor: Color3,
	StormRimColor: Color3,
	GroundColor: Color3,
	GroundMaterial: Enum.Material,
	CliffColor: Color3,
	CliffMaterial: Enum.Material,
	TreeColor: Color3,
	StormSpeed: number,
	EyeRadius: number,
	GustMult: number,
	SpawnInterval: number,
	SpawnCount: number,
	ShardCap: number,
	Lightning: LightningCfg?,
	Frost: FrostCfg?,
	GroundMat: string,
	CliffMat: string,
}

export type RareTypeCfg = {
	Id: string,
	Name: string,
	Zone: number,
	Tier: string,
	Weight: number,
	ValueMult: number,
	Color: Color3,
}
export type DailyQuestCfg = { Id: string, Text: string, Target: number, Reward: number }

local RareTypes: {RareTypeCfg} = {
	{ Id = "dewdrop", Name = "Dewdrop", Zone = 1, Tier = "Rare", Weight = 60, ValueMult = 10, Color = hex("#7FFFE0") },
	{ Id = "pollen_star", Name = "Pollen Star", Zone = 1, Tier = "Epic", Weight = 30, ValueMult = 20, Color = hex("#FFE45C") },
	{ Id = "rainbow_seed", Name = "Rainbow Seed", Zone = 1, Tier = "Legendary", Weight = 10, ValueMult = 40, Color = hex("#FF7BD5") },
	{ Id = "ember_core", Name = "Ember Core", Zone = 2, Tier = "Rare", Weight = 60, ValueMult = 10, Color = hex("#FF4D1F") },
	{ Id = "thunder_bead", Name = "Thunder Bead", Zone = 2, Tier = "Epic", Weight = 30, ValueMult = 20, Color = hex("#9AF0FF") },
	{ Id = "copper_comet", Name = "Copper Comet", Zone = 2, Tier = "Legendary", Weight = 10, ValueMult = 40, Color = hex("#5CFFB8") },
	{ Id = "frozen_tear", Name = "Frozen Tear", Zone = 3, Tier = "Rare", Weight = 60, ValueMult = 10, Color = hex("#B48CFF") },
	{ Id = "aurora_flake", Name = "Aurora Flake", Zone = 3, Tier = "Epic", Weight = 30, ValueMult = 20, Color = hex("#5CFF8A") },
	{ Id = "glacier_heart", Name = "Glacier Heart", Zone = 3, Tier = "Legendary", Weight = 10, ValueMult = 40, Color = hex("#FF5C8A") },
	{ Id = "void_prism", Name = "Void Prism", Zone = 4, Tier = "Rare", Weight = 60, ValueMult = 10, Color = hex("#FFFFFF") },
	{ Id = "starlight", Name = "Starlight", Zone = 4, Tier = "Epic", Weight = 30, ValueMult = 20, Color = hex("#FFF6A8") },
	{ Id = "storm_eye", Name = "Storm Eye", Zone = 4, Tier = "Legendary", Weight = 10, ValueMult = 40, Color = hex("#FF3B3B") },
}

local DailyQuests: {DailyQuestCfg} = {
	{ Id = "collect", Text = "Collect %d shards", Target = 300, Reward = 150 },
	{ Id = "sell", Text = "Bottle your tank %d times", Target = 10, Reward = 150 },
	{ Id = "buy", Text = "Buy %d upgrade", Target = 1, Reward = 100 },
}

local Zones: {ZoneCfg} = {
	{
		Id = 1, Name = "Meadow Mesa", StormName = "Breeze",
		Center = Vector3.new(0, 0, 0), Radius = 120,
		UnlockCost = 0, ShardValue = 1, ShardScale = 1,
		ShardColor = hex("#E8F6FF"), ChargedColor = hex("#3FD8FF"), StormColor = hex("#DDF1FF"),
			StormFxColor = hex("#6F86B8"), StormRimColor = hex("#FFE45C"),
		GroundColor = hex("#7BC96F"), GroundMaterial = Enum.Material.Grass,
		CliffColor = hex("#8C7A6B"), CliffMaterial = Enum.Material.Slate,
		TreeColor = hex("#4FA84A"),
		StormSpeed = 6, EyeRadius = 12, GustMult = 0.6,
		SpawnInterval = 0.5, SpawnCount = 1, ShardCap = 60,
		GroundMat = "ground_meadow", CliffMat = "cliff_meadow",
	},
	{
		Id = 2, Name = "Copper Cliffs", StormName = "Thunderhead",
		Center = Vector3.new(340, 20, -40), Radius = 110,
		UnlockCost = 600, ShardValue = 8, ShardScale = 1.25,
		ShardColor = hex("#FFD23F"), ChargedColor = hex("#FF8A1F"), StormColor = hex("#5B5F7A"),
			StormFxColor = hex("#3B3F5C"), StormRimColor = hex("#5CE8FF"),
		GroundColor = hex("#C9733A"), GroundMaterial = Enum.Material.Sandstone,
		CliffColor = hex("#7A4B2E"), CliffMaterial = Enum.Material.Rock,
		TreeColor = hex("#E0A040"),
		StormSpeed = 7, EyeRadius = 13, GustMult = 1.0,
		SpawnInterval = 0.5, SpawnCount = 1, ShardCap = 60,
		Lightning = { Interval = 4 },
		GroundMat = "ground_copper", CliffMat = "cliff_copper",
	},
	{
		Id = 3, Name = "Frost Shelf", StormName = "Blizzard",
		Center = Vector3.new(650, 45, 30), Radius = 100,
		UnlockCost = 7500, ShardValue = 50, ShardScale = 1.5,
		ShardColor = hex("#3FB8FF"), ChargedColor = hex("#2F6BFF"), StormColor = hex("#5A7FBF"),
			StormFxColor = hex("#34406B"), StormRimColor = hex("#1F5BFF"),
		GroundColor = hex("#E6F2F7"), GroundMaterial = Enum.Material.Snow,
		CliffColor = hex("#8FA9B8"), CliffMaterial = Enum.Material.Glacier,
		TreeColor = hex("#BFE3F2"),
		StormSpeed = 8, EyeRadius = 14, GustMult = 1.2,
		SpawnInterval = 0.5, SpawnCount = 1, ShardCap = 60,
		Frost = { Radius = 18, SpeedMult = 0.8 },
		GroundMat = "ground_frost", CliffMat = "cliff_frost",
	},
	{
		Id = 4, Name = "Prism Peak", StormName = "Aurora",
		Center = Vector3.new(940, 75, -20), Radius = 90,
		UnlockCost = 90000, ShardValue = 300, ShardScale = 1.8,
		ShardColor = hex("#FF5FD2"), ChargedColor = hex("#3DFFB0"), StormColor = hex("#B15CFF"),
			StormFxColor = hex("#8A3CFF"), StormRimColor = hex("#5CFFD0"),
		GroundColor = hex("#3B2A5C"), GroundMaterial = Enum.Material.Slate,
		CliffColor = hex("#23193A"), CliffMaterial = Enum.Material.Basalt,
		TreeColor = hex("#FF7BD5"),
		StormSpeed = 10, EyeRadius = 16, GustMult = 1.5,
		SpawnInterval = 0.5, SpawnCount = 1, ShardCap = 60,
		Lightning = { Interval = 3 },
		GroundMat = "ground_prism", CliffMat = "cliff_prism",
	},
}

local Config = {
	Zones = Zones,

	Storm = { EdgeMargin = 25, CenterClear = 30, ArrivalDist = 3 },

	Surge = {
		Interval = 40, FirstDelayMin = 15, FirstDelayMax = 35, Warning = 2.5, BlastRadiusMult = 2.2,
		Shards = 20, ChargedShards = 3, RingMin = 8, RingMax = 30, SupercellShardMult = 2,
	},

	Shard = {
		Lifetime = 45, Height = 2.5, Size = 1.2, GoldenSize = 1.8,
		RingMin = 6, RingMax = 45, EdgeMargin = 6,
		GoldenChance = 0.01, GoldenMult = 25, GoldenColor = hex("#FFC93C"),
		PlayerScaleStep = 0.5, PlayerScaleMax = 3,
		TiltDeg = 45, LifetimeCheckInterval = 1,
		SpinDegPerSec = 90, BobAmp = 0.4, BobPeriod = 2, FxRadius = 150,
		RainbowZone = 4, RainbowPeriod = 3, RainbowSat = 0.7,
		BeaconHeight = 24, BeaconDiameter = 0.5, BeaconTransparency = 0.5,
		BeaconLightBrightness = 1.5, BeaconLightRange = 14,
		SuctionPull = 1.6, SuctionJitter = 0.15, SuctionShrink = 0.25,
		SparkleRate = 6, SparkleLifetime = 0.5, SparkleSpeed = NumberRange.new(2, 4), SparkleSize = 0.2, SparkleSpread = 180, SparkleLightEmission = 0.3,
		SparkleFadePeak = 0.4, -- transparency at the brightest point of a sparkle's life (0 = opaque blob)
		ChargedChance = 0.35, ChargedMult = 4, ChargedAhead = 1.3, ChargedJitter = 5, ChargedSize = 1.6, ChargedLifetime = 6,
		ChargedWhiten = 0, ChargedSpinMult = 3, ChargedBlinkLast = 1.5, ChargedBlinkHz = 8,
		ChargedLightBrightness = 1.2, ChargedLightRange = 8, ChargedSparkleRate = 3, ChargedSparkleSize = 0.25,
		ChargedSparkleLifetime = 0.4, ChargedSparkleLightEmission = 0.3, ChargedBlinkTransparency = 0.6,
		HaloSizeMult = 2.2, HaloTransparency = 0.15, HaloPulseHz = 3, HaloPulseAmp = 0.1,
		ChargedBeaconHeight = 10, ChargedBeaconDiameter = 0.35, ChargedBeaconTransparency = 0.35,
		ChargedPopFallbackPitch = 1.25, ChargedGhostSizeMult = 1.5,
	},

	StormLoot = { RingRadius = 30, EyePad = 2, Interval = 0.6, Count = 1, Cap = 20, Lifetime = 10, GoldenChance = 0.03, AmbientRetries = 4 },

	Rider = { Tick = 0.25, Step = 0.25, StepEvery = 2, Max = 2.5, Grace = 1, DecayPerSec = 0.5 },

	StormZoneFx = {
		RimSegments = 36, RimWidth = 1.2, RimThickness = 0.3, RimLift = 0.25, RimTransparency = 0.1,
		WallSegments = 24, WallHeight = 9, WallThickness = 0.2, WallTransparency = 0.55, InsideWallTransparency = 0.85, FadeRate = 6,
		EyeSegments = 20, EyeWidth = 0.9, EyeColor = Color3.fromHex("#FF4D5E"), EyePulseHz = 2, EyeWarnPulseHz = 5,
		EyeTransparencyMin = 0.1, EyeTransparencyMax = 0.5,
		SegmentOverlap = 0.2, MoveEpsilon = 0.05, UpdateRange = 400,
		EnterSound = "storm_zone_enter", EnterDebounce = 2, HintShows = 3, HintTime = 3, HintAboveBar = 120,
		HintWidth = 0.5, HintHeight = 0.06, HintFade = 0.3,
	},

	StormFx = {
		LayerCount = 6, LayerHeight = 6, DiamBottom = 8, DiamTop = 30,
		LayerTransparency = 0.45, LayerYawBase = 60, LayerYawStep = 20,
		DebrisCount = 8, DebrisSize = 1.5, DebrisRadiusMin = 10, DebrisRadiusMax = 16,
		DebrisHeightMin = 4, DebrisHeightMax = 30, DebrisDegPerSec = 120,
		CloudCount = 3, CloudDiameter = 24, CloudY = 38, CloudSpread = 8, CloudDarken = 0.4,
		EyeDiscThickness = 0.2, EyeDiscTransparency = 0.65, EyeDiscWarnTransparency = 0.35, EyeWarnMult = 1.6, EyeDiscLift = 0.15,
		LoopMinDist = 20, LoopMaxDist = 120, LoopSupercellSpeed = 1.25,
		-- cheap particle swirl + lightning flashes (no per-frame instance creation)
		SparkleTexture = "rbxasset://textures/particles/sparkles_main.dds",
		SmokeTexture = "rbxasset://textures/particles/smoke_main.dds",
		SparkleRate = 2, SparkleLifetime = NumberRange.new(0.8, 1.4), SparkleSize = 1.2, SparkleRotSpeed = 60,
		SparkleLightEmission = 0.3, SparkleFadePeak = 0.55, SparkleColorStart = hex("#9FE8FF"), SparkleColorEnd = hex("#EAFBFF"),
		SmokeRate = 0, SmokeLifetime = NumberRange.new(2.5, 3.5), SmokeSize = 14, SmokeTransparency = 0.7,
		EmitterHeight = 15, EmitterDiameterMult = 1.1,
		-- dark spiral arms orbiting the funnel + dust skirt blowing around the storm ring
		SpiralArms = 4, SpiralDegPerSec = 200, SpiralPad = 1, SpiralRate = 25, SpiralLifetime = NumberRange.new(1.2, 1.8),
		SpiralSizeStart = 3, SpiralSizeEnd = 6, SpiralTransparency = 0.2, SpiralRise = 6, SpiralRotSpeed = 90, SpiralLightEmission = 0.1,
		DustEmitters = 8, DustDegPerSec = 30, DustRate = 6, DustSpeed = NumberRange.new(6, 10), DustSpread = 20,
		DustLifetime = NumberRange.new(1, 1.5), DustSizeStart = 3, DustSizeEnd = 6, DustTransparency = 0.35, DustRise = 2, DustColorMix = 0.5,
		SpiralLightenMix = 0.3, SpiralHeightOffset = 0.5, DustGroundLift = 0.5,
		LodDistance = 350, SupercellRateMult = 1.5, SwirlTexture = "storm_swirl_particle", DustTexture = "storm_dust_particle",
		FlashMin = 2.5, FlashMax = 6, FlashTime = 0.12, FlashWidth = 0.7, FlashJitter = 5,
		FlashColor = hex("#FFF6A8"), FlashTransparency = 0.05,
		-- Storm Surge visuals
		SurgeSwell = 1.4, SurgePulseHz = 4, SurgeRingStart = 4, SurgeRingTime = 0.45, SurgeRingThickness = 0.4,
		SurgeRingTransparency = 0.25, SurgeBurstCount = 40, SurgeShakeRange = 60, SurgeShake = 0.8, SurgeShakeTime = 0.4,
		SurgePulseDepth = 0.3, SurgeSwellRate = 6,
		-- eye path line (dots on the ground ahead of the storm)
		PathDots = 6, PathSpacing = 6, PathDotSize = 1.6, PathTransparency = 0.25, PathRefresh = 0.1,
		PathMinDelta = 0.05, PathGroundLift = 0.3,
	},

	Siphon = {
		Tick = 0.1, MaxPerTick = 2, ConeHalfAngleDeg = 45,
		MaxCallsPerSec = 15, StaleAfter = 0.5, SendHz = 10,
		LoopSound = "siphon_loop", MinAimSq = 1e-4,
		TwistMaxDeg = 100, TwistAlpha = 0.25,
		ButtonSize = 120, ButtonMargin = 24, ButtonText = "SIPHON",
		ToggleKey = Enum.KeyCode.F, AutoOffFullDelay = 1.0, ToggleSound = "siphon_toggle",
		OnText = "SIPHON ON", ChipText = "Siphon: ON  (Click / F to stop)",
		ChipSize = Vector2.new(260, 30), ChipAboveBar = 70,
	},

	SiphonFx = {
		NozzleOffset = Vector3.new(0, 0.5, -1.5), EndHeight = 0.5,
		BeamColorStart = hex("#3FE0FF"), BeamColorEnd = Color3.new(1, 1, 1),
		BeamFadeIn = 0.12, BeamFadeOut = 0.85, BeamEdgeTransparency = 0.95, BeamBodyTransparency = 0.35,
		BeamWidth0 = 0.6, BeamWidth1 = 3, BeamPulseAmp = 0.15, BeamPulseHz = 3,
		EmitterRate = 8, EmitterLifetime = 0.3, EmitterSize = 0.35, EmitterSpread = 180,
		EmitterLightEmission = 0.4, EmitterStartTransparency = 0.5,
		EmitterTexture = "rbxasset://textures/particles/sparkles_main.dds",
		GhostSize = 0.8, GhostEndSize = 0.2, GhostTime = 0.25, GhostSafetyPad = 1,
	},

	Hud = {
		PillSize = Vector2.new(240, 56), PillTopOffset = 16, BannerGap = 12, SideRowTop = 136, TopStackBottomDesktop = 0, CountTime = 0.4,
		BarSize = Vector2.new(420, 34), BarBottomOffset = 24,
		SparksLabelInset = Vector2.new(12, 6), TankLabelInset = Vector2.new(8, 4), TankLabelZIndex = 2,
		TankLabelStrokeColor = hex("#10142A"), TankLabelStrokeThickness = 2,
		FullPulseTime = 0.5, FullPulseTransparency = 0.4,
		MarkerInterval = 0.5, MarkerSize = Vector2.new(6, 3), MarkerOffset = Vector3.new(0, 9, 0),
		FillTweenTime = 0.15, GainPopRise = 24, GainPopTime = 0.5, GainCoalesce = 0.1, MaxGainPops = 6,
		ImmunityBarSize = Vector2.new(120, 6), ImmunityAbove = 44, ImmunityLabelHeight = 12, ImmunityText = "storm-proof",
		LossShakeOffset = 6, LossShakeTime = 0.3, PopTextSize = 22, PopSize = Vector2.new(90, 28), ShakeStep = 0.03,
	},

	-- Responsive layout: all phone/tablet layout numbers live here (consumed by client/Lib/Responsive).
	-- Pixel values (Px) are real screen pixels; everything else is in UI units (before UIScale).
	Responsive = {
		RefViewport = Vector2.new(1280, 720),
		MinScale = 0.6, MaxScaleTouch = 1.2, MaxScaleDesktop = 1,
		ThumbSidePx = 160, -- horizontal width kept free at each bottom corner (thumbstick / jump) on touch
		JumpZonePx = 130, -- height of the jump-button zone incl. margin (bottom-right)
		StackGapPx = 10, -- gap between the siphon button and the HUD stack above the controls
		SiphonEdgePx = 24, -- siphon button margin from the screen edge / bottom on touch
		SiphonThumbMaxPx = 76, -- comfortable thumb size cap for the siphon button (px)
		NarrowRiderAbove = 48, NarrowHintExtra = 12, -- units above the bar top (phones); hint extra pushes hints above the rider chip
		HintMinTextSize = 14, HintTouchHeight = 48,
		HintWidthTouch = 0.62, HintHeightTouch = 0.07,
		HintSizeTouch = Vector2.new(380, 48), HintMaxTouch = Vector2.new(420, 50), -- HintMaxTouch: UISizeConstraint cap for the storm hint
		-- Touch top stack (UI units): pill, goal card, side-button row, supercell chip
		PillSizeTouch = Vector2.new(170, 40), PillTopTouch = 4, BannerGapTouch = 6,
		GoalSizeTouch = Vector2.new(240, 46), GoalXTouch = 12, GoalGapTouch = 6, -- GoalGapTouch: gap under the pill
		SideRowGapTouch = 8, SideRowSpacingTouch = 8, -- SideRowGapTouch: gap under the goal card
		SideButtonTouch = Vector2.new(124, 60), -- side-menu button size on touch (UI units)
		SupercellChipTouch = Vector2.new(240, 30), SupercellGapTouch = 8,
		ThumbZoneTopFrac = 0.55, -- fraction of the ScreenGui height below which the left thumbstick zone starts
		AuditEnabled = true, AuditTag = "LayoutBlock", AuditDelay = 0.5,
		OverlapTolerancePx = 2, -- px of intersection ignored per axis by the layout audit
		ThumbZoneWidthPx = 320, -- width of the left thumbstick zone (px) used by the layout audit
		SideButtonMaxUnits = Vector2.new(180, 90), -- UISizeConstraint cap for side-menu buttons (UI units)
		SideButtonMinUnits = Vector2.new(80, 32), -- UISizeConstraint floor for side-menu buttons (UI units)
		HintMaxDesktop = Vector2.new(520, 56), -- UISizeConstraint cap for the bottom hint bars on desktop (stops before the side column)
	},

	Upgrades = {
		Order = { "nozzle", "tank", "boots", "anchor" },
		MaxLevel = 50, LateFrom = 10, LateCostGrowth = 1.25,
		nozzle = { DisplayName = "Nozzle", Desc = "Siphon range", Base = 25, Growth = 2.3, BaseRange = 14, RangePerLevel = 2.5, RangePerLevelLate = 0.35 },
		tank = {
			DisplayName = "Tank", Desc = "Tank capacity", Base = 20, Growth = 2.3,
			Capacities = { 50, 120, 300, 700, 1500, 3000, 6000, 12000, 25000, 50000, 100000 },
			LateGrowth = 1.12, LateRound = 100,
		},
		boots = { DisplayName = "Boots", Desc = "Walk speed", Base = 30, Growth = 2.2, BaseSpeed = 16, SpeedPerLevel = 1.6, SpeedPerLevelLate = 0.15 },
		anchor = {
			DisplayName = "Anchor", Desc = "Knockback resist", Base = 60, Growth = 2.3,
			ReductionPerLevel = 0.07, ReductionPerLevelLate = 0.0035, MaxReduction = 0.85,
		},
	},

	Rebirth = {
		RequiredZone = 4, BaseCost = 250000, CostGrowth = 1.8, MultPerRebirth = 0.5, MaxRebirths = 1000,
		CallCooldown = 2, ConfirmWindow = 5, ConfirmTick = 1, Sound = "rebirth_sting",
		PulseTime = 0.8, MessageTime = 2, NotReadyColor = hex("#5A6070"),
		FlashStartTransparency = 0.3, FlashTime = 0.6,
		BannerSize = Vector2.new(760, 80), BannerHold = 2.5, BannerFade = 0.5, BannerY = 0.4,
	},

	ShardLog = {
		RareChance = 0.004, SupercellRareChance = 0.06, SurgeRareChance = 0.25, Size = 2.0, Lifetime = 15,
		SetSparks = 500, SetBonus = 0.1, BeaconHeight = 30, BeaconDiameter = 0.8, BeaconTransparency = 0.3,
		LightBrightness = 1.5, LightRange = 12, ChimeSound = "rare_chime", SetSound = "set_complete",
		NewBannerTime = 3, SetBannerTime = 4,
		SparkleLightEmission = 0.3, SparkleRate = 6, SparkleLifetime = 0.5, SparkleSpeed = NumberRange.new(2, 4),
		SparkleSpread = 180, SparkleSize = 0.2,
		TierColors = { Rare = hex("#5CB8FF"), Epic = hex("#C77BFF"), Legendary = hex("#FFC93C") },
		Types = RareTypes,
	},

	Daily = {
		DaySeconds = 86400, StreakRewards = { 50, 75, 100, 150, 200, 300, 500 },
		Quests = DailyQuests,
		RefreshInterval = 15, ClaimCooldown = 1, AutoOpenDelay = 3, ClaimSound = "daily_claim",
		BannerHold = 2, TimerTick = 1,
		Layout = {
			TitleY = 8, StreakY = 52, StreakHeight = 24,
			TilesY = 82, TileSize = 60, TileStroke = 3, TilePastTransparency = 0.5,
			DayLabelY = 0.06, DayLabelHeight = 0.4, RewardLabelY = 0.52, RewardLabelHeight = 0.38,
			ClaimY = 154, ClaimHeight = 44,
			QuestsY = 206, QuestHeight = 44, QuestGap = 6, QuestButtonWidth = 120,
			QuestInset = 8, QuestTextTop = 2, QuestTextReserve = 24, QuestTextBarGap = 10,
			QuestButtonMargin = 6, QuestButtonVInset = 10,
			BarHeight = 10, BarBottom = 6, BarBgTransparency = 0.5,
			FooterHeight = 24, FooterBottom = 8,
		},
	},

	-- Monetization tuning (ids live in shared/Monetization.luau).
	Monetization = {
		DoubleShardsMult = 2, -- permanent multiplier on shard sell value; stacks multiplicatively with rebirth
		TankBoostMult = 2, -- collect value multiplier while the boost is running
		TankBoostSeconds = 15 * 60, -- added per purchase (repeat purchases extend the timer)
		MaxPurchaseRecords = 400, -- processed PurchaseIds kept in the profile (oldest pruned first)
		OwnershipRetries = 3,
		OwnershipBackoff = 1,
		OwnershipBackgroundMaxWait = 120, -- seconds, cap for the background retry backoff
	},

	-- Shop panel + boost chip layout (UI units).
	MonetizationUi = {
		PanelSize = Vector2.new(460, 330), TitleHeight = 44,
		CardHeight = 96, CardGap = 8, BuySize = Vector2.new(112, 48), FooterHeight = 22,
		ButtonOrder = 9, ChipSize = Vector2.new(170, 26), ChipGap = 4, PromptCooldown = 1.5,
	},

	SideMenu = { X = 16, ButtonSize = Vector2.new(130, 48), Gap = 8, PanelSize = Vector2.new(500, 400), BadgeSize = 22, DisplayOrder = 6,
		PanelDisplayOrder = 7, FxDisplayOrder = 11,
		TweenTime = 0.2, ClosedScale = 0.8, ShakeOffset = 6, ShakeStep = 0.04,
		BadgeOffset = Vector2.new(-4, 4), BadgeZIndexBoost = 5,
		Padding = 16, TitleHeight = 40, RowHeight = 36, RowGap = 6, RowsTop = 56, ActionHeight = 56, CloseButtonSize = 36,
	},

	Gust = {
		Interval = 0.1, Tangential = 35, Outward = 70, Up = 48, Immunity = 2.5, StunTime = 0.7,
		EdgeSafe = 35, CenterBias = 1.5, SpillFrac = 0.15, SpillMaxPieces = 8, SpillRingMin = 8, SpillRingMax = 16,
	},

	Lightning = {
		Warning = 1.2, Radius = 8, SpawnRadius = 35, TankLossFrac = 0.25, KnockUp = 55, StunTime = 0.4,
		TelegraphDiameter = 16, BoltDuration = 0.15, TelegraphTag = "LightningTelegraph",
		BoltHeight = 80, BoltWidth = 1, TelegraphThickness = 0.2, TelegraphTransparency = 0.4,
		LightBrightness = 8, LightRange = 30,
		TelegraphColor = hex("#FF4D5E"), BoltColor = hex("#FFF6A8"),
	},

	Supercell = { FirstDelay = 120, Interval = 300, Duration = 45, Scale = 2, SpawnMult = 3, CapMult = 2, GoldenChance = 0.08 },

	SupercellUi = {
		ChipSize = Vector2.new(340, 40), ChipY = 152, Refresh = 0.25,
		LabelInset = Vector2.new(8, 4), LabelInsetTouch = Vector2.new(6, 3),
		MarkerSize = UDim2.fromScale(10, 3), MarkerLift = 45,
		LockedColor = Color3.fromHex("#9AA0B4"), StrokePulse = 0.6,
	},

	Goal = { Position = UDim2.fromOffset(16, 72), Size = Vector2.new(300, 56), BarHeight = 8, ReadyPulse = 0.8, FillTween = 0.25, Pad = 8 },

	Bottler = { Radius = 10, CheckInterval = 0.25, FullBonusFrac = 0.10 },

	-- NOTE: Workspace.FallenPartsDestroyHeight (-400) is set in default.project.json $properties (write-protected at runtime).
	Fall = { Y = -80, TankLossFrac = 0.5, CheckInterval = 0.2, Debounce = 1 },

	Backpack = {
		ShellSize = Vector3.new(1.8, 2.6, 1.8), FallbackDiameter = 1.6, FallbackLength = 2.4,
		ShellColor = hex("#9EE6FF"), ShellTransparency = 0.5, ShellOffset = Vector3.new(0, 0, 0.9),
		FillDiameter = 1.2, FillMaxHeight = 2.2, FillMinHeight = 0.05, FillBottomY = -1.1,
		-- Used when the backpack mesh exists: fill sized from the mesh bounding box (scaled).
		MeshFillWidthFrac = 0.6, MeshFillHeightFrac = 0.6, MeshFillCenterYFrac = -0.02, MeshFillTransparency = 0.35,
	},

	Zone = { LockCheckInterval = 1, FrostCheckInterval = 0.25 },

	Materials = { VariantTint = Color3.fromHex("#FFFFFF"), DefaultStudsPerTile = 10 },

	Character = { HumanoidWait = 10 },

	-- World cost tuning. NOTE: StreamingEnabled/TargetRadius/MinRadius live only in default.project.json
	-- (Workspace properties are not script-writable), so they are deliberately not duplicated here.
	Perf = {
		ShadowMaxExtent = 12, -- decor whose largest side is at or below this (studs) casts no shadow
		FarPartWait = 5, -- seconds client scripts wait for streamed-in world parts before giving up
	},

	Meshes = {
		BottlerJar = Vector3.new(6, 11, 6), Kiosk = Vector3.new(6, 9, 4),
		Tree = Vector3.new(8, 10, 8), Rock = Vector3.new(6, 5, 6),
	},

	Data = { StoreName = "StormSiphon_v1", AutosaveInterval = 60, Retries = 4, BackoffBase = 1, CloseWaitSeconds = 20, LockPollSeconds = 0.1,
		LoadMaxAttempts = 3, LoadBudgetSeconds = 5,
		-- Only transient errors are worth retrying; anything else (e.g. StudioAccessToApisNotAllowed) is not.
		TransientMarkers = { "throttl", "queue", "timed out", "timeout", "http", "internalerror", "unavailable", "gateway" },
		TransientCodes = { ["301"] = true, ["302"] = true, ["303"] = true, ["304"] = true, ["305"] = true, ["306"] = true, ["500"] = true, ["502"] = true, ["503"] = true, ["504"] = true },
	},

	Spawn = { WorldReadyTimeout = 20, DataWaitTimeout = 8, StreamTimeout = 5, Poll = 0.1, RespawnFallback = 5 },

	Loading = {
		MaxSeconds = 15, FadeTime = 0.5, PreloadShare = 0.6,
		SpawnShare = 0.25, HudShare = 0.15, PreloadPendingFactor = 0.5, BarCap = 0.97, BarEaseSpeed = 8,
		Poll = 0.1, FinishHold = 0.15, FadeTail = 0.05, SharedWait = 10, AssetsWait = 5,
		Background = hex("#1E2440"), Accent = hex("#FFD23F"), Text = hex("#FFFFFF"), BarBack = hex("#0F1328"),
	},

	World = {
		Seed = 1337, IslandThickness = 6, CliffLayerHeight = 14, CliffScales = { 0.85, 0.6, 0.3 },
		BridgeWidth = 14, BridgeThickness = 2, BridgeInset = 4, RailHeight = 2,
		GateSize = Vector3.new(16, 14, 1), GateDistance = 6, BridgeColor = hex("#A0703F"),
		SpawnOffset = Vector3.new(0, 0, 18), BottlerOffset = Vector3.new(0, 0, -14), KioskOffset = Vector3.new(16, 0, 6),
		TreesPerIsland = 14, RocksPerIsland = 10, PropMinDist = 12, PropInnerClear = 40, CloudCount = 30,
		CloudDiameter = NumberRange.new(20, 50), CloudYRange = NumberRange.new(-60, -20),
		CloudXRange = NumberRange.new(-150, 1100), CloudZRange = NumberRange.new(-200, 200), CloudTransparency = 0.2,
		SpawnLift = 5, BridgeMat = "bridge_wood", RailWidth = 0.6,
		PlaceAttempts = 30, PropEdgeMargin = 10,
		GateMat = "gate_stone", GatePillarColor = Color3.fromHex("#3A3F55"),
		RimStoneSpacing = 7, RimStoneInset = 2, RimStoneWidth = NumberRange.new(3, 5),
		RimStoneHeight = NumberRange.new(0.8, 1.6), RimStoneDepth = NumberRange.new(2, 3.5),
		RimStoneYawJitterDeg = 12, RimBridgeClear = 11,
	},

	Lighting = {
		Lighting = {
			ClockTime = 15.5, Brightness = 2, ExposureCompensation = -0.3,
			Ambient = hex("#5A6070"), OutdoorAmbient = hex("#9AA4C0"),
			EnvironmentDiffuseScale = 0.5, EnvironmentSpecularScale = 0.12, -- low specular: grass/ground stay matte
			GlobalShadows = true,
		},
		Atmosphere = {
			Density = 0.2, Offset = 0.25, Color = hex("#BFD9FF"), Decay = hex("#FFC9A8"),
			Glare = 0.15, Haze = 0.7,
		},
		-- High threshold: only real light sources (neon, lights, emissive particles) bloom, not ground or sky.
		Bloom = { Intensity = 0.25, Size = 20, Threshold = 1.8 },
		ColorCorrection = { Saturation = 0.1, Contrast = 0.05, TintColor = hex("#FFF7EE") },
		SunRays = { Intensity = 0.03, Spread = 0.6 },
		-- Applied client-side (GraphicsQuality controller). Levels are Enum.QualityLevel values 1-21;
		-- Automatic (-1) is treated as level 1 on touch-only devices (bloom off, below BloomOffBelow)
		-- and as level 21 (full bloom) on desktop.
		Quality = { BloomOffBelow = 4, BloomWeakBelow = 8, BloomWeakMult = 0.5 },
	},

	Ui = {
		Font = Enum.Font.FredokaOne,
		Panel = hex("#1E2440"), PanelTransparency = 0.15,
		Accent = hex("#FFD23F"), Good = hex("#6BEA8C"), Bad = hex("#FF4D5E"), Text = hex("#FFFFFF"),
		ToastDuration = 2.5, MaxToasts = 4,
		PopTime = 0.25, PopScale = 1.15,
		MaxTextSize = 48, MinTextSize = 8,
		CornerRadius = 8, StrokeThickness = 2,
	},

	Shop = {
		TweenTime = 0.2, ClosedScale = 0.8,
		CloseDistance = 20, DistanceCheckInterval = 0.2,
		ShakeOffset = 6, ShakeStep = 0.04,
	},

	Sound = {
		StreakWindow = 0.4, StreakStep = 0.04, StreakMax = 1.8,
		SfxVolume = 0.6, SfxFallbackLifetime = 5, SfxLifetimePad = 0.5,
		PitchMin = 0.95, PitchMax = 1.05, PoolSize = 12, RollOffMin = 12, RollOffMax = 140,
	},

	Ambience = {
		CcName = "FrostCC", CcTint = hex("#CFEFFF"), CcSaturation = -0.2, FadeTime = 0.3,
		VignetteColor = hex("#BFE9FF"), VignetteEdgeTransparency = 0.6, VignetteClearUntil = 0.3,
		VignetteGuiName = "AmbienceFx", VignetteDisplayOrder = 5,
		BannerDuration = 2,
	},

	Celebrate = {
		ConfettiCount = 60, ConfettiSpeed = NumberRange.new(20, 35), ConfettiLifetime = NumberRange.new(1.2, 1.8),
		ConfettiSize = 0.5, Cleanup = 3,
		ConfettiSpread = Vector2.new(60, 60), ConfettiAcceleration = Vector3.new(0, -30, 0),
		ConfettiRotation = NumberRange.new(0, 360), ConfettiRotSpeed = NumberRange.new(180),
		BannerDuration = 3,
	},

	CameraFx = {
		MaxKnockSpeed = 300,
		KnockShakeDuration = 0.3, KnockShakeDivisor = 60, KnockShakeMax = 1.6,
		MaxStun = 1.5, TumbleSpin = 12, BlastSoundMinSpeed = 40, KnockSoundCooldown = 1.0,
		TrailLifetime = 0.35, TrailWidth = 1.2, TrailTransparencyStart = 0.4,
		ZapShake = 1.0, ZapShakeDuration = 0.3,
		BaseFov = 70, PunchFov = 76, FovOutTime = 0.12, FovBackTime = 0.25,
		FlashStartTransparency = 0.3, FlashTime = 0.1,
	},

	PhotoMode = {
		ToggleKey = Enum.KeyCode.P, HideCharacterKey = Enum.KeyCode.H,
		MoveSpeed = 30, FastMult = 3, SlowMult = 0.25,
		LookSensitivity = 0.3, MaxPitchDeg = 89,
		MinFov = 30, MaxFov = 100, FovStep = 4,
		CommandCooldown = 0.25, ToggleCooldown = 0.2,
		BindName = "PhotoModeStep", ActionName = "PhotoModeSink",
		MaxArgLength = 32, MaxShards = 1e9, FeedbackColor = "FFFFFF", FeedbackSeconds = 2,
	},

	SellFx = {
		MinIcons = 4, MaxIcons = 14, IconsPerLog10 = 3, IconSize = 28,
		BurstRadius = NumberRange.new(40, 90), BurstTime = 0.15, FlyTime = NumberRange.new(0.35, 0.55), Stagger = 0.03,
		TickPitchStart = 1, TickPitchStep = 0.05,
		DisplayOrder = 10, FallbackBottomOffset = 120, EndTransparency = 0.2, MaxRotationDeg = 30,
		Icon = "⚡", GuiName = "SellFx",
	},

	Combo = {
		Window = 0.6, ShowAt = 5, Tier2 = 20, Tier3 = 50, AboveBar = 46, Size = Vector2.new(160, 40),
		EndHold = 0.6, EndRise = 30, EndSoundAt = 20,
		BigPopScale = 1.35, GuiName = "ComboUi", DisplayOrder = 9, EndText = "Nice! x", EndSound = "combo_end",
	},

	Tutorial = {
		TankTarget = 10,
		Step3Timeout = 25,
		HintSize = Vector2.new(520, 44),
		HintAboveBar = 90,
		BobAmplitude = 4,
		BobPeriod = 1,
		FadeTime = 0.5,
		ArrowInterval = 0.5,
		ArrowRange = 60,
		ArrowSize = Vector2.new(40, 40),
		ArrowOffset = Vector3.new(0, 4, 0),
		ArrowText = "▼",
		KioskZone = 1,
		ShardTag = "Shard",
		KioskTag = "UpgradeKiosk",
		AttributePoll = 0.1,
	},

	WorldJuice = {
		PadPulsePeriod = 1.2, PadPulseMax = 0.25, PadMatchDistance = 2,
		BurstCount = 30, BurstSpeed = NumberRange.new(12, 20), BurstLifetime = NumberRange.new(0.6),
		BurstSpread = 180, BurstCleanup = 2,
		RingThickness = 0.3, RingFrom = 14, RingTo = 30, RingTime = 0.4, RingStartTransparency = 0.3,
		KioskText = "⚡ UPGRADES", KioskBillboardSize = UDim2.fromScale(10, 2.5), -- scale = studs
		KioskBaseOffset = 3, -- studs above the kiosk top
		KioskBobAmplitude = 0.5, KioskBobPeriod = 2,
		GatePulsePeriod = 0.8,
	},

	EdgeWarn = {
		WarnDist = 14, MaxOpacity = 0.45, CheckInterval = 0.05, Color = Color3.fromHex("#FF4D5E"),
		ClearUntil = 0.35, RayLength = 10, LerpSpeed = 8, PulsePeriod = 0.4,
		PulseMin = 0.85, PulseDepth = 0.15, HideBelow = 0.01,
		VerticalRotation = 90, HorizontalRotation = 0,
	},

	ZoneIntro = {
		TitleSize = 64, SubSize = 30, MultSize = 40, Hold = 2.2, InTime = 0.3, OutTime = 0.4, PopScale = 1.3,
		ChipSize = Vector2.new(150, 30), ChipGap = 10, Sound = "zone_enter_sting", GuiName = "ZoneIntro", DisplayOrder = 8,
	},

	RiderUi = {
		Size = Vector2.new(170, 44), Gap = 10, BarHeight = 6, PopScale = 1.2, PopTime = 0.2, Fade = 0.2,
		StepSound = "rider_step", MaxSound = "rider_max", LostSound = "rider_lost", StepPitchPerX = 0.4,
		LostHold = 0.8, ShakeOffset = 6, ShakeTime = 0.4, GlyphPulseHz = 2, GuiName = "RiderUi", DisplayOrder = 9,
		StrokeBase = 2, StrokePulse = 5, StrokePulseTime = 0.35,
		GlyphPulseTransparency = 0.8,
		ShakeCycles = 4, PadX = 4, BarBgTransparency = 0.5, BarBgColor = Color3.new(0, 0, 0), ColorMid = 0.5,
	},

	Compass = { Size = 64, EdgeMargin = 70, LiftStuds = 20, DistTextSize = 18, Glyph = "➤", Fade = 0.2, GuiName = "StormCompass", DisplayOrder = 7, DownDeg = 90, DistPad = 6, StrokeThickness = 2,
		LabelHalfWidth = 90, ClearGap = 12 }, -- LabelHalfWidth: half of the "STORM ... studs" label; ClearGap: min gap to the side column / top HUD

	ZoneMood = {
		FollowOffset = Vector3.new(0, 14, 0), BoxSize = Vector3.new(90, 1, 90), Fade = 1.5,
		[1] = {
			Texture = "sparkle_particle", Color = Color3.fromHex("#FFF6B0"), Rate = 6,
			Lifetime = NumberRange.new(5, 8), Speed = NumberRange.new(0.5, 1.5), Size = 0.35,
			Accel = Vector3.new(0.6, -0.4, 0), LightEmission = 0.4,
			AtmoColor = Color3.fromHex("#BFD9FF"), AtmoDecay = Color3.fromHex("#FFC9A8"), AtmoDensity = 0.32,
		},
		[2] = {
			Texture = "", Color = Color3.fromHex("#FF9A4D"), Rate = 10,
			Lifetime = NumberRange.new(3, 5), Speed = NumberRange.new(1, 3), Size = 0.25,
			Accel = Vector3.new(1.5, 0.8, 0), LightEmission = 0.8,
			AtmoColor = Color3.fromHex("#FFD2A8"), AtmoDecay = Color3.fromHex("#C9733A"), AtmoDensity = 0.36,
		},
		[3] = {
			Texture = "snow_particle", Color = Color3.fromHex("#FFFFFF"), Rate = 18,
			Lifetime = NumberRange.new(4, 6), Speed = NumberRange.new(2, 4), Size = 0.3,
			Accel = Vector3.new(1, -6, 0), LightEmission = 0.2,
			AtmoColor = Color3.fromHex("#E6F4FF"), AtmoDecay = Color3.fromHex("#BFE9FF"), AtmoDensity = 0.3,
		},
		[4] = {
			Texture = "sparkle_particle", Color = Color3.fromHex("#FF7BD5"), Rate = 15,
			Lifetime = NumberRange.new(2, 4), Speed = NumberRange.new(0.5, 2), Size = 0.4,
			Accel = Vector3.new(0, 0.8, 0), LightEmission = 1,
			AtmoColor = Color3.fromHex("#D9B8FF"), AtmoDecay = Color3.fromHex("#FF7BD5"), AtmoDensity = 0.34,
		},
	},
}

return Config
