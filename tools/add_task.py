#!/usr/bin/env python3
"""Append task(s) to tasks.json safely (valid JSON, next id, status pending).

    python tools/add_task.py new_task.json         # file with ONE task object or a list of them
    python tools/add_task.py < new_task.json       # or stdin

Required keys: title, description. Optional: files (list), acceptance (list), id (ignored if "T-NEXT"/missing -> next free T<number>).
The original file is kept as tasks.json.bak.
"""
import json
import re
import shutil
import sys
from pathlib import Path

TASKS = Path(__file__).resolve().parent.parent / "tasks.json"


def main() -> None:
    text = Path(sys.argv[1]).read_text(encoding="utf-8-sig") if len(sys.argv) > 1 else sys.stdin.read()
    try:
        new = json.loads(text)
    except json.JSONDecodeError as e:
        sys.exit(f"your task JSON is invalid: {e}")
    new = new if isinstance(new, list) else [new]

    try:
        data = json.loads(TASKS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        sys.exit(f"tasks.json is currently invalid ({e}). Fix it first, or restore with `git checkout tasks.json`.")
    tasks = data["tasks"] if isinstance(data, dict) else data

    nums = [int(m.group(1)) for t in tasks if (m := re.fullmatch(r"T(\d+)", str(t.get("id", ""))))]
    nxt = max(nums, default=0) + 1
    width = max((len(str(t["id"])) - 1 for t in tasks if re.fullmatch(r"T\d+", str(t.get("id", "")))), default=2)
    for t in new:
        for key in ("title", "description"):
            if not t.get(key):
                sys.exit(f"task is missing '{key}'")
        if not re.fullmatch(r"T\d+", str(t.get("id", ""))):
            t["id"] = f"T{nxt:0{width}d}"
            nxt += 1
        t.setdefault("files", [])
        t.setdefault("acceptance", [])
        t["status"] = "pending"
        tasks.append(t)
        print(f"added {t['id']}: {t['title']}")

    shutil.copy(TASKS, TASKS.with_suffix(".json.bak"))
    TASKS.write_text(json.dumps({"tasks": tasks} if isinstance(data, dict) else tasks, ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
