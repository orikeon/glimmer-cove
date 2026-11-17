--!strict
print("[Loading] started")

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local ContentProvider = game:GetService("ContentProvider")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

-- NOTE: Defaults mirror Config.Loading so the screen can be built on the very first frame, before
-- Config has replicated. Timing values are overridden from Config.Loading once it is available.
local DEFAULTS: { [string]: any } = {
	MaxSeconds = 20,
	MinVisibleSeconds = 1.5,
	FadeTime = 0.5,
	PreloadShare = 0.3,
	SpawnShare = 0.15,
	StreamShare = 0.2,
	NearShare = 0.25,
	HudShare = 0.1,
	StreamMaxSeconds = 12,
	StreamTimeout = 8,
	NearRadius = 160,
	HubReadyAttr = "HubDecorReady",
	HubReadyWait = 10,
	WorldRootName = "World",
	HubDecorTag = "HubDecor",
	PropMatchRadius = 6,
	NearPropsFrac = 0.5,
	StreamRequestFrac = 0.5,
	PreloadPendingFactor = 0.5,
	CoverTransparency = 0.03,
	WarmupSeconds = 1.5,
	BarCap = 0.97,
	BarEaseSpeed = 8,
	Poll = 0.1,
	FinishHold = 0.15,
	FadeTail = 0.05,
	SharedWait = 10,
	AssetsWait = 5,
	ConfigWait = 5,
	DisplayOrder = 1000000,
	Background = Color3.fromHex("#17304A"),
	Accent = Color3.fromHex("#FFD86B"),
	Text = Color3.fromHex("#FFFFFF"),
	BarBack = Color3.fromHex("#0E2033"),
}

local TIPS = {
	"Low tide starts every ten minutes. Run out and flip shells!",
	"A full bucket pays a bonus when you bring it home.",
	"Your pool keeps making pearls while you are away.",
	"Spring Tide opens the Sunken Shelf on the hour and the half hour.",
	"Different Glims come out at high tide and at night.",
}

local function run()
	local startTime = os.clock()
	local L: { [string]: any } = table.clone(DEFAULTS)

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	-- Build the screen immediately ------------------------------------------
	local gui = Instance.new("ScreenGui")
	gui.Name = "LoadingScreen"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = L.DisplayOrder
	gui.Parent = playerGui

	local bg = Instance.new("Frame")
	bg.Name = "Background"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = L.Background
	-- Not fully opaque (T131): a fully opaque fullscreen cover lets the engine skip drawing the 3D world behind it.
	bg.BackgroundTransparency = L.CoverTransparency
	bg.BorderSizePixel = 0
	bg.Active = false -- never sink input
	bg.Parent = gui

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Position = UDim2.fromScale(0.5, 0.38)
	title.Size = UDim2.fromScale(0.8, 0.16)
	title.BackgroundTransparency = 1
	title.BorderSizePixel = 0
	title.Font = Enum.Font.FredokaOne
	title.Text = "Glimmer Cove"
	title.TextColor3 = L.Accent
	title.TextScaled = true
	title.Parent = bg
	local titleLimit = Instance.new("UITextSizeConstraint")
	titleLimit.MaxTextSize = 64
	titleLimit.MinTextSize = 16
	titleLimit.Parent = title

	local barBack = Instance.new("Frame")
	barBack.Name = "BarBack"
	barBack.AnchorPoint = Vector2.new(0.5, 0.5)
	barBack.Position = UDim2.fromScale(0.5, 0.55)
	barBack.Size = UDim2.fromScale(0.5, 0.03)
	barBack.BackgroundColor3 = L.BarBack
	barBack.BorderSizePixel = 0
	barBack.Parent = bg
	local backCorner = Instance.new("UICorner")
	backCorner.CornerRadius = UDim.new(0.5, 0)
	backCorner.Parent = barBack
	local barLimit = Instance.new("UISizeConstraint")
	barLimit.MinSize = Vector2.new(160, 10)
	barLimit.MaxSize = Vector2.new(520, 24)
	barLimit.Parent = barBack

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = L.Accent
	fill.BorderSizePixel = 0
	fill.Parent = barBack
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0.5, 0)
	fillCorner.Parent = fill

	local tip = Instance.new("TextLabel")
	tip.Name = "Tip"
	tip.AnchorPoint = Vector2.new(0.5, 0.5)
	tip.Position = UDim2.fromScale(0.5, 0.65)
	tip.Size = UDim2.fromScale(0.7, 0.06)
	tip.BackgroundTransparency = 1
	tip.BorderSizePixel = 0
	tip.Font = Enum.Font.FredokaOne
	tip.Text = TIPS[math.random(1, #TIPS)]
	tip.TextColor3 = L.Text
	tip.TextTransparency = 0.2
	tip.TextScaled = true
	tip.TextWrapped = true
	tip.Parent = bg
	local tipLimit = Instance.new("UITextSizeConstraint")
	tipLimit.MaxTextSize = 24
	tipLimit.MinTextSize = 10
	tipLimit.Parent = tip

	-- Only now is it safe to drop Roblox's default screen: ours is already covering it.
	pcall(function()
		ReplicatedFirst:RemoveDefaultLoadingScreen()
	end)
	print("[Loading] screen shown")

	-- Optional Config override (timing/colours) -------------------------------
	-- Also reads where the hub props must stand (Config.World Palms/Lanterns/Rocks, T130). Without Config the list
	-- stays empty and the props wait is skipped.
	local hubPropPositions: { Vector3 } = {}
	local okCfg, cfgLoading = pcall(function()
		local shared = ReplicatedStorage:WaitForChild("Shared", L.ConfigWait)
		local module = if shared then shared:WaitForChild("Config", L.ConfigWait) else nil
		if not module then
			return nil
		end
		local cfg: any = require(module)
		local world = cfg.World
		if type(world) == "table" then
			for _, list in { world.Palms, world.Lanterns, world.Rocks } do
				if type(list) == "table" then
					for _, position in list do
						if typeof(position) == "Vector3" then
							table.insert(hubPropPositions, position)
						end
					end
				end
			end
		end
		return cfg.Loading
	end)
	if okCfg and type(cfgLoading) == "table" then
		for key, value in cfgLoading do
			L[key] = value
		end
		bg.BackgroundColor3 = L.Background
		bg.BackgroundTransparency = L.CoverTransparency
		title.TextColor3 = L.Accent
		barBack.BackgroundColor3 = L.BarBack
		fill.BackgroundColor3 = L.Accent
		tip.TextColor3 = L.Text
	else
		warn("[Loading] Config.Loading unavailable; using built-in defaults")
	end

	local MAX_SECONDS: number = L.MaxSeconds
	local MIN_VISIBLE: number = L.MinVisibleSeconds
	local FADE_TIME: number = L.FadeTime
	local PRELOAD_SHARE: number = L.PreloadShare

	-- Progress ---------------------------------------------------------------
	local progress = 0
	local function setProgress(p: number)
		progress = math.max(progress, math.clamp(p, 0, 1))
	end

	-- 0..1 through the render warm-up (T131): lifts the bar ceiling from BarCap to 1.
	local warmAlpha = 0
	local barConn = RunService.RenderStepped:Connect(function(dt)
		local shown = fill.Size.X.Scale
		local target = math.min(progress, L.BarCap + (1 - L.BarCap) * warmAlpha)
		fill.Size = UDim2.fromScale(shown + (target - shown) * math.min(1, dt * L.BarEaseSpeed), 1)
	end)

	-- Preload key assets (optional: Assets IDs may be empty).
	local preloadDone = false
	task.spawn(function()
		local ok = pcall(function()
			local shared = ReplicatedStorage:WaitForChild("Shared", L.SharedWait)
			if not shared then
				return
			end
			local Assets = require(shared:WaitForChild("Assets", L.AssetsWait))
			local ids: { string } = {}
			local function add(key: string, suffixes: { string })
				for _, suffix in suffixes do
					local id = Assets.get(key .. suffix)
					if id then
						table.insert(ids, id)
					end
				end
			end
			-- Only image ids go in as strings: a string is loaded as an image, so mesh ids (<Key>_mesh) would fail
			-- with 'Asset type does not match'. Meshes are preloaded later through MeshPart instances near spawn.
			local meshes = shared:FindFirstChild("Meshes")
			if meshes then
				local M = require(meshes)
				for _, info in M do
					for _, part in info.Parts do
						add(part.Key, { "_texture" })
					end
				end
			end
			local materials = shared:FindFirstChild("Materials")
			if materials then
				local Mat = require(materials)
				for name in Mat do
					add(name, { "_color", "_normal" })
				end
			end
			if #ids == 0 then
				return
			end
			local done = 0
			local list: { any } = {}
			for _, id in ids do
				table.insert(list, id)
			end
			ContentProvider:PreloadAsync(list, function()
				done += 1
				setProgress(PRELOAD_SHARE * done / #ids)
			end)
		end)
		if not ok then
			warn("[Loading] preload skipped")
		end
		setProgress(PRELOAD_SHARE)
		preloadDone = true
		print("[Loading] preload done")
	end)

	-- Wait for server spawn signal + HUD --------------------------------------
	-- The server sets the "SpawnReady" attribute on the Player. Attributes persist, so reading it
	-- here is replay-safe even if the server set it before this script connected.
	local function hudReady(): boolean
		return playerGui:FindFirstChild("HUD") ~= nil
	end

	local function spawnReady(): boolean
		local character = player.Character
		return player:GetAttribute("SpawnReady") == true
			and character ~= nil
			and character:FindFirstChild("HumanoidRootPart") ~= nil
	end

	-- Stream the world around the spawn + wait for the hub props + preload nearby meshes (T129, T130) --------------
	-- Runs once after SpawnReady: hub decor flag -> stream request -> tagged props at their Config positions ->
	-- preload by instance -> content queue drained. Every wait inside is bounded by the deadline (StreamMaxSeconds
	-- after SpawnReady) and by the global MaxSeconds; the main loop stops waiting at either cap.
	local streamStart: number? = nil
	local streamFrac = 0
	local nearFrac = 0
	local streamStepsDone = false

	local function fmt(seconds: number): string
		return string.format("%.1f", seconds)
	end

	local function startStreamSteps()
		local began = os.clock()
		streamStart = began
		local deadline = math.min(began + L.StreamMaxSeconds, startTime + MAX_SECONDS)
		local function remaining(): number
			return math.max(0, deadline - os.clock())
		end

		local function rootPosition(): Vector3?
			local character = player.Character
			local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
			if root and root:IsA("BasePart") then
				return root.Position
			end
			return nil
		end

		local function streamAround(): string
			local position = rootPosition()
			if not position then
				return "error"
			end
			local timeout = math.min(L.StreamTimeout, remaining())
			if timeout <= 0 then
				return "timeout"
			end
			local t0 = os.clock()
			local ok = pcall(function()
				player:RequestStreamAroundAsync(position, timeout)
			end)
			if not ok then
				return "error"
			end
			-- NOTE: RequestStreamAroundAsync returns no status; reaching the timeout counts as "timeout".
			return if os.clock() - t0 >= timeout then "timeout" else "ok"
		end

		task.spawn(function()
			local ok, err = pcall(function()
				-- (a) Wait for the server to finish hub decor (bounded by HubReadyWait and the stream cap).
				local h0 = os.clock()
				local hubDeadline = math.min(h0 + L.HubReadyWait, deadline)
				while Workspace:GetAttribute(L.HubReadyAttr) ~= true and os.clock() < hubDeadline do
					task.wait(L.Poll)
				end
				local hubReady = Workspace:GetAttribute(L.HubReadyAttr) == true
				print(`[Loading] hub decor ready: {if hubReady then "yes" else "timeout"} in {fmt(os.clock() - h0)}s`)
				streamFrac = L.StreamRequestFrac

				-- (b) THEN one stream request around the character, now that the props exist on the server.
				local t0 = os.clock()
				local result = streamAround()
				print(`[Loading] stream around spawn: {result} in {fmt(os.clock() - t0)}s`)
				streamFrac = 1

				-- (c) Expected hub props: Config.World positions within NearRadius (horizontal) of the character.
				-- Players spawning at their plot, far from the hub, get an empty list and skip (d).
				local position = rootPosition()
				local function flat(v: Vector3): Vector3
					return Vector3.new(v.X, 0, v.Z)
				end
				local expected: { Vector3 } = {}
				if position then
					local here = flat(position)
					for _, p in hubPropPositions do
						if (flat(p) - here).Magnitude <= L.NearRadius then
							table.insert(expected, flat(p))
						end
					end
				end

				-- (d) Poll until a HubDecor-tagged (Atomic, so complete) model stands at every expected position.
				-- NOTE: matched horizontally: a mesh prop's pivot is its bounding-box centre, half its height above
				-- the Config position, which for a tall palm is more than PropMatchRadius in 3D.
				local matched: { [Model]: boolean } = {}
				local function countArrived(): number
					local models: { Model } = {}
					for _, inst in CollectionService:GetTagged(L.HubDecorTag) do
						if inst:IsA("Model") then
							table.insert(models, inst)
						end
					end
					local arrived = 0
					for _, p in expected do
						for _, model in models do
							if (flat(model:GetPivot().Position) - p).Magnitude <= L.PropMatchRadius then
								arrived += 1
								matched[model] = true
								break
							end
						end
					end
					return arrived
				end
				local expectedCount = #expected
				local p0 = os.clock()
				local arrived = countArrived()
				while arrived < expectedCount and remaining() > 0 do
					nearFrac = L.NearPropsFrac * arrived / expectedCount
					task.wait(L.Poll)
					arrived = countArrived()
				end
				nearFrac = L.NearPropsFrac
				print(`[Loading] hub props near spawn: arrived {arrived}/{expectedCount} in {fmt(os.clock() - p0)}s`)

				-- (e) Preload by instance: every BasePart of the arrived props + other near mesh/texture parts (T129).
				position = rootPosition() or position
				local targets: { Instance } = {}
				local seen: { [Instance]: boolean } = {}
				local function addTarget(inst: Instance)
					if not seen[inst] then
						seen[inst] = true
						table.insert(targets, inst)
					end
				end
				for model in matched do
					for _, inst in model:GetDescendants() do
						if inst:IsA("BasePart") then
							addTarget(inst)
						end
					end
				end
				-- World folder replicates; wait for it, bounded by StreamMaxSeconds / MaxSeconds.
				local worldWait = remaining()
				local worldRoot = if worldWait > 0
					then Workspace:WaitForChild(L.WorldRootName, worldWait)
					else Workspace:FindFirstChild(L.WorldRootName)
				if position and worldRoot then
					for _, inst in worldRoot:GetDescendants() do
						if inst:IsA("BasePart") and not seen[inst] and (inst.Position - position).Magnitude <= L.NearRadius then
							local keep = false
							if inst:IsA("MeshPart") then
								keep = inst.MeshId ~= "" or inst.TextureID ~= ""
							end
							if not keep then
								keep = inst:FindFirstChildWhichIsA("SurfaceAppearance") ~= nil
									or inst:FindFirstChildWhichIsA("Decal") ~= nil
							end
							if keep then
								addTarget(inst)
							end
						end
					end
				end
				local n = #targets
				local q0 = os.clock()
				local preloadTimedOut = false
				if n > 0 then
					-- PreloadAsync has no timeout of its own, so race it against the stream deadline: the call runs
					-- in its own thread and we stop waiting once remaining() hits 0 (StreamMaxSeconds after
					-- SpawnReady, never past MaxSeconds).
					-- NOTE: the engine call cannot be cancelled; after the deadline it may keep downloading in the
					-- background (harmless, the cache just keeps filling). Its late callbacks are ignored.
					local done = 0
					local finished = false
					local abandoned = false
					task.spawn(function()
						local preloadOk = pcall(function()
							ContentProvider:PreloadAsync(targets, function()
								if abandoned then
									return
								end
								done += 1
								nearFrac = L.NearPropsFrac + (1 - L.NearPropsFrac) * math.min(1, done / n)
							end)
						end)
						if not preloadOk and not abandoned then
							warn("[Loading] near preload failed")
						end
						finished = true
					end)
					while not finished and remaining() > 0 do
						task.wait(L.Poll)
					end
					if not finished then
						abandoned = true
						preloadTimedOut = true
					end
				end
				-- (f) Wait for the content request queue to drain (bounded by the same deadline).
				while ContentProvider.RequestQueueSize > 0 and remaining() > 0 do
					task.wait(L.Poll)
				end
				local drained = not preloadTimedOut and ContentProvider.RequestQueueSize == 0
				nearFrac = 1
				print(
					`[Loading] near preload: {n} instances, {if drained then "queue drained" else "timeout"} in {fmt(
						os.clock() - q0
					)}s`
				)
			end)
			if not ok then
				warn("[Loading] stream steps failed: " .. tostring(err))
			end
			streamFrac = 1
			nearFrac = 1
			streamStepsDone = true
		end)
	end

	local serverReadyLogged = false
	local streamCapWarned = false
	local exitReady = false
	while os.clock() - startTime < MAX_SECONDS do
		local extra = 0
		local spawned = spawnReady()
		if spawned then
			extra += L.SpawnShare
			if streamStart == nil then
				startStreamSteps()
			end
		end
		local hud = hudReady()
		if hud then
			extra += L.HudShare
		end

		local streamDone = false
		local began = streamStart
		if began then
			if streamStepsDone then
				streamDone = true
			elseif os.clock() - began >= L.StreamMaxSeconds then
				streamDone = true
				if not streamCapWarned then
					streamCapWarned = true
					warn(`[Loading] StreamMaxSeconds ({L.StreamMaxSeconds}s) reached; hiding without full stream/preload`)
				end
			end
		end
		if streamDone then
			extra += L.StreamShare + L.NearShare
		else
			extra += L.StreamShare * streamFrac + L.NearShare * nearFrac
		end

		setProgress(PRELOAD_SHARE * (if preloadDone then 1 else L.PreloadPendingFactor) + extra)
		if spawned and hud and not serverReadyLogged then
			serverReadyLogged = true
			print("[Loading] server ready")
		end
		if preloadDone and spawned and hud and streamDone and os.clock() - startTime >= MIN_VISIBLE then
			exitReady = true
			break
		end
		task.wait(L.Poll)
	end
	if not serverReadyLogged then
		warn("[Loading] server ready signal timed out; hiding anyway")
	end

	-- Render warm-up (T131) ------------------------------------------------------
	-- The cover is not fully opaque, so the 3D scene draws behind it; holding it a little longer lets mesh/texture
	-- GPU upload and LOD selection for the props near the spawn happen before the fade. Bounded by MaxSeconds.
	setProgress(1)
	local warmSeconds = 0
	if exitReady then
		warmSeconds = math.max(0, math.min(L.WarmupSeconds, MAX_SECONDS - (os.clock() - startTime)))
	end
	if warmSeconds > 0 then
		-- Make sure the camera looks at the player (only the subject; type and position stay untouched).
		pcall(function()
			local camera = Workspace.CurrentCamera
			local character = player.Character
			local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
			if camera and humanoid and camera.CameraSubject ~= humanoid then
				camera.CameraSubject = humanoid
			end
		end)
		local w0 = os.clock()
		while os.clock() - w0 < warmSeconds do
			warmAlpha = math.clamp((os.clock() - w0) / warmSeconds, 0, 1)
			task.wait(L.Poll)
		end
	end
	warmAlpha = 1
	print(`[Loading] warm-up {fmt(warmSeconds)}s (cover transparency {L.CoverTransparency})`)

	task.wait(L.FinishHold)
	barConn:Disconnect()
	fill.Size = UDim2.fromScale(1, 1)

	-- Fade out ----------------------------------------------------------------
	local info = TweenInfo.new(FADE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local tweens = {
		TweenService:Create(bg, info, { BackgroundTransparency = 1 }),
		TweenService:Create(title, info, { TextTransparency = 1 }),
		TweenService:Create(tip, info, { TextTransparency = 1 }),
		TweenService:Create(barBack, info, { BackgroundTransparency = 1 }),
		TweenService:Create(fill, info, { BackgroundTransparency = 1 }),
	}
	for _, t in tweens do
		t:Play()
	end
	task.wait(FADE_TIME + L.FadeTail)
	gui:Destroy()
	print("[Loading] hidden")
end

local ok, err = pcall(run)
if not ok then
	warn("[Loading] failed: " .. tostring(err))
	-- Never leave a stuck cover on screen if the body errored.
	pcall(function()
		ReplicatedFirst:RemoveDefaultLoadingScreen()
		local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
		local stuck = if pg then pg:FindFirstChild("LoadingScreen") else nil
		if stuck then
			stuck:Destroy()
		end
	end)
end
