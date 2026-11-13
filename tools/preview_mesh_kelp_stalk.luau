-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of kelp_stalk in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick kelp_stalk=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://106149942675129", tex = "rbxassetid://111541180630174", size = Vector3.new(4, 6.8662, 3.0923), cf = CFrame.new(0.0088367, -0.0035686, -0.0072784, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://79911354855822", tex = "rbxassetid://126215712356842", size = Vector3.new(4, 7.4315, 3.1128), cf = CFrame.new(0.0073528, -0.0094604, 0.0087204, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "kelp_stalk_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of kelp_stalk")
