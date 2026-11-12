-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of sand_wet as a 30x30 slab.
-- Look at Workspace.MaterialPreview (select it, press F), pick the best, then: python orchestrate.py materials --pick sand_wet=<index>
-- Afterwards delete Workspace.MaterialPreview and the preview_* variants in MaterialService.
local MS = game:GetService("MaterialService")
local folder = workspace:FindFirstChild("MaterialPreview") or Instance.new("Folder")
folder.Name = "MaterialPreview"
folder.Parent = workspace
local base = Enum.Material.Sand
local cands = {
	{ index = 0, color = "rbxassetid://122349518071357", normal = "rbxassetid://96207848099668", rough = "rbxassetid://119112849372302", metal = "rbxassetid://84638627746395" },
	{ index = 1, color = "rbxassetid://80593554304417", normal = "rbxassetid://129100114488580", rough = "rbxassetid://117553071112709", metal = "rbxassetid://93275341760748" },
	{ index = 2, color = "rbxassetid://73287552213848", normal = "rbxassetid://93661526472583", rough = "rbxassetid://100737911174181", metal = "rbxassetid://137736745875817" },
	{ index = 3, color = "rbxassetid://126440701672013", normal = "rbxassetid://73438929657445", rough = "rbxassetid://81762343517021", metal = "rbxassetid://128055265041492" }
}
for i, c in cands do
	local v = Instance.new("MaterialVariant")
	v.Name = "preview_sand_wet_" .. c.index
	v.BaseMaterial = base
	v.StudsPerTile = 10
	v.MaterialPattern = Enum.MaterialPattern.Organic
	if c.color then v.ColorMap = c.color end
	if c.normal then v.NormalMap = c.normal end
	if c.rough then v.RoughnessMap = c.rough end
	if c.metal then v.MetalnessMap = c.metal end
	v.Parent = MS
	local p = Instance.new("Part")
	p.Name = "sand_wet_" .. c.index
	p.Anchored = true
	p.Size = Vector3.new(30, 1, 30)
	p.Position = Vector3.new((i - 1) * 34, 30, 0)
	p.Material = base
	p.MaterialVariant = v.Name
	p.Parent = folder
end
print("MaterialPreview: " .. #cands .. " slab(s) for sand_wet")
