#!/usr/bin/env python3
"""Pull Roblox Open Cloud Analytics (beta) for one experience into analytics/<date>/.

Env: ROBLOX_API_KEY (scope universe.analytics:read), ROBLOX_UNIVERSE_ID (the UNIVERSE id, not the place id).
Usage:
  python tools/fetch_analytics.py --check            # one query, verifies key + id
  python tools/fetch_analytics.py                    # all queries, last 28 days
  python tools/fetch_analytics.py --days 14 --out analytics
Writes raw JSON + CSV per query and summary.md (the file the planner reads in MODE: LIVEOPS).
Stdlib only. Every query is independent: one failure never stops the run.
"""
import argparse
import csv
import datetime as dt
import json
import os
import sys
import time
import urllib.error
import urllib.request

BASE = "https://apis.roblox.com/analytics-query-api"
PAUSE = 2.3  # limit is 30 initial POSTs per minute

# (name, metric, granularity, breakdown, limit[, filter])  granularity "None" = one number for the whole range
QUERIES = [
    ("dau", "DailyActiveUsers", "OneDay", [], None),
    ("dau_by_platform", "DailyActiveUsers", "None", ["Platform"], 10),
    ("new_vs_returning", "DailyActiveUsers", "None", ["IsNewUser"], 5),
    ("visits", "Visits", "OneDay", [], None),
    ("d1_retention", "ForwardD1Retention", "OneDay", [], None),
    ("d7_retention", "ForwardD7Retention", "OneDay", [], None),
    ("d30_retention", "ForwardD30Retention", "OneDay", [], None),
    ("stickiness", "DauMauStickiness", "OneDay", [], None),
    ("session_minutes", "AverageSessionLengthMinutes", "OneDay", [], None),
    ("playtime_per_dau", "AveragePlayTimeMinutesPerDAU", "OneDay", [], None),
    ("peak_ccu", "PeakConcurrentPlayers", "OneDay", [], None),
    ("revenue", "DailyRevenue", "OneDay", [], None),
    ("revenue_by_source", "DailyRevenue", "None", ["RevenueSource"], 20),
    ("paying_users", "PayingUsers", "OneDay", [], None),
    ("arpu", "AverageRevenuePerUser", "OneDay", [], None),
    ("economy_by_type", "EconomyTransactionCount", "None", ["TransactionType"], 20),
    ("client_fps", "ClientFpsP50", "OneDay", [], None),
    ("client_crash_rate", "ClientCrashRate15m", "OneDay", [], None),
    ("server_crashes", "ServerCrashCount", "OneDay", [], None),
]


def http(method, url, key, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("x-api-key", key)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        raw = e.read().decode(errors="replace")
        try:
            return e.code, json.loads(raw)
        except json.JSONDecodeError:
            return e.code, {"raw": raw[:500]}


def hint(code):
    return {
        401: "key is invalid or expired",
        403: "key lacks universe.analytics:read or this experience is not in the key's access list",
        404: "wrong id: use the UNIVERSE id (Creator Hub overview page), not the place id",
        429: "rate or data-point budget exceeded: shorten the range or use a coarser granularity",
    }.get(code, "")


def run_query(key, uid, metric, gran, breakdown, limit, start, end, flt=None):
    body = {"metric": metric, "granularity": gran, "startTime": start, "endTime": end}
    if flt:
        body["filter"] = flt
    if breakdown:
        body["breakdown"] = breakdown
    if limit and gran == "None" and breakdown:
        body["limit"] = limit
    code, res = http("POST", f"{BASE}/v1/universes/{uid}/metrics", key, body)
    if code not in (200, 202):
        return None, f"HTTP {code} {hint(code)} {json.dumps(res)[:300]}"
    waited = 0.0
    while not res.get("done"):
        if waited > 180:
            return None, "timeout while polling"
        time.sleep(3)
        waited += 3
        code, res = http("GET", f"{BASE}/{res['path']}", key)
        if code not in (200, 202):
            return None, f"poll HTTP {code} {json.dumps(res)[:300]}"
    if res.get("error"):
        return None, f"operation error {json.dumps(res['error'])[:300]}"
    return res.get("response", {}).get("values", []), None


def dimension_values(key, uid, metric, dimension, start, end, flt=None, limit=40):
    """Lists the values of a filter-only dimension (custom event names, funnel names)."""
    body = {"metric": metric, "dimensions": [dimension], "startTime": start, "endTime": end,
            "granularity": "None", "limit": limit}
    if flt:
        body["filter"] = flt
    code, res = http("POST", f"{BASE}/v1/universes/{uid}/dimension-values", key, body)
    if code not in (200, 202):
        return [], f"HTTP {code} {json.dumps(res)[:200]}"
    waited = 0.0
    while not res.get("done"):
        if waited > 120:
            return [], "timeout while polling"
        time.sleep(3)
        waited += 3
        code, res = http("GET", f"{BASE}/{res['path']}", key)
        if code not in (200, 202):
            return [], f"poll HTTP {code} {json.dumps(res)[:200]}"
    if res.get("error"):
        return [], f"operation error {json.dumps(res['error'])[:200]}"
    out = []
    for dv in res.get("response", {}).get("values", []):
        out += [v.get("value") for v in dv.get("values", []) if v.get("value")]
    return out, None


def safe(text):
    return "".join(c if c.isalnum() or c in "-_" else "_" for c in text)[:60]


def label(series):
    bd = series.get("breakdowns") or []
    return " / ".join(str(b.get("displayValue") or b.get("value")) for b in bd) or "total"


def write_csv(path, name, values):
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["query", "series", "time", "value", "status"])
        for s in values:
            for p in s.get("dataPoints", []):
                w.writerow([name, label(s), p.get("time"), p.get("value"), p.get("status", "")])


def fmt(v):
    if isinstance(v, float):
        return f"{v:.4g}" if abs(v) < 1000 else f"{v:,.0f}"
    return f"{v:,}" if isinstance(v, int) else str(v)


def summarise(name, metric, gran, values):
    lines = [f"### {name}  ({metric}, {gran})"]
    if not values or all(not s.get("dataPoints") for s in values):
        return lines + ["no data", ""]
    if gran == "None":
        rows = []
        for s in values:
            pts = s.get("dataPoints") or []
            if pts and isinstance(pts[0].get("value"), (int, float)):
                rows.append((label(s), pts[0]["value"]))
        rows.sort(key=lambda r: -r[1])
        lines += [f"- {k}: {fmt(v)}" for k, v in rows[:25]]
    else:
        pts = [p for p in values[0].get("dataPoints", []) if isinstance(p.get("value"), (int, float))]
        vals = [p["value"] for p in pts]
        if vals:
            last7 = vals[-7:]
            lines.append(f"- days: {len(vals)}, mean: {fmt(sum(vals) / len(vals))}, "
                         f"last 7 mean: {fmt(sum(last7) / len(last7))}, first: {fmt(vals[0])}, last: {fmt(vals[-1])}, "
                         f"min: {fmt(min(vals))}, max: {fmt(max(vals))}")
    return lines + [""]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--days", type=int, default=28)
    ap.add_argument("--out", default="analytics")
    ap.add_argument("--check", action="store_true", help="run a single DAU query and exit")
    args = ap.parse_args()

    key = os.environ.get("ROBLOX_API_KEY", "")
    uid = os.environ.get("ROBLOX_UNIVERSE_ID", "")
    if not key or not uid.isdigit():
        print("Set ROBLOX_API_KEY and ROBLOX_UNIVERSE_ID (digits only). Did you run: source env.sh ?")
        return 2

    today = dt.datetime.now(dt.timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
    end = today.strftime("%Y-%m-%dT%H:%M:%SZ")
    start = (today - dt.timedelta(days=args.days)).strftime("%Y-%m-%dT%H:%M:%SZ")

    if args.check:
        values, err = run_query(key, uid, "DailyActiveUsers", "OneDay", [], None, start, end)
        if err:
            print("FAILED:", err)
            return 1
        pts = values[0]["dataPoints"] if values else []
        print(f"OK: {len(pts)} daily points, last: {pts[-1] if pts else 'none'}")
        return 0

    folder = os.path.join(args.out, today.strftime("%Y-%m-%d"))
    os.makedirs(folder, exist_ok=True)
    summary = [f"# Analytics snapshot {today:%Y-%m-%d}", f"Window: {start} to {end} (UTC, {args.days} days)", ""]
    failed = []
    jobs = [q if len(q) == 6 else (*q, None) for q in QUERIES]
    # filter-only dimensions: list their values first, then one query per value
    for metric, dim, label_ in (("CustomEventCount", "CustomEventName", "event"),
                                ("FunnelStepTotalCount", "FunnelName", "funnel")):
        names, err = dimension_values(key, uid, metric, dim, start, end)
        time.sleep(PAUSE)
        if err:
            failed.append(f"- {label_} list ({dim}): {err}")
            continue
        print(f"found {len(names)} {label_}(s): {', '.join(names[:8])}{' ...' if len(names) > 8 else ''}")
        for n in names[:30]:
            flt = [{"dimension": dim, "values": [n], "operation": "In"}]
            if label_ == "event":
                jobs.append((f"event_{safe(n)}_count", "CustomEventCount", "None", [], None, flt))
                jobs.append((f"event_{safe(n)}_users", "CustomEventCountUser", "None", [], None, flt))
                jobs.append((f"event_{safe(n)}_daily", "CustomEventCount", "OneDay", [], None, flt))
            else:
                for m in ("FunnelStepTotalCount", "FunnelStepCompletionRate", "FunnelStepChurnRate"):
                    jobs.append((f"funnel_{safe(n)}_{m}", m, "None", ["FunnelStep"], 30, flt))
    for i, (name, metric, gran, breakdown, limit, flt) in enumerate(jobs):
        if i:
            time.sleep(PAUSE)
        print(f"[{i + 1}/{len(jobs)}] {name} ...", end=" ", flush=True)
        values, err = run_query(key, uid, metric, gran, breakdown, limit, start, end, flt)
        if err:
            print("skip:", err[:140])
            failed.append(f"- {name} ({metric}): {err[:200]}")
            continue
        with open(os.path.join(folder, f"{name}.json"), "w", encoding="utf-8") as f:
            json.dump(values, f, ensure_ascii=False)
        write_csv(os.path.join(folder, f"{name}.csv"), name, values)
        summary += summarise(name, metric, gran, values)
        print("ok")

    if failed:
        summary += ["## Queries that failed (usually: no data yet, or metric not enabled)", *failed, ""]
    with open(os.path.join(folder, "summary.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(summary))
    print(f"\nDone. Planner input: {folder}/summary.md  ({len(jobs)} queries, {len(failed)} skipped)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
