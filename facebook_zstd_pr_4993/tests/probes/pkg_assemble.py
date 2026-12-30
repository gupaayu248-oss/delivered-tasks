#!/usr/bin/env python3
"""Trusted emulation of lib/dll/example/build_package.bat on a POSIX host.

Runs the batch file's mkdir / copy / call :copyFile steps (make branch) with cmd.exe semantics that matter for
packaging: a copy into a directory that does not exist fails, a missing source fails, wildcards expand, and a failed
:copyFile aborts the script. Anything it does not understand fails closed.
usage: pkg_assemble.py <repo_root_with_staged_build_outputs> <bat_relative_path>
prints one JSON object: {"ok": bool, "errors": [...], "copies": n}
"""
import glob
import json
import os
import re
import shutil
import sys

root = os.path.abspath(sys.argv[1])
bat = os.path.join(root, sys.argv[2])
errors, copies = [], 0
os.chdir(root)


def norm(p):
    return p.strip().strip('"').replace("\\", "/")


def do_copy(src, dst):
    global copies
    src, dst = norm(src), norm(dst)
    srcs = sorted(glob.glob(src)) if any(c in src for c in "*?") else ([src] if os.path.isfile(src) else [])
    if not srcs:
        return False, f"copy: source not found: {src}"
    to_dir = dst.endswith("/") or os.path.isdir(dst)
    if to_dir:
        d = dst.rstrip("/")
        if not os.path.isdir(d):
            return False, f"copy: destination directory missing: {dst}"
        for s in srcs:
            shutil.copyfile(s, os.path.join(d, os.path.basename(s)))
            copies += 1
        return True, ""
    parent = os.path.dirname(dst)
    if parent and not os.path.isdir(parent):
        return False, f"copy: destination directory missing: {dst}"
    if len(srcs) != 1:
        return False, f"copy: wildcard onto single file: {dst}"
    shutil.copyfile(srcs[0], dst)
    copies += 1
    return True, ""


def split_args(s):
    return re.findall(r'"[^"]*"|\S+', s)


lines = [l.rstrip("\r\n") for l in open(bat, encoding="utf-8", errors="replace")]
env = {"BUILD_TYPE": "make"}
# flatten the single supported if/else block on BUILD_TYPE
active = [True]
i = 0
aborted = False
SIMPLE = ("rem", "echo", "setlocal", "endlocal", "@echo", "::")
while i < len(lines) and not aborted:
    raw = lines[i].strip()
    i += 1
    low = raw.lower()
    if not raw or low.startswith(SIMPLE):
        continue
    if low.startswith("exit /b") or low.startswith("exit"):
        if low.startswith("exit /b") or True:
            break
    if raw.startswith(":"):
        break  # subroutines follow; the main body ended
    m = re.match(r'if\s+"%BUILD_TYPE%"\s*==\s*"(\w+)"\s*\(\s*$', raw, re.I)
    if m:
        active.append(env["BUILD_TYPE"] == m.group(1))
        continue
    m = re.match(r'\)\s*else\s*\(\s*$', raw, re.I)
    if m:
        active[-1] = not active[-1]
        continue
    if raw == ")":
        if len(active) > 1:
            active.pop()
        continue
    if not all(active):
        continue
    m = re.match(r'if\s+exist\s+("[^"]*"|\S+)\s+set\s+(\w+)=(\S+)$', raw, re.I)
    if m:
        if os.path.exists(norm(m.group(1))):
            env[m.group(2)] = m.group(3)
        continue
    m = re.match(r'set\s+(\w+)=(\S*)$', raw, re.I)
    if m:
        env[m.group(1)] = m.group(2)
        continue
    m = re.match(r'mkdir\s+(.*)$', raw, re.I)
    if m:
        for d in split_args(m.group(1)):
            os.makedirs(norm(d), exist_ok=True)
        continue
    m = re.match(r'call\s+:copyFile\s+("[^"]*")\s+("[^"]*")\s*$', raw, re.I)
    if m:
        ok, why = do_copy(m.group(1), m.group(2))
        if not ok:
            errors.append(why)
            aborted = True  # :copyFile does `exit 1`
        continue
    m = re.match(r'copy\s+("[^"]*"|\S+)\s+("[^"]*"|\S+)\s*$', raw, re.I)
    if m:
        ok, why = do_copy(m.group(1), m.group(2))
        if not ok:
            errors.append(why)
            aborted = True
        continue
    errors.append(f"unsupported batch statement: {raw[:80]}")
    aborted = True
print(json.dumps({"ok": not errors, "errors": errors[:5], "copies": copies}, sort_keys=True))
