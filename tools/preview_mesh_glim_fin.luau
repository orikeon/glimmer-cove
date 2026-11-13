-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of glim_fin in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick glim_fin=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://125918471131145", tex = "rbxassetid://118946825265894", size = Vector3.new(2.6, 2.8202, 3.0472), cf = CFrame.new(0.0051613, -0.0027847, 0.0015755, 1, 0, 2.9802e-08, 0, 1, 0, 2.9802e-08, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://131771256891128", tex = "rbxassetid://86681300103968", size = Vector3.new(2.6, 2.8018, 2.1775), cf = CFrame.new(0.0037537, -0.0033007, 0.0022316, 1, 0, 2.9802e-08, 0, 1, 0, 2.9802e-08, 0, 1) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://82047332311298", tex = "rbxassetid://104476809739018", size = Vector3.new(2.6, 2.3987, 2.5448), cf = CFrame.new(0.0029945, -0.0038128, -0.0020027, 1, 0, 2.9802e-08, 0, 1, 0, 2.9802e-08, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "glim_fin_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of glim_fin")
