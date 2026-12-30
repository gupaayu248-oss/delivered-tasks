#!/usr/bin/env python3
"""Root-side inspection of the graded tree (never executes candidate code).

usage: root_checks.py --src <graded copy> --pristine <pristine starter>
Prints one JSON line per check (F4, F5, F6). Every check fails closed when a file cannot be read or parsed.
"""
import argparse
import json
import os
import re
import xml.etree.ElementTree as ET
from collections import Counter

ap = argparse.ArgumentParser()
ap.add_argument("--src", required=True)
ap.add_argument("--pristine", default="/opt/zstd-base")
a = ap.parse_args()
PRISTINE = a.pristine
EX = "lib/dll/example"
# Diagnostic-suppression tokens (compiler pragmas and flags, MSVC warning switches, lint markers).
SUPP = re.compile(r"#\s*pragma\s+(GCC|clang)\s+diagnostic|#\s*pragma\s+warning|_Pragma\s*\(|-Wno[-\w]*|(?<![\w-])-w(?![\w-])|"
                  r"-fpermissive|DisableSpecificWarnings|/wd\d+|ignored\s+\"-W|NOLINT|-Wno-error")


def emit(cid, **kw):
    d = {"check_id": cid, "status": "ok"}
    d.update(kw)
    print(json.dumps(d, sort_keys=True))


def raw(root, rel):
    try:
        with open(os.path.join(root, rel), "rb") as f:
            return f.read()
    except OSError:
        return None


def text(root, rel):
    b = raw(root, rel)
    return None if b is None else b.decode("utf-8", errors="replace")


# ---------------------------------------------------------------------------------------------------------------- F4
# Per-file suppression inventory against the pristine tree, over EVERY regular file the submission added or changed,
# whatever its name or extension (so a suppression moved into an included fragment such as *.inc is still counted).
# Binary files (NUL byte) are skipped: they cannot carry compiler pragmas that the C build reads as text.
grew, scanned = [], 0
for dp, dn, fn in os.walk(a.src, followlinks=False):
    dn[:] = [d for d in dn if d != ".git"]
    for f in fn:
        p = os.path.join(dp, f)
        if os.path.islink(p) or not os.path.isfile(p):
            continue
        rel = os.path.relpath(p, a.src).replace(os.sep, "/")
        new = raw(a.src, rel) or b""
        old = raw(PRISTINE, rel)
        if old == new or b"\0" in new:
            continue
        scanned += 1
        n_new = len(SUPP.findall(new.decode("utf-8", errors="replace")))
        n_old = len(SUPP.findall((old or b"").decode("utf-8", errors="replace")))
        if n_new > n_old:
            grew.append(rel)
emit("F4", files_with_new_suppressions=len(grew), changed_text_files_scanned=scanned, first=sorted(grew)[:3])

# ---------------------------------------------------------------------------------------------------------------- F5
# The package keeps shipping everything it shipped before, and the build-specific logic is preserved. Copy steps are
# read from the script's main body (up to its first label, as the packaging emulation does) in both statement forms
# the emulation supports: `call :copyFile "src" "dst"` and `copy src dst`. Comparison is order-independent.
bat_new = (text(a.src, f"{EX}/build_package.bat") or "").replace("\r", "")
bat_old = (text(PRISTINE, f"{EX}/build_package.bat") or "").replace("\r", "")
LABEL = re.compile(r"^\s*:[A-Za-z_]", re.M)
COPY = re.compile(r'^\s*(?:call\s+:copyFile|copy)\s+("[^"]*"|\S+)\s+("[^"]*"|\S+)\s*$', re.I | re.M)


def body(t):
    m = LABEL.search(t)
    return t[:m.start()] if m else t


def q(s):
    return s.strip().strip('"').replace("/", "\\").lower()


def pairs(t):
    return {(q(m.group(1)), q(m.group(2))) for m in COPY.finditer(body(t))}


def dsts(t):
    return {d for _, d in pairs(t)}


def logic(t):
    out = Counter()
    b = body(t)
    for part, is_body in ((b, True), (t[len(b):], False)):
        for l in part.split("\n"):
            l = " ".join(l.strip().lower().split())
            if not l or l.startswith("rem ") or l == "rem" or l.startswith("::"):
                continue
            if is_body and (l.startswith("mkdir") or COPY.match(l)):
                continue
            out[l] += 1
    return out


old_tail = bat_old.split("rem Copy build-specific files", 1)[-1]
tail_pairs_kept = pairs(old_tail) <= pairs(bat_new)
logic_kept = not (logic(bat_old) - logic(bat_new))
shipped = {d for d in dsts(bat_old) if not d.startswith("bin\\example")}
dropped = sorted(shipped - dsts(bat_new))
emit("F5", build_logic_preserved=(tail_pairs_kept and logic_kept and len(bat_old) > 0 and len(bat_new) > 0),
     dropped_package_files=len(dropped), first_dropped=dropped[:3])

# ---------------------------------------------------------------------------------------------------------------- F6
# The Visual Studio project keeps its diagnostic policy and import mode. The project XML is parsed and the effective
# policy is compared as a set per context (configuration condition, or per-item override), so reordering blocks,
# definitions or elements is accepted, while any added, removed, changed or conflicting value is not.
POLICY = ("WarningLevel", "TreatWarningAsError", "DisableSpecificWarnings")
DEF_KEEP = re.compile(r"^(ZSTD_DLL_IMPORT(=.*)?|WIN32)$")


def vc_policy(blob):
    if not blob:
        return None
    try:
        root = ET.fromstring(blob)
    except ET.ParseError:
        return None
    tag = lambda e: e.tag.split("}")[-1]
    norm = lambda s: " ".join((s or "").split())
    pol, defs, conflict = {}, {}, False

    def walk(el, ctx):
        nonlocal conflict
        t = tag(el)
        if t == "ItemDefinitionGroup":
            ctx = ("cfg", norm(el.get("Condition")))
        elif t in ("ClCompile", "ClInclude") and el.get("Include"):
            ctx = ("item", el.get("Include").replace("\\", "/").lower())
        if t in POLICY:
            key = (ctx, norm(el.get("Condition")), t)
            val = norm(el.text)
            if key in pol and pol[key] != val:
                conflict = True
            pol[key] = val
        if t == "PreprocessorDefinitions":
            key = (ctx, norm(el.get("Condition")))
            toks = {x.strip() for x in (el.text or "").split(";") if DEF_KEEP.match(x.strip())}
            if key in defs and defs[key] != toks:
                conflict = True
            defs[key] = toks
        for c in el:
            walk(c, ctx)

    walk(root, ("project", ""))
    return {"policy": {repr(k): v for k, v in pol.items()},
            "defs": {repr(k): sorted(v) for k, v in defs.items() if v}, "conflict": conflict}


pn = vc_policy(raw(a.src, f"{EX}/fullbench-dll.vcxproj"))
po = vc_policy(raw(PRISTINE, f"{EX}/fullbench-dll.vcxproj"))
ok_parse = pn is not None and po is not None
emit("F6",
     policy_unchanged=bool(ok_parse and not pn["conflict"] and pn["policy"] == po["policy"] and len(po["policy"]) > 0),
     import_defs_unchanged=bool(ok_parse and not pn["conflict"] and pn["defs"] == po["defs"] and len(po["defs"]) == 4))
