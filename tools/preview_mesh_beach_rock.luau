-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of beach_rock in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick beach_rock=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://79648876242194", tex = "rbxassetid://90072610068694", size = Vector3.new(5.1211, 4, 5.102), cf = CFrame.new(0.005352, -0.0047374, 0.0090103, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://78501817417955", tex = "rbxassetid://87493480869990", size = Vector3.new(5.2263, 4, 5.2334), cf = CFrame.new(0.0043545, -0.0037727, 0.0065498, 1, 0, 0, 0, 1, 0, 0, 0, 1) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "beach_rock_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of beach_rock")
