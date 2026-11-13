"""Clean a generated mesh in Blender: weld overlapping shells, drop colours/UVs/materials, cut triangles.

    blender -b -P tools/blender_clean_mesh.py -- input.obj output.obj --tris 2000
    blender -b -P tools/blender_clean_mesh.py -- input.obj output.obj --tris 2000 --voxel-div 120 --smooth 8

TEXTURED meshes (shell_node, lighthouse, palm_tree, pearl_clam, coral_cluster, lantern_post, ...) must keep their UVs,
otherwise the generated texture no longer fits: use `--decimate-only` (no remesh, UVs kept) and then
`tools/set_mesh_id.py ... --keep-texture`.

Steps: import -> join -> remove materials/colour attributes/UVs -> voxel remesh (fuses intersecting
shells such as feet poking into the body into ONE closed surface) -> light smoothing -> decimate to the
triangle budget -> smooth shading -> export.

The object origin and the world position are NOT changed, so the part CFrame recorded in
meshes.json stays valid. Export uses the same default axes as the import, so a Studio .obj round-trips.
Prints the final triangle count and the size in Roblox axes (x, y, z) for tools/set_mesh_id.py.
"""
import sys

import bpy
import bmesh

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if len(argv) < 2:
    sys.exit("usage: blender -b -P blender_clean_mesh.py -- input.obj output.obj [--tris N] [--voxel-div N] [--smooth N] [--decimate-only]")
src, dst = argv[0], argv[1]


def opt(name: str, default: float) -> float:
    return float(argv[argv.index(name) + 1]) if name in argv else default


tris_budget = int(opt("--tris", 2000))
voxel_div = opt("--voxel-div", 100)  # voxel size = longest side / voxel_div; higher keeps thin parts (tuft) but needs more decimation
smooth_iter = int(opt("--smooth", 6))
decimate_only = "--decimate-only" in argv

bpy.ops.wm.read_factory_settings(use_empty=True)
if hasattr(bpy.ops.wm, "obj_import"):
    bpy.ops.wm.obj_import(filepath=src)
else:  # Blender < 3.2
    bpy.ops.import_scene.obj(filepath=src)

meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
if not meshes:
    sys.exit("no mesh objects in " + src)
bpy.ops.object.select_all(action="DESELECT")
for o in meshes:
    o.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
if len(meshes) > 1:
    bpy.ops.object.join()
obj = bpy.context.view_layer.objects.active

if decimate_only:
    # only drop exact duplicate vertices; do not remesh and keep UVs
    bm0 = bmesh.new()
    bm0.from_mesh(obj.data)
    bmesh.ops.remove_doubles(bm0, verts=bm0.verts[:], dist=1e-6)
    bm0.to_mesh(obj.data)
    bm0.free()
else:
    # the remesh result has no use for the original colours, UVs or materials
    obj.data.materials.clear()
    for attr in list(obj.data.color_attributes):
        obj.data.color_attributes.remove(attr)
    while obj.data.uv_layers:
        obj.data.uv_layers.remove(obj.data.uv_layers[0])

    dims = obj.dimensions
    longest = max(dims.x, dims.y, dims.z)
    obj.data.remesh_voxel_size = longest / voxel_div
    obj.data.remesh_voxel_adaptivity = 0.0
    bpy.ops.object.voxel_remesh()

if smooth_iter > 0 and not decimate_only:
    mod = obj.modifiers.new("smooth", "SMOOTH")
    mod.factor = 0.5
    mod.iterations = smooth_iter
    bpy.ops.object.modifier_apply(modifier=mod.name)

tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
if tris > tris_budget:
    dec = obj.modifiers.new("decimate", "DECIMATE")
    dec.ratio = tris_budget / tris
    if decimate_only:
        # Textured mesh: keep UV seam edges fixed so the collapse cannot tear the texture mapping apart.
        dec.delimit = {"UV"}
        dec.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier=dec.name)

bm = bmesh.new()
bm.from_mesh(obj.data)
bmesh.ops.triangulate(bm, faces=bm.faces[:])
bm.to_mesh(obj.data)
bm.free()
bpy.ops.object.shade_smooth()

bpy.ops.object.select_all(action="DESELECT")
obj.select_set(True)
if hasattr(bpy.ops.wm, "obj_export"):
    bpy.ops.wm.obj_export(filepath=dst, export_selected_objects=True, export_materials=False, export_uv=decimate_only)
else:
    bpy.ops.export_scene.obj(filepath=dst, use_selection=True, use_materials=False, use_uvs=decimate_only)

final = len(obj.data.polygons)  # triangulated above
d = obj.dimensions  # Blender is Z-up; Roblox is Y-up: size = (x, z, y)
print(f"RESULT triangles={final} size_roblox={d.x:.4f} {d.z:.4f} {d.y:.4f}")
