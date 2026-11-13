-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of glim_blob in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick glim_blob=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://117663416726742", tex = "rbxassetid://112725818182128", size = Vector3.new(2.5549, 3, 2.0041), cf = CFrame.new(0.0022631, -0.0024481, 0.0031252, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://110579397927716", tex = "rbxassetid://77337831739173", size = Vector3.new(1.9892, 3, 1.4967), cf = CFrame.new(0.0037406, -0.0013657, 0.0029335, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://131821978837733", tex = "rbxassetid://120417625186809", size = Vector3.new(2.2009, 3, 2.1726), cf = CFrame.new(0.0035019, -0.0055676, 0.0021801, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "glim_blob_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of glim_blob")
