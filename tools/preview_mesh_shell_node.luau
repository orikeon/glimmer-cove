-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of shell_node in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick shell_node=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://100135737604989", tex = "rbxassetid://81898646239322", size = Vector3.new(2.2537, 2, 2.2989), cf = CFrame.new(0.00094414, -0.0034142, 0.005249, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://83916675640077", tex = "rbxassetid://106966326682204", size = Vector3.new(2.214, 2, 1.5023), cf = CFrame.new(0.0021992, -0.0031319, 0.0021553, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "shell_node_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of shell_node")
