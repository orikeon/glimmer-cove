-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of palm_tree in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick palm_tree=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://132020472344029", tex = "rbxassetid://130674986838389", size = Vector3.new(2.0174, 7.2645, 2.3531), cf = CFrame.new(0.015174, -1.2997, 0.21796, 1, 0, 0, 0, 1, 0, 0, 0, 1) },
		{ mesh = "rbxassetid://131443408878310", tex = "rbxassetid://105629412282097", size = Vector3.new(9, 3.9271, 8.8805), cf = CFrame.new(0.014022, 2.9491, 0.010287, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://76966826616206", tex = "rbxassetid://119071747718740", size = Vector3.new(8.9865, 8.3225, 9), cf = CFrame.new(0.013748, -0.016181, 0.0082483, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://96279374395917", tex = "rbxassetid://103190493180670", size = Vector3.new(8.9539, 9.5201, 9), cf = CFrame.new(0.0097885, -0.012705, 0.008624, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "palm_tree_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of palm_tree")
