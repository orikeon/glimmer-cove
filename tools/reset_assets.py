#!/usr/bin/env python3
"""Wipe generated textures/meshes and their recorded IDs. Dry run unless --yes.

    python tools/reset_assets.py --textures            # shows what would happen
    python tools/reset_assets.py --textures --yes      # does it
    python tools/reset_assets.py --textures --meshes --yes

Files are MOVED to assets_local/_trash_<timestamp>/ (nothing is hard-deleted), and the matching
`["name"] = "rbxassetid://..."` lines between IDS-BEGIN / IDS-END in src/shared/Assets.luau are removed
(only names of that kind in assets.json, so sound IDs stay).
"""
import argparse
import shutil
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from set_id import FILE as LUAU, ROOT, load_assets, remove_ids  # noqa: E402

LOCAL = ROOT / "assets_local"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--textures", action="store_true")
    ap.add_argument("--meshes", action="store_true")
    ap.add_argument("--keep-ids", action="store_true", help="do not touch Assets.luau")
    ap.add_argument("--yes", action="store_true")
    a = ap.parse_args()
    if not (a.textures or a.meshes):
        ap.error("pick --textures and/or --meshes")

    kinds = [(k, d) for k, d, on in (("texture", "textures", a.textures), ("mesh", "meshes", a.meshes)) if on]
    trash = LOCAL / f"_trash_{time.strftime('%Y%m%d_%H%M%S')}"
    for kind, folder in kinds:
        src = LOCAL / folder
        files = [f for f in src.iterdir() if f.is_file()] if src.exists() else []
        print(f"{folder}: {len(files)} files -> {trash.name}/{folder}/")
        if a.yes and files:
            (trash / folder).mkdir(parents=True, exist_ok=True)
            for f in files:
                shutil.move(str(f), str(trash / folder / f.name))

    if not a.keep_ids and LUAU.exists():
        wanted = {kind for kind, _ in kinds}
        removed = remove_ids({x["name"] for x in load_assets() if x.get("kind") in wanted}, write=a.yes)
        print(f"Assets.luau: {len(removed)} ID lines removed" + ("" if a.yes else " (dry run)"))
        for r in removed:
            print("   ", r)
    if not a.yes:
        print("\ndry run only, add --yes to apply")


if __name__ == "__main__":
    main()
