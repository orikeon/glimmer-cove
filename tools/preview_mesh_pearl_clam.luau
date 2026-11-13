-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of pearl_clam in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick pearl_clam=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://130786390347567", tex = "rbxassetid://84833336836396", size = Vector3.new(4.2552, 4, 4.0026), cf = CFrame.new(0.0036488, -0.00084066, -0.008503, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://81926721028267", tex = "rbxassetid://87190953279530", size = Vector3.new(4.2429, 4, 3.9064), cf = CFrame.new(0.0025883, -0.0047998, 0.0084763, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://73393106948412", tex = "rbxassetid://129934852196341", size = Vector3.new(4.1207, 4, 3.7357), cf = CFrame.new(0.00015068, -0.0061989, -0.0056572, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "pearl_clam_" .. c.index
	local origin = CFrame.new((i - 1) * 24, 10, 0)
	for _, p in c.parts do
		local ok, part = pcall(function()
			return AssetService:CreateMeshPartAsync(Content.fromUri(p.mesh))
		end)
		if ok and part then
			part.Anchored = true
			part.Size = p.size
			part.CFrame = origin * p.cf
			if p.tex then part.TextureID = p.tex end
			part.Parent = model
		else
			warn("candidate " .. c.index .. ": mesh failed to load " .. p.mesh)
		end
	end
	model.Parent = folder
end
print("MeshPreview: " .. #cands .. " candidate(s) of pearl_clam")
