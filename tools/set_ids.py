#!/usr/bin/env python3
"""Record many Roblox asset IDs at once.

    python tools/set_ids.py --template        # writes ids.txt: one `name=` line per asset in assets.json
    python tools/set_ids.py ids.txt           # applies every filled line
    python tools/set_ids.py < pasted.txt      # or read from stdin

Accepted line formats (blank lines and # comments are ignored):
    stone_wall=1234567890
    stone_wall 1234567890
    stone_wall: rbxassetid://1234567890
    stone_wall_inpaint.png<TAB>1234567890     (file names work too: extension and _inpaint are stripped)

Typical flow: Studio -> View -> Asset Manager -> Bulk Import all files from assets_local/ at once,
then copy each asset's ID next to its name.
"""
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from set_id import set_one  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
LINE = re.compile(r"^\s*([^\s=:]+)\s*(?:=|:|\s)\s*(\S.*?)\s*$")


def normalize(name: str) -> str:
    name = Path(name).stem if re.search(r"\.(png|jpe?g|glb|fbx|mp3|ogg)$", name, re.I) else name
    return re.sub(r"_inpaint$", "", name)


def asset_names() -> list[str]:
    p = ROOT / "assets.json"
    if not p.exists():
        return []
    data = json.loads(p.read_text(encoding="utf-8"))
    items = data["assets"] if isinstance(data, dict) else data
    return [a["name"] for a in items if a.get("kind") != "sound"]


def main() -> None:
    args = sys.argv[1:]
    if args[:1] == ["--template"]:
        names = asset_names()
        if not names:
            sys.exit("no assets.json found")
        out = ROOT / "ids.txt"
        out.write_text("# name=ID  (paste the asset ID from Studio; leave blank to skip)\n"
                       + "".join(f"{n}=\n" for n in names), encoding="utf-8")
        print(f"wrote {out} ({len(names)} names)")
        return

    text = Path(args[0]).read_text(encoding="utf-8") if args else sys.stdin.read()
    known = set(asset_names())
    done = skipped = 0
    for raw in text.splitlines():
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        m = LINE.match(raw)
        if not m or not re.search(r"\d", m.group(2)):
            skipped += 1  # no ID on this line (template placeholders)
            continue
        name = normalize(m.group(1))
        if known and name not in known:
            print(f"warning: '{name}' is not in assets.json (written anyway)")
        set_one(name, m.group(2))
        done += 1
    print(f"done: {done} set, {skipped} skipped")


if __name__ == "__main__":
    main()
