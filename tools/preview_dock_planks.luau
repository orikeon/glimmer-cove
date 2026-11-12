-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of dock_planks as a 30x30 slab.
-- Look at Workspace.MaterialPreview (select it, press F), pick the best, then: python orchestrate.py materials --pick dock_planks=<index>
-- Afterwards delete Workspace.MaterialPreview and the preview_* variants in MaterialService.
local MS = game:GetService("MaterialService")
local folder = workspace:FindFirstChild("MaterialPreview") or Instance.new("Folder")
folder.Name = "MaterialPreview"
folder.Parent = workspace
local base = Enum.Material.WoodPlanks
local cands = {
	{ index = 0, color = "rbxassetid://89997850413010", normal = "rbxassetid://98150160239864", rough = "rbxassetid://132692714486493", metal = "rbxassetid://76922939726937" },
	{ index = 1, color = "rbxassetid://78755242642777", normal = "rbxassetid://119551602692776", rough = "rbxassetid://84744374017500", metal = "rbxassetid://109343275326889" },
	{ index = 2, color = "rbxassetid://104785576608278", normal = "rbxassetid://135471808668190", rough = "rbxassetid://84275946713812", metal = "rbxassetid://90581633508561" },
	{ index = 3, color = "rbxassetid://132959868245923", normal = "rbxassetid://103941406575856", rough = "rbxassetid://122708775738972", metal = "rbxassetid://127822654575423" }
}
for i, c in cands do
	local v = Instance.new("MaterialVariant")
	v.Name = "preview_dock_planks_" .. c.index
	v.BaseMaterial = base
	v.StudsPerTile = 10
	v.MaterialPattern = Enum.MaterialPattern.Regular
	if c.color then v.ColorMap = c.color end
	if c.normal then v.NormalMap = c.normal end
	if c.rough then v.RoughnessMap = c.rough end
	if c.metal then v.MetalnessMap = c.metal end
	v.Parent = MS
	local p = Instance.new("Part")
	p.Name = "dock_planks_" .. c.index
	p.Anchored = true
	p.Size = Vector3.new(30, 1, 30)
	p.Position = Vector3.new((i - 1) * 34, 30, 0)
	p.Material = base
	p.MaterialVariant = v.Name
	p.Parent = folder
end
print("MaterialPreview: " .. #cands .. " slab(s) for dock_planks")
