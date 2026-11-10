#!/usr/bin/env python3
"""Record a Roblox asset ID in src/shared/Assets.luau.

    python tools/set_id.py stone_wall 1234567890
    python tools/set_id.py stone_wall rbxassetid://1234567890

Edits only the lines between `-- IDS-BEGIN` and `-- IDS-END`.
"""
import re
import sys
from pathlib import Path

FILE = Path(__file__).resolve().parent.parent / "src" / "shared" / "Assets.luau"


def set_one(name: str, raw: str) -> str:
    """Write one ID into Assets.luau; returns the digits. Exits on error."""
    digits = re.sub(r"\D", "", raw.strip())
    if not digits:
        sys.exit(f"{name}: asset id must contain digits")
    line = f'\t["{name}"] = "rbxassetid://{digits}",'

    if not FILE.exists():
        sys.exit(f"{FILE} does not exist yet: build task T01 first")
    lines = FILE.read_text(encoding="utf-8").splitlines()
    try:
        b = next(i for i, l in enumerate(lines) if "-- IDS-BEGIN" in l)
        e = next(i for i, l in enumerate(lines) if "-- IDS-END" in l)
    except StopIteration:
        sys.exit("Assets.luau is missing the -- IDS-BEGIN / -- IDS-END markers")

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


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    set_one(sys.argv[1], sys.argv[2])


if __name__ == "__main__":
    main()
