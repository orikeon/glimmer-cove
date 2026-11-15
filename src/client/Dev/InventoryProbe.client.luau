--!strict
-- Studio-only Inventory layout probe (T106). Inert in live servers. In Studio, set the attribute
-- Config.Panel.InvProbeAttr (default "DevInventoryProbe") to true on the LocalPlayer (e.g. from the command bar:
-- game.Players.LocalPlayer:SetAttribute("DevInventoryProbe", true)) to open the Config.Panel.InvProbePanel panel
-- with an Inventory of InvProbeCount fake items: glyph tiles (upgrades, tools, charms, decor), ghost tiles, style
-- swatches and glim viewports, some Dim, with badges, info lines and every action kind. Items are rebuilt every
-- InvProbeTick seconds with new badges so the setItems diff (no icon rebuild, scroll + selection kept) can be
-- eyeballed. Setting the attribute to false closes it. Use with Dev/LayoutProbe's viewport override for phones.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Lib = script.Parent.Parent:WaitForChild("Lib")
local Panel = require(Lib:WaitForChild("Panel"))
local Inventory = require(Lib:WaitForChild("Inventory"))
local ItemIcon = require(Lib:WaitForChild("ItemIcon"))
local Ui = require(Lib:WaitForChild("Ui"))

local P = Config.Panel
local T = P.InvProbeText
local TAG = "[InventoryProbe]"
local SWATCH_KINDS = { "Bubble", "Trail", "Title" }

type Source = { Id: string, Name: string, Line: string, Key: string, Draw: (holder: Frame) -> () }

-- Every source, grouped by icon kind, then merged round-robin so the first InvProbeCount cover every kind.
local function sources(): { Source }
	local upgrades: { Source } = {}
	for _, row in Config.Upgrades do
		table.insert(upgrades, {
			Id = row.Id,
			Name = row.Name,
			Line = row.Line,
			Key = "u_" .. row.Id,
			Draw = function(h: Frame)
				ItemIcon.glyph(h, ItemIcon.upgradeSpec(row.Id))
			end,
		})
	end
	local tools: { Source } = {}
	for _, row in Config.Tools do
		table.insert(tools, {
			Id = row.Id,
			Name = row.Name,
			Line = row.Line,
			Key = "t_" .. row.Id,
			Draw = function(h: Frame)
				ItemIcon.glyph(h, ItemIcon.toolSpec(row.Id, row.Family))
			end,
		})
	end
	local charms: { Source } = {}
	for _, row in Config.Charms do
		table.insert(charms, {
			Id = row.Id,
			Name = row.Name,
			Line = row.Line,
			Key = "c_" .. row.Id,
			Draw = function(h: Frame)
				ItemIcon.glyph(h, ItemIcon.charmSpec(row.Id))
			end,
		})
	end
	local decor: { Source } = {}
	for _, row in Config.Decor do
		table.insert(decor, {
			Id = row.Id,
			Name = row.Name,
			Line = row.Archetype,
			Key = "d_" .. row.Id,
			Draw = function(h: Frame)
				ItemIcon.glyph(h, ItemIcon.decorSpec(row.Archetype, row.Color), { Color2 = row.Color2 })
			end,
		})
	end
	local style: { Source } = {}
	for _, kind in SWATCH_KINDS do
		table.insert(style, {
			Id = "ghost_" .. kind,
			Name = kind,
			Line = kind,
			Key = "e_" .. kind,
			Draw = function(h: Frame)
				ItemIcon.glyph(h, ItemIcon.styleSlotSpec(kind), { Ghost = true })
			end,
		})
		table.insert(style, {
			Id = "swatch_" .. kind,
			Name = kind,
			Line = kind,
			Key = "s_" .. kind,
			Draw = function(h: Frame)
				ItemIcon.swatch(h, Ui.colors.Accent, Ui.colors.Good, kind)
			end,
		})
	end
	local glims: { Source } = {}
	for _, sp in Config.Glims.Species do
		table.insert(glims, {
			Id = sp.Id,
			Name = sp.Name,
			Line = sp.Id,
			Key = "g_" .. sp.Id,
			Draw = function(h: Frame)
				ItemIcon.glim(h, sp.Id)
			end,
		})
	end

	local groups = { upgrades, tools, charms, decor, style, glims }
	local merged: { Source } = {}
	local index = 1
	local added = true
	while added do
		added = false
		for _, g in groups do
			local src = g[index]
			if src then
				table.insert(merged, src)
				added = true
			end
		end
		index += 1
	end
	return merged
end

local function buildItems(all: { Source }, tick: number, close: () -> ()): { Inventory.Item }
	local items: { Inventory.Item } = {}
	for i = 1, math.min(P.InvProbeCount, #all) do
		local src = all[i]
		local dim = i % P.InvProbeDimEvery == 0
		table.insert(items, {
			Id = src.Id,
			Name = src.Name,
			IconKey = src.Key,
			DrawIcon = src.Draw,
			Badge = T.BadgePrefix .. tostring(i + tick),
			Dim = dim,
			Lines = { { Text = src.Line }, { Text = src.Id, Color = Ui.colors.Accent } },
			Actions = {
				{ Text = if dim then T.Disabled else T.Good, Kind = if dim then "disabled" else "good" },
				{ Text = T.Plain, Kind = "plain" },
				-- The 'bad' action closes the window (callers decide whether to close after their action).
				{ Text = T.Close, Kind = "bad", OnPress = close },
			},
		})
	end
	return items
end

local Player = Players.LocalPlayer
local current: Inventory.Handle? = nil

local function openProbe()
	local panel = Panel.find(P.InvProbePanel)
	if panel == nil then
		warn(`{TAG} panel {P.InvProbePanel} not found`)
		return
	end
	panel.open()
	local inv = Inventory.open(panel, { Title = T.Title, SortText = T.Sort, EmptyText = T.Empty })
	current = inv
	local all = sources()
	local tick = 0
	inv.setItems(buildItems(all, tick, inv.close))
	print(`{TAG} opened with {math.min(P.InvProbeCount, #all)} items`)
	task.spawn(function()
		while inv.isOpen() do
			task.wait(P.InvProbeTick)
			tick += 1
			if inv.isOpen() then
				inv.setItems(buildItems(all, tick, inv.close))
			end
		end
	end)
end

local function onAttr()
	local inv = current
	if Player:GetAttribute(P.InvProbeAttr) == true then
		if inv == nil or not inv.isOpen() then
			openProbe()
		end
	else
		if inv then
			inv.close()
		end
		current = nil
	end
end

Player:GetAttributeChangedSignal(P.InvProbeAttr):Connect(onAttr)
onAttr()
