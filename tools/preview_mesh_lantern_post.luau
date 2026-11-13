-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of lantern_post in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick lantern_post=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://124180714060547", tex = "rbxassetid://107002576373612", size = Vector3.new(1.0856, 5.1959, 2.4), cf = CFrame.new(0.0045424, -0.0060492, 0.0096321, 1, 0, 2.9802e-08, 0, 1, 0, 2.9802e-08, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://97038647491137", tex = "rbxassetid://74024475518178", size = Vector3.new(2.0132, 7, 0.92322), cf = CFrame.new(0.0045462, -0.010992, 0.0052795, 1, 0, 2.9802e-08, 0, 1, 0, 2.9802e-08, 0, 1) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://70562003071904", tex = "rbxassetid://79338623567702", size = Vector3.new(1.9798, 3.0671, 2.4), cf = CFrame.new(0.003109, -0.0033913, 0.0014629, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "lantern_post_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of lantern_post")
