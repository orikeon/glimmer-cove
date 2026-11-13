-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of glim_puff in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick glim_puff=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://70730862016297", tex = "rbxassetid://90091264044774", size = Vector3.new(3.1376, 2.8045, 3.2), cf = CFrame.new(0.0018272, -0.0014572, -0.00034165, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://118299476823341", tex = "rbxassetid://138660194744886", size = Vector3.new(3.0968, 3, 1.2384), cf = CFrame.new(0.0023737, -0.0038452, 0.0045919, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://131233183060539", tex = "rbxassetid://93001906385719", size = Vector3.new(3.2, 2.9467, 1.1467), cf = CFrame.new(0.0023737, -0.0050774, 0.0032902, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "glim_puff_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of glim_puff")
