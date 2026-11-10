--!strict
print("[Loading] started")

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContentProvider = game:GetService("ContentProvider")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

-- NOTE: Defaults mirror Config.Loading so the screen can be built on the very first frame, before
-- Config has replicated. Timing values are overridden from Config.Loading once it is available.
local DEFAULTS: { [string]: any } = {
	MaxSeconds = 15,
	MinVisibleSeconds = 1.5,
	FadeTime = 0.5,
	PreloadShare = 0.6,
	SpawnShare = 0.25,
	HudShare = 0.15,
	PreloadPendingFactor = 0.5,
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
	local okCfg, cfgLoading = pcall(function()
		local shared = ReplicatedStorage:WaitForChild("Shared", L.ConfigWait)
		local module = if shared then shared:WaitForChild("Config", L.ConfigWait) else nil
		if not module then
			return nil
		end
		local cfg: any = require(module)
		return cfg.Loading
	end)
	if okCfg and type(cfgLoading) == "table" then
		for key, value in cfgLoading do
			L[key] = value
		end
		bg.BackgroundColor3 = L.Background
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

	local barConn = RunService.RenderStepped:Connect(function(dt)
		local shown = fill.Size.X.Scale
		local target = math.min(progress, L.BarCap)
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
			local meshes = shared:FindFirstChild("Meshes")
			if meshes then
				local M = require(meshes)
				for _, info in M do
					for _, part in info.Parts do
						add(part.Key, { "_mesh", "_texture" })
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

	local serverReadyLogged = false
	while os.clock() - startTime < MAX_SECONDS do
		local extra = 0
		local spawned = spawnReady()
		if spawned then
			extra += L.SpawnShare
		end
		local hud = hudReady()
		if hud then
			extra += L.HudShare
		end
		setProgress(PRELOAD_SHARE * (if preloadDone then 1 else L.PreloadPendingFactor) + extra)
		if spawned and hud and not serverReadyLogged then
			serverReadyLogged = true
			print("[Loading] server ready")
		end
		if preloadDone and spawned and hud and os.clock() - startTime >= MIN_VISIBLE then
			break
		end
		task.wait(L.Poll)
	end
	if not serverReadyLogged then
		warn("[Loading] server ready signal timed out; hiding anyway")
	end

	setProgress(1)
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
