#!/usr/bin/env python3
"""Append task(s) to tasks.json safely (valid JSON, next id, status pending).

    python tools/add_task.py new_task.json         # file with ONE task object or a list of them
    python tools/add_task.py < new_task.json       # or stdin

Required keys: title, description. Optional: files (list), acceptance (list), id (ignored if "T-NEXT"/missing -> next free T<number>).
A sub-step id like "T159.5" is kept as is and inserted right before the first task with a higher number
(orchestrate builds pending tasks in list order), so it runs between T159 and T160. It never moves the T-NEXT counter.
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
        tid = str(t.get("id", ""))
        sub = re.fullmatch(r"T(\d+\.\d+)", tid)
        if sub and any(str(o.get("id", "")) == tid for o in tasks):
            sys.exit(f"task id {tid} already exists in tasks.json")
        if not sub and not re.fullmatch(r"T\d+", tid):
            t["id"] = f"T{nxt:0{width}d}"
            nxt += 1
        t.setdefault("files", [])
        t.setdefault("acceptance", [])
        t["status"] = "pending"
        if sub:
            # Insert before the first task whose number is higher (T159.5 -> just before T160).
            val = float(sub.group(1))
            at = next((i for i, o in enumerate(tasks)
                       if (m := re.fullmatch(r"T(\d+(?:\.\d+)?)", str(o.get("id", "")))) and float(m.group(1)) > val), len(tasks))
            tasks.insert(at, t)
        else:
            tasks.append(t)
        print(f"added {t['id']}: {t['title']}")

    shutil.copy(TASKS, TASKS.with_suffix(".json.bak"))
    TASKS.write_text(json.dumps({"tasks": tasks} if isinstance(data, dict) else tasks, ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
