-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of lighthouse in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick lighthouse=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://128706767058586", tex = "rbxassetid://137142267801821", size = Vector3.new(15.722, 33.793, 16), cf = CFrame.new(-0.016449, -0.049435, -0.055756, -0.89184, 0, 0.45235, 0, 1, 0, -0.45235, 0, -0.89184) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://107078490094174", tex = "rbxassetid://114335225884014", size = Vector3.new(14.957, 27.987, 16), cf = CFrame.new(0.018692, -0.054081, -0.081024, -0.89184, 0, 0.45235, 0, 1, 0, -0.45235, 0, -0.89184) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://88008571282159", tex = "rbxassetid://85052715625477", size = Vector3.new(15.819, 34.79, 16), cf = CFrame.new(-0.00026703, -0.040306, -0.044876, -0.89184, 0, 0.45235, 0, 1, 0, -0.45235, 0, -0.89184) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "lighthouse_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of lighthouse")
