-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of dock_planks as a 30x30 slab.
-- Look at Workspace.MaterialPreview (select it, press F), pick the best, then: python orchestrate.py materials --pick dock_planks=<index>
-- Afterwards delete Workspace.MaterialPreview and the preview_* variants in MaterialService.
local MS = game:GetService("MaterialService")
local folder = workspace:FindFirstChild("MaterialPreview") or Instance.new("Folder")
folder.Name = "MaterialPreview"
folder.Parent = workspace
local base = Enum.Material.WoodPlanks
local cands = {
	{ index = 0, color = "rbxassetid://98759638382328", normal = "rbxassetid://121759246128503", rough = "rbxassetid://103565596966614", metal = "rbxassetid://104635912767612" },
	{ index = 1, color = "rbxassetid://97239367594746", normal = "rbxassetid://109077133903566", rough = "rbxassetid://112657795100056", metal = "rbxassetid://99142262693028" },
	{ index = 2, color = "rbxassetid://135452876943014", normal = "rbxassetid://79338664397513", rough = "rbxassetid://135730042304182", metal = "rbxassetid://79356357027718" },
	{ index = 3, color = "rbxassetid://119814841005976", normal = "rbxassetid://130405896221024", rough = "rbxassetid://139435761207680", metal = "rbxassetid://73725278875211" }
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
