#!/usr/bin/env python3
"""Runs the compiled probes under valgrind (outside the probe process) and prints one JSON line per check.

Executed as the unprivileged user `runner` by runner_entry.sh. Work is measured as executed instructions (callgrind, only inside the
measured region of the probe) and as allocated heap bytes/blocks (dhat, net of the input construction); neither number is produced by
the candidate's own process. Probe stdout is only used for the result hash, never printed.
"""
import glob
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time

OUT = os.environ["OUT"]
KIND = {"json": 1, "ojson": 2, "ojson-rev": 2, "cjson": 3}


def binpath(dist, part, kind):
    return os.path.join(OUT, "probe_%s_%d_%d" % (dist, part, KIND[kind] if isinstance(kind, str) else kind))

START = time.time()
DEADLINE = START + 1200
WORK = tempfile.mkdtemp(prefix="w", dir=OUT)
BASELINE = {}
HASH_RX = re.compile(r"^R ([0-9a-f]{16})$")


class Fail(Exception):
    pass


def stray_processes():
    """processes of this user that are not ancestors of the driver (a probe must not leave anything behind)"""
    anc = set()
    pid = os.getpid()
    while pid > 1:
        anc.add(pid)
        try:
            with open("/proc/%d/stat" % pid) as fh:
                pid = int(fh.read().rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            break
    found = []
    for d in os.listdir("/proc"):
        if not d.isdigit() or int(d) in anc:
            continue
        try:
            st = open("/proc/%s/status" % d).read()
        except OSError:
            continue
        state = re.search(r"State:\s+(\S)", st)
        uid = re.search(r"Uid:\s+(\d+)", st)
        if uid and int(uid.group(1)) == os.getuid() and not (state and state.group(1) == "Z"):
            found.append(int(d))
    return found


def run(cmd, timeout):
    left = DEADLINE - time.time()
    if left < 5:
        raise Fail("verifier_time_budget")
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL,
                           timeout=min(timeout, left), cwd=WORK, text=True, errors="replace")
    except subprocess.TimeoutExpired:
        for x in stray_processes():
            try:
                os.kill(x, 9)
            except OSError:
                pass
        raise Fail("timeout")
    leftovers = stray_processes()
    if leftovers:
        for x in leftovers:
            try:
                os.kill(x, 9)
            except OSError:
                pass
        raise Fail("stray_process")
    return p


def result_hash(stdout):
    lines = [x for x in stdout.splitlines() if x.startswith("R ")]
    if len(lines) != 1 or not HASH_RX.match(lines[0]) or stdout.splitlines()[-1] != lines[0]:
        raise Fail("bad_probe_output")
    return HASH_RX.match(lines[0]).group(1)


def instructions(binary, args):
    """binary: path of the probe"""
    d = tempfile.mkdtemp(dir=WORK)
    p = run(["valgrind", "--tool=callgrind", "--toggle-collect=probe_region", "--callgrind-out-file=" + os.path.join(d, "cg.%p"),
             "-q", binary] + args, 300)
    if p.returncode != 0:
        raise Fail("probe_failed")
    total = 0
    files = glob.glob(os.path.join(d, "cg.*"))
    if len(files) != 1:
        raise Fail("no_profile")
    for f in files:
        with open(f, errors="replace") as fh:
            for line in fh:
                if line.startswith("summary:"):
                    total += int(line.split()[1])
                    break
    return total, result_hash(p.stdout)


def heap_total(binary, args):
    """Totals from DHAT's structured output file; the text log, which a program can write to, is never read."""
    d = tempfile.mkdtemp(dir=WORK)
    out = os.path.join(d, "dhat.out")
    p = run(["valgrind", "--tool=dhat", "--dhat-out-file=" + out, "--log-file=" + os.path.join(d, "dhat.log"),
             binary] + args, 300)
    if p.returncode != 0:
        raise Fail("probe_failed")
    try:
        with open(out, errors="replace") as fh:
            points = json.load(fh)["pps"]
        total = lambda key: sum(int(point[key]) for point in points)
        return total("tb"), total("tbk"), total("gb"), total("eb"), total("ebk"), result_hash(p.stdout)
    except (OSError, ValueError, KeyError, TypeError):
        raise Fail("no_heap_profile")


SKIP = {}


def heap_net(binary, args):
    """allocated bytes/blocks of the operation: the run with the operation minus the run that only builds the inputs"""
    key = (binary,) + tuple(args)
    if key not in SKIP:
        SKIP[key] = heap_total(binary, args + ["skip"])
    b0, k0 = SKIP[key][0], SKIP[key][1]
    b1, k1, peak, _, _, h = heap_total(binary, args + ["run"])
    return b1 - b0, k1 - k0, peak, h


def sha(*parts):
    return "sha256:" + hashlib.sha256("|".join(parts).encode()).hexdigest()


def emit(cid, counters=None, digest=None, status="ok", error_kind=None):
    obj = {"check_id": cid, "status": status, "counters": counters or {}, "digest": digest, "error_kind": error_kind}
    sys.stdout.write(json.dumps(obj, sort_keys=True) + "\n")
    sys.stdout.flush()


def work(cid, specs, dist="multi", heap=True, ir_on=True):
    """specs: list of (operation, shape, n, kind, rate); counters are summed over the specs, digest covers all results"""
    ir = 0
    by = 0
    bl = 0
    peak = 0
    hs = []
    for (op, shape, n, kind, rate) in specs:
        args = ["op", op, shape, str(n), kind, str(rate)]
        binary = binpath(dist, 1, kind)
        if ir_on:
            i, h1 = instructions(binary, args + ["run"])
            ir += i
            hs.append(h1)
        if heap:
            b, k, pk, h2 = heap_net(binary, args)
            by += b
            bl += k
            peak += pk
            hs.append(h2)
    c = {"ir": ir} if ir_on else {}
    if heap:
        c.update({"bytes": by, "blocks": bl, "peak": peak})
    if ir_on and ir <= 0:
        raise Fail("bad_instruction_count")
    emit(cid, c, sha(*hs))


def semantic(cid, names, dist="multi", kinds=(1, 2, 3)):
    hs = []
    for nm in names:
        for k in kinds:
            p = run([binpath(dist, 2, k), "sem", nm], 300)
            if p.returncode != 0:
                raise Fail("probe_failed")
            hs.append(result_hash(p.stdout))
    emit(cid, {}, sha(*hs))


def retained(cid):
    ts = {}
    for n in ("1", "9"):
        ts[n] = [heap_total(binpath("multi", 1, k), ["repeat", n]) for k in (1, 2)]
    pk = lambda n: sum(t[2] for t in ts[n])
    emit(cid, {"peak_1": pk("1"), "peak_9": pk("9"), "end_bytes_9": sum(t[3] for t in ts["9"]),
               "end_blocks_9": sum(t[4] for t in ts["9"]), "end_blocks_1": sum(t[4] for t in ts["1"])},
         sha(*[t[5] for n in ("1", "9") for t in ts[n]]))


def repeated(cid):
    hs = []
    for k in (1, 2):
        for n in ("1", "5"):
            p = run([binpath("multi", 1, k), "repeat", n], 300)
            if p.returncode != 0:
                raise Fail("probe_failed")
            hs.append(result_hash(p.stdout))
    emit(cid, {}, sha(*hs))


def W(op, shape, n, kind="json", rate=9):
    return (op, shape, n, kind, rate)


CHECKS = [
    ("A1", lambda c: work(c, [W("apply", "rec", 61)])),
    ("A2", lambda c: work(c, [W("apply", "chains", 37)])),
    ("A3", lambda c: work(c, [W("diff", "rec", 211)])),
    ("A4", lambda c: work(c, [W("diff", "chains", 37)])),
    ("A5", lambda c: work(c, [W("unflatten", "rec", 211)])),
    ("A6", lambda c: work(c, [W("unflatten", "chains", 37)])),
    ("A7", lambda c: work(c, [W("flatten", "rec", 211)], heap=False)),
    ("A8", lambda c: work(c, [W("flatten", "chains", 37)], heap=False)),
    ("B1", lambda c: work(c, [W("apply", "chains", 37, "ojson")])),
    ("B2", lambda c: work(c, [W("apply", "rec", 61, "cjson")])),
    ("B3", lambda c: work(c, [W("patchops", "rec", 59)])),
    ("B4", lambda c: work(c, [W("diff", "chains", 37, "ojson")])),
    ("B5", lambda c: work(c, [W("diff", "rec", 211, "cjson")])),
    ("B6", lambda c: work(c, [W("unflatten", "rec", 211, "ojson")])),
    ("B7", lambda c: work(c, [W("unflatten", "rec", 211, "cjson")])),
    ("B8", lambda c: work(c, [W("flatten", "chains", 41, "cjson")], heap=False)),
    ("B9", lambda c: work(c, [W("apply", "chains", 29)], "single")),
    ("B10", lambda c: work(c, [W("diff", "rec", 127)], "single")),
    ("B11", lambda c: work(c, [W("unflatten", "rec", 127)], "single")),
    ("B12", lambda c: work(c, [W("flatten", "rec", 127)], "single", heap=False)),
    ("C1", lambda c: work(c, [W("diff", "wide", 997, "ojson-rev")])),
    ("C2", lambda c: work(c, [W("diff", "arr", 509)])),
    ("C3", lambda c: work(c, [W("diff", "grid", 211)])),
    ("C4", lambda c: work(c, [W("diff", "esc", 211)])),
    ("C5", lambda c: work(c, [W("diff", "rec", 167, "json", 1)])),
    ("C6", lambda c: work(c, [W("unflatten", "grid", 211)])),
    ("C7", lambda c: work(c, [W("unflatten", "arr", 509)])),
    ("C8", lambda c: work(c, [W("unflatten", "wide", 997)])),
    ("C9", lambda c: work(c, [W("apply", "wide", 401)])),
    ("C10", lambda c: work(c, [W("apply", "arr", 211)])),
    ("C12", lambda c: work(c, [W("flatten", "wide", 997)], heap=False)),
    ("D1", lambda c: semantic(c, ["flatten"])),
    ("D2", lambda c: semantic(c, ["unflatten"])),
    ("D3", lambda c: semantic(c, ["diff"])),
    ("D4", lambda c: semantic(c, ["patch"])),
    ("D5", lambda c: semantic(c, ["roundtrip"])),
    ("D6", lambda c: semantic(c, ["flatten", "unflatten", "diff", "patch", "roundtrip"], "single", (1, 3))),
    ("E1", repeated),
    ("E2", retained),
    ("F5", lambda c: work(c, [W("unflatten", "chains", 23)], ir_on=False)),
    ("F1", lambda c: work(c, [W("unflatten", "deep", 150)])),
    ("F2", lambda c: work(c, [W("diff", "deep", 83, "json", 2)])),
    ("F3", lambda c: work(c, [W("apply", "rec", 43, "ojson")])),
]

only = set(sys.argv[1:])
for cid, fn in CHECKS:
    if only and cid not in only:
        continue
    try:
        fn(cid)
    except Fail as exc:
        emit(cid, status="error", error_kind=str(exc))
    except Exception as exc:
        emit(cid, status="error", error_kind=type(exc).__name__)
