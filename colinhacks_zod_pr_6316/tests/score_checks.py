#!/usr/bin/env python3
"""Per-check scorer for the colinhacks_zod_pr_6316 verifier. Runs as root with `python3 -I`.

The assertion semantics are those of the Debugging-and-Repair pipeline's fixed scorer that this task was built with:
tests/expected/checks.json holds {"checks": {"<id>": {"assert": [{"field", "op", "value"[, "denominator"]}]}}}.
The candidate-side harness (tests/runner_entry.sh, run as the unprivileged user `runner`) prints one JSON object per
check on stdout; it can never read this file or tests/expected/.

Rules (fail closed):
  * every expected check needs EXACTLY ONE result line with its check_id (missing or duplicated = failed);
  * a result passes only if every assertion of its expected entry holds.
Prints one line per expected check: "CHECK <id> PASS" or "CHECK <id> FAIL <reason>".
"""
from __future__ import annotations

import argparse
import json
import math
import os
import sys

OPS = {"eq", "ne", "le", "lt", "ge", "gt", "in", "not_in", "ratio_le", "ratio_ge", "exists", "absent", "len_eq",
       "len_le", "contains", "not_contains"}


def get(obj, dotted: str):
    cur = obj
    for part in dotted.split("."):
        if isinstance(cur, dict) and part in cur:
            cur = cur[part]
        elif isinstance(cur, list) and part.isdigit() and int(part) < len(cur):
            cur = cur[int(part)]
        else:
            return KeyError
    return cur


def num(x) -> float:
    if isinstance(x, bool) or not isinstance(x, (int, float)) or not math.isfinite(float(x)):
        raise ValueError(f"not a finite number: {x!r}")
    return float(x)


def holds(result: dict, a: dict) -> tuple[bool, str]:
    op, field = a.get("op"), a.get("field", "")
    if op not in OPS:
        raise ValueError(f"unknown op {op!r}")
    v = get(result, field) if field else result
    if op == "exists":
        return v is not KeyError, f"{field} exists"
    if op == "absent":
        return v is KeyError or v is None, f"{field} absent"
    if v is KeyError:
        return False, f"{field} missing"
    want = a.get("value")
    try:
        if op == "eq":
            return v == want, f"{field} == {want!r} (got {v!r})"
        if op == "ne":
            return v != want, f"{field} != {want!r} (got {v!r})"
        if op in ("le", "lt", "ge", "gt"):
            x, w = num(v), num(want)
            ok = {"le": x <= w, "lt": x < w, "ge": x >= w, "gt": x > w}[op]
            return ok, f"{field} {op} {w} (got {x})"
        if op in ("in", "not_in"):
            ok = v in want
            return (ok if op == "in" else not ok), f"{field} {op} {want!r} (got {v!r})"
        if op in ("ratio_le", "ratio_ge"):
            den = get(result, a["denominator"])
            if den is KeyError:
                return False, f"{a['denominator']} missing"
            x, d, w = num(v), num(den), num(want)
            if d <= 0:
                return False, f"{a['denominator']} must be > 0 (got {d})"
            r = x / d
            return (r <= w if op == "ratio_le" else r >= w), f"{field}/{a['denominator']} {op[6:]} {w} (got {r:.4f})"
        if op in ("len_eq", "len_le"):
            n = len(v)
            return (n == want if op == "len_eq" else n <= want), f"len({field}) {op[4:]} {want} (got {n})"
        if op in ("contains", "not_contains"):
            ok = want in v
            return (ok if op == "contains" else not ok), f"{field} {op} {want!r}"
    except (TypeError, ValueError, KeyError) as exc:
        return False, f"{field}: {exc}"
    return False, "unreachable"


def read_lines(path: str) -> list[dict]:
    out = []
    if not os.path.isfile(path):
        return out
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line.startswith("{"):
                continue
            try:
                obj = json.loads(line)
            except ValueError:
                continue
            if isinstance(obj, dict) and isinstance(obj.get("check_id"), str):
                out.append(obj)
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--expected", required=True)
    ap.add_argument("--results", required=True)
    a = ap.parse_args()
    expected = json.load(open(a.expected, encoding="utf-8"))["checks"]
    by_id: dict[str, list[dict]] = {}
    for obj in read_lines(a.results):
        by_id.setdefault(obj["check_id"], []).append(obj)
    for cid in expected:
        got = by_id.get(cid, [])
        if len(got) != 1:
            print(f"CHECK {cid} FAIL " + ("no result line" if not got else f"{len(got)} result lines (must be exactly one)"))
            continue
        asserts = expected[cid].get("assert") or []
        if not asserts:
            print(f"CHECK {cid} FAIL expected entry has no assertions")
            continue
        try:
            outcomes = [holds(got[0], x) for x in asserts]
        except (ValueError, KeyError) as exc:
            outcomes = [(False, f"assertion error: {exc}")]
        bad = [m for ok, m in outcomes if not ok]
        print(f"CHECK {cid} PASS" if not bad else f"CHECK {cid} FAIL " + "; ".join(bad[:3])[:300])
    unknown = sorted(k for k in by_id if k not in expected)
    if unknown:
        print("NOTE result lines for unknown check ids were ignored: " + ", ".join(unknown[:20]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
