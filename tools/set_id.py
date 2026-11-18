#!/usr/bin/env python3
"""Record a Roblox asset ID in src/shared/Assets.luau.

    python tools/set_id.py stone_wall 1234567890
    python tools/set_id.py stone_wall rbxassetid://1234567890

Edits only the lines between `-- IDS-BEGIN` and `-- IDS-END`.
"""
# Also the shared helpers of orchestrate.py and tools/*.py (the docstring above is the CLI usage text):
# JSON / assets.json loading and adding or removing lines of the Assets.luau IDS block.
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILE = ROOT / "src" / "shared" / "Assets.luau"
ASSETS_JSON = ROOT / "assets.json"


def read_json(path: Path, default=None):
    """Parsed JSON of `path`, or `default` ({} when omitted) if the file does not exist."""
    if not path.exists():
        return {} if default is None else default
    return json.loads(path.read_text(encoding="utf-8"))


def load_assets() -> list[dict]:
    """The asset entries of assets.json ([] if there is no file); accepts both `{"assets": [...]}` and a bare list."""
    data = read_json(ASSETS_JSON, [])
    return data["assets"] if isinstance(data, dict) else data


def _markers(lines: list[str]) -> tuple[int, int]:
    try:
        b = next(i for i, l in enumerate(lines) if "-- IDS-BEGIN" in l)
        e = next(i for i, l in enumerate(lines) if "-- IDS-END" in l)
    except StopIteration:
        sys.exit("Assets.luau is missing the -- IDS-BEGIN / -- IDS-END markers")
    return b, e


def set_one(name: str, raw: str) -> str:
    """Write one ID into Assets.luau; returns the digits. Exits on error."""
    digits = re.sub(r"\D", "", raw.strip())
    if not digits:
        sys.exit(f"{name}: asset id must contain digits")
    line = f'\t["{name}"] = "rbxassetid://{digits}",'

    if not FILE.exists():
        sys.exit(f"{FILE} does not exist yet: build task T01 first")
    lines = FILE.read_text(encoding="utf-8").splitlines()
    b, e = _markers(lines)

    key = f'["{name}"]'
    for i in range(b + 1, e):
        if key in lines[i]:
            lines[i] = line
            break
    else:
        lines.insert(e, line)
    FILE.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"set {name} -> rbxassetid://{digits}")
    return digits


def remove_ids(names: set[str] | list[str], write: bool = True) -> list[str]:
    """Drop the IDS-block lines of `names` from Assets.luau; returns the removed lines (stripped).
    With write=False nothing is written (dry run). Lines outside the markers are never touched."""
    if not FILE.exists():
        return []
    drop = {f'["{n}"]' for n in names}
    inside, keep, removed = False, [], []
    for l in FILE.read_text(encoding="utf-8").splitlines():
        if "-- IDS-BEGIN" in l:
            inside = True
        elif "-- IDS-END" in l:
            inside = False
        elif inside and any(k in l for k in drop):
            removed.append(l.strip())
            continue
        keep.append(l)
    if write and removed:
        FILE.write_text("\n".join(keep) + "\n", encoding="utf-8")
    return removed


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    set_one(sys.argv[1], sys.argv[2])


if __name__ == "__main__":
    main()
