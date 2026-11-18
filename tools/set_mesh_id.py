#!/usr/bin/env python3
"""Swap in a cleaned, re-uploaded mesh: new MeshId (and optionally size) for one part of a recorded mesh.

    python tools/set_mesh_id.py glim_blob body_geom 123456789
    python tools/set_mesh_id.py glim_blob body_geom 123456789 --size 2.2 3 2.17

Updates <name>__<part>_mesh in Assets.luau, drops the old texture id (the cleaned mesh has none), and
rewrites meshes.json + src/shared/Meshes.luau. `--size` is the `size_roblox` line printed by
tools/blender_clean_mesh.py (or the MeshPart.Size shown in Studio after the import).
"""
import argparse
import importlib.util
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from set_id import ROOT, read_json, remove_ids, set_one  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("name")
ap.add_argument("part")
ap.add_argument("mesh_id")
ap.add_argument("--size", nargs=3, type=float, default=None)
ap.add_argument("--keep-texture", action="store_true", help="textured mesh cleaned with --decimate-only: keep the recorded _texture id")
a = ap.parse_args()

meshes_path = ROOT / "meshes.json"
known = read_json(meshes_path)
if a.name not in known:
    sys.exit(f"{a.name!r} is not in meshes.json: generate it with `python orchestrate.py meshes` first")
parts = known[a.name]["parts"]
part = next((p for p in parts if p["name"] == a.part), None)
if part is None:
    sys.exit(f"no part {a.part!r} in {a.name}; have {[p['name'] for p in parts]}")

key = part["key"]
set_one(f"{key}_mesh", a.mesh_id)
# drop the stale texture id: the cleaned mesh has no UVs; Assets.luau markers hold one line per key
if not a.keep_texture:
    remove_ids([key + "_texture"])

if a.size:
    part["Size"] = a.size
    if len(parts) == 1:
        known[a.name]["BoundingBox"] = a.size
meshes_path.write_text(json.dumps(known, indent=2), encoding="utf-8")

spec = importlib.util.spec_from_file_location("orch", ROOT / "orchestrate.py")
orch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(orch)
orch.write_meshes_luau(known)
print(f"{a.name}/{a.part}: MeshId -> {a.mesh_id}" + (f", Size -> {a.size}" if a.size else "") + ". Meshes.luau rewritten.")
