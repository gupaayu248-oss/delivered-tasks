#!/usr/bin/env bash
# Runs as the unprivileged user `runner` in $SRC (copy of the candidate tree). One JSON line per check on stdout.
set -u
cd "$SRC" || exit 1
J=$(nproc 2>/dev/null || echo 1); [ "$J" -gt 4 ] && J=4
T=$OUT/t; mkdir -p "$T"
EX=lib/dll/example
emit() { printf '%s\n' "$1"; }
pj() { python3 -I -c 'import json,sys; print(json.dumps(dict(a.split("=",1) for a in sys.argv[1:]), sort_keys=True))' "$@"; }
sha() { sha256sum | cut -c1-64; }

# ---------------------------------------------------------------- G1/G2: regular repository benchmark build
if timeout 400 make -C tests -j"$J" fullbench >"$T/g1.log" 2>&1; then
  emit '{"check_id":"G1","status":"ok"}'
  ( cd "$T" && timeout 60 "$SRC/tests/fullbench" -b1 -i1 -B65536 >"$T/g2.log" 2>&1 ); rc=$?
  if [ $rc -eq 0 ] && grep -q "MB/s" "$T/g2.log"; then emit '{"check_id":"G2","status":"ok"}'
  else emit '{"check_id":"G2","status":"error","error_kind":"fullbench_run_failed"}'; fi
else
  tail -n 30 "$T/g1.log" >&2
  emit '{"check_id":"G1","status":"error","error_kind":"repo_fullbench_build_failed"}'
  emit '{"check_id":"G2","status":"error","error_kind":"repo_fullbench_build_failed"}'
fi

# ---------------------------------------------------------------- library artifacts (public API only visible, like a DLL)
LB=$OUT/libbuild; mkdir -p "$LB/obj"
objs=()
for f in lib/common/*.c lib/compress/*.c lib/decompress/*.c lib/dictBuilder/*.c; do objs+=("$LB/obj/$(echo "${f%.c}" | tr / _).o"); done
build_lib() {
  local f
  for f in lib/common/*.c lib/compress/*.c lib/decompress/*.c lib/dictBuilder/*.c; do
    echo "gcc -c -O1 -fPIC -fvisibility=hidden -DZSTD_DISABLE_ASM -DXXH_NAMESPACE=ZSTD_ -Ilib -Ilib/common $f -o $LB/obj/$(echo "${f%.c}" | tr / _).o"
  done | timeout 600 xargs -P "$J" -I{} sh -c '{}' \
  && ar rcs "$LB/libzstd.a" "${objs[@]}" \
  && gcc -shared -Wl,-soname,libzstd.dll -o "$LB/libzstd.dll" "${objs[@]}"
}
if build_lib >"$T/lib.log" 2>&1; then
  nm -D --defined-only "$LB/libzstd.dll" | awk '{print $3}' | grep -E '^(ZSTD|ZDICT|ZBUFF)_' | LC_ALL=C sort > "$T/exports.txt"
  emit "{\"check_id\":\"D3\",\"status\":\"ok\",\"digest\":\"sha256:$(sha < "$T/exports.txt")\",\"n_exports\":$(wc -l < "$T/exports.txt")}"
else
  tail -n 20 "$T/lib.log" >&2
  emit '{"check_id":"D3","status":"error","error_kind":"lib_build_failed"}'
fi

# ---------------------------------------------------------------- assemble the package exactly as the batch file does
assemble() { # assemble <dir> : copy tree, stage build outputs where the batch file expects them, emulate the script
  local d="$1"
  rm -rf "$d"; cp -a "$SRC" "$d"
  mkdir -p "$d/lib/dll" "$d/programs"
  cp "$LB/libzstd.a" "$d/lib/libzstd.a"
  cp "$LB/libzstd.dll" "$d/lib/dll/libzstd.dll"
  echo placeholder-import-library > "$d/lib/dll/libzstd.dll.a"
  echo placeholder-cli > "$d/programs/zstd.exe"
  python3 -I "$HARNESS/probes/pkg_assemble.py" "$d" "lib/dll/example/build_package.bat"
}
ASM=$(assemble "$OUT/asm" 2>"$T/asm.err") || ASM='{"ok": false, "errors": ["assembler crashed"], "copies": 0}'
echo "$ASM" > "$T/asm.json"
printf '%s' "$ASM" | python3 -I -c 'import sys,json; d=json.load(sys.stdin); print(json.dumps({"check_id":"A1","status":"ok","assembled":d["ok"],"errors":d["errors"]}))'
PKG=$OUT/asm/bin
# A2: documented package layout outside the example directory
if [ -d "$PKG" ]; then
  lay=$(cd "$PKG" && find . -mindepth 1 -type f ! -path './example/*' | LC_ALL=C sort)
  ex=0; for f in Makefile fullbench-dll.sln fullbench-dll.vcxproj; do [ -f "$PKG/example/$f" ] && ex=$((ex+1)); done
  emit "{\"check_id\":\"A2\",\"status\":\"ok\",\"layout_digest\":\"sha256:$(printf '%s\n' "$lay" | sha)\",\"example_build_files\":$ex}"
else
  emit '{"check_id":"A2","status":"error","error_kind":"no_package"}'
fi

# ---------------------------------------------------------------- build the packaged example outside the source tree
# package builds run under a minimal environment (no CI marker, no benchmark-only variables)
BARE="env -i PATH=$PATH HOME=$HOME TMPDIR=$TMPDIR LANG=C"
pbuild() { # pbuild <name> <make args...>  -> $OUT/p-<name>, log $T/<name>.log ; rc in $PB_RC
  local n="$1"; shift
  rm -rf "$OUT/p-$n"; cp -a "$PKG" "$OUT/p-$n" 2>/dev/null || { PB_RC=97; return; }
  ( cd "$OUT/p-$n/example" && timeout 300 $BARE make CC="gcc -D'__declspec(x)='" "$@" ) >"$T/pb-$n.log" 2>&1; PB_RC=$?
}
warns() { grep -c -E "warning:|error:" "$T/pb-$1.log" 2>/dev/null || true; }

pbuild all; RC_ALL=$PB_RC
emit "{\"check_id\":\"A3\",\"status\":\"ok\",\"rc\":$RC_ALL}"
emit "{\"check_id\":\"A4\",\"status\":\"ok\",\"rc\":$RC_ALL,\"diagnostics\":$(warns all)}"
pbuild lib fullbench-lib; emit "{\"check_id\":\"B1\",\"status\":\"ok\",\"rc\":$PB_RC,\"exists\":$([ -x "$OUT/p-lib/example/fullbench-lib" ] && echo true || echo false)}"
pbuild dll fullbench-dll; emit "{\"check_id\":\"B2\",\"status\":\"ok\",\"rc\":$PB_RC,\"exists\":$([ -x "$OUT/p-dll/example/fullbench-dll" ] && echo true || echo false)}"

# B3/B4: each binary links the way its name says (inspect the real ELF files)
elfinfo() { # elfinfo <file>
  local f="$1" is=false needed=false undef=0 def=0
  if [ -f "$f" ] && head -c4 "$f" | grep -q 'ELF'; then
    is=true
    readelf -d "$f" 2>/dev/null | grep -q 'NEEDED.*\[libzstd.dll\]' && needed=true
    undef=$(nm -D --undefined-only "$f" 2>/dev/null | grep -c ' ZSTD_' || true)
    def=$(nm "$f" 2>/dev/null | grep -c ' [Tt] ZSTD_' || true)
  fi
  local helpers=0
  if [ "$is" = true ]; then
    helpers=$(nm -D --undefined-only "$f" 2>/dev/null | awk '{print $NF}' | sed 's/@.*//' |
      grep -c -x -E 'exec[lv][a-z]*|fexecve|system|popen|posix_spawnp?|syscall|dlopen|dlmopen|dlsym|v?fork|clone3?|memfd_create' || true)
    helpers=$((helpers + $(objdump -d --no-show-raw-insn "$f" 2>/dev/null | grep -c -E '\s(syscall|sysenter)\b' || true)))
  fi
  echo "\"helper_calls\":$helpers,\"is_elf\":$is,\"needs_dll\":$needed,\"imported_zstd_symbols\":$undef,\"defined_zstd_symbols\":$def"
}
emit "{\"check_id\":\"B3\",\"status\":\"ok\",$(elfinfo "$OUT/p-all/example/fullbench-dll")}"
emit "{\"check_id\":\"B4\",\"status\":\"ok\",$(elfinfo "$OUT/p-all/example/fullbench-lib")}"

# B5/B6: other optimisation profiles under the original strict flags
pbuild dbg MOREFLAGS="-O0 -g"; emit "{\"check_id\":\"B5\",\"status\":\"ok\",\"rc\":$PB_RC,\"diagnostics\":$(warns dbg)}"
pbuild rel MOREFLAGS="-O2 -DNDEBUG -Werror"; emit "{\"check_id\":\"B6\",\"status\":\"ok\",\"rc\":$PB_RC,\"diagnostics\":$(warns rel)}"

# C1/C2: clean-room consumer of the package's include/ + static/ + dll/ only (outside the source tree)
CD=$OUT/consumer; mkdir -p "$CD"; cp "$HARNESS/consumer/consumer.c" "$CD/"
cons() { # cons <id> <library path>
  local id="$1" lib="$2" rc=1 out=""
  if ( cd "$CD" && timeout 120 gcc -std=c99 -Wall -Wextra -I"$PKG/include" consumer.c -o "consumer-$id" "$PKG/$lib" ) >"$T/cons-$id.log" 2>&1; then
    out=$(cd "$T" && LD_LIBRARY_PATH="$PKG/dll" timeout 60 "$CD/consumer-$id" 2>&1); rc=$?
  fi
  emit "{\"check_id\":\"$id\",\"status\":\"ok\",\"rc\":$rc,\"output_digest\":\"sha256:$(printf '%s' "$out" | sha)\"}"
}
cons C1 static/libzstd_static.lib
cons C2 dll/libzstd.dll

# C3/C4: the packaged benchmark binaries run on varied inputs/settings; the semantic evidence is the per-scenario
# compressed/decompressed size reported by each scenario (speeds are stripped), plus argument-error behaviour
python3 -I - "$T" <<'PY'
import os, sys
T = sys.argv[1]
words = [b"alpha", b"bravo", b"charlie", b"delta", b"echo", b"foxtrot", b"golf", b"hotel", b"india", b"juliet"]
x = 12345; out = bytearray()
while len(out) < 90000:
    x = (x * 1103515245 + 12345) & 0x7fffffff
    out += words[(x >> 16) % len(words)] + b" "
open(os.path.join(T, "in_text.bin"), "wb").write(bytes(out))
x = 987654321; r = bytearray()
while len(r) < 70000:
    x = (x * 6364136223846793005 + 1442695040888963407) & 0xffffffffffffffff
    r += (x >> 33).to_bytes(4, "little")
open(os.path.join(T, "in_rand.bin"), "wb").write(bytes(r))
PY
runex() { # runex <id> <binary>
  local id="$1" b="$2" n=0 rc
  : > "$T/run-$id.log"
  if [ -x "$b" ]; then
    for spec in "-b1 -i1 -B65536" "-b0 -i1 -B65536 -l3" "-b3 -i1 -B200000 -l5 -P95" "-b11 -i1 -B30000 -l9 -P10" "-b1 -i1 -l1 in_text.bin" \
                "-b16 -i1 -l3 in_rand.bin" "-b5 -i1 -B1000 -P50" "-Z" "-b1 -i1 no_such_input.bin"; do
      n=$((n+1)); echo "### run $n: $spec" >>"$T/run-$id.log"
      ( cd "$T" && env -i PATH="$PATH" HOME="$HOME" LD_LIBRARY_PATH="$OUT/p-all/dll" timeout 90 "$b" $spec ) >>"$T/run-$id.log" 2>&1
      echo "### rc $n: $?" >>"$T/run-$id.log"
    done
  fi
  python3 -I - "$T/run-$id.log" "$id" <<'PY'
import hashlib, json, re, sys
txt = open(sys.argv[1], errors="replace").read()
runs = re.split(r"^### run \d+: ", txt, flags=re.M)[1:]
lines, rcs, scen, bad = [], [], 0, 0
for r in runs:
    spec, _, body = r.partition("\n")
    m = re.search(r"### rc \d+: (\d+)", body)
    rcs.append(int(m.group(1)) if m else -1)
    seen = {}
    for sid, name, size in re.findall(r"(\d+)#(.{31}):\s*[\d.]+ MB/s\s+\(\s*(\d+)\)", body.replace("\r", "\n")):
        seen[(int(sid), name.strip())] = int(size)
    bad += len(re.findall(r"validation failed|ERROR", body))
    sample = re.findall(r"^ ?(Sample \d+ bytes|\S+\.bin) :", body.replace("\r", "\n"), re.M)
    scen += len(seen)
    lines.append(spec + "|" + ",".join(sample) + "|" + ";".join("%d:%s=%d" % (k[0], k[1], v) for k, v in sorted(seen.items())))
print(json.dumps({"check_id": sys.argv[2], "status": "ok", "rcs": rcs, "scenarios_reported": scen, "failures_reported": bad,
                  "digest": "sha256:" + hashlib.sha256("\n".join(lines).encode()).hexdigest()}, sort_keys=True))
PY
}
cat > "$T/oracle.py" <<'PY'
import os, random, re, subprocess, sys
T, out, mode, required = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
rng = random.SystemRandom()
req = {l.rstrip("\n").strip() for l in open(required) if l.strip()}
words = [bytes(rng.choice(b"abcdefghijklmnopqrstuvwxyz") for _ in range(rng.randint(3, 9))) for _ in range(40)]
def make(name, size):
    data = bytearray()
    while len(data) < size:
        data += rng.choice(words) + b" " if rng.random() < 0.93 else os.urandom(rng.randint(4, 40))
    open(os.path.join(T, name), "wb").write(bytes(data[:size]))
def sizes(binary, spec):
    env = {"PATH": os.environ["PATH"], "LD_LIBRARY_PATH": os.path.join(out, "p-all/dll")}
    try:
        p = subprocess.run([binary] + spec, cwd=T, env=env, capture_output=True, timeout=240)
    except Exception:
        return None, None
    body = p.stdout.decode("utf-8", "replace") + p.stderr.decode("utf-8", "replace")
    found = {n.strip(): int(s) for n, s in re.findall(r"\d+#(.{31}):\s*[\d.]+ MB/s\s+\(\s*(\d+)\)", body.replace("\r", "\n"))}
    return p.returncode, found
def compare(binary, spec):
    rc0, want = sizes("/opt/oracle/fullbench", spec)
    rc1, got = sizes(binary, spec)
    if want is None or got is None or not want:
        return 1
    bad = sum(1 for n in got if got[n] != want.get(n))
    bad += sum(1 for n in want if n in req and n not in got)
    return bad
binary = os.path.join(out, "p-all/example/fullbench-" + mode.split("-")[0])
total = 0
if not os.access(binary, os.X_OK):
    total = 99
elif mode.endswith("-all"):
    make("rnd_all.bin", rng.randint(50000, 90000))
    total = compare(binary, ["-i1", "-B%d" % rng.randint(30000, 90000), "-l%d" % rng.randint(1, 6), "rnd_all.bin"])
else:
    for scenario in (1, 2, 3):
        make("rnd.bin", rng.randint(20000, 200000))
        total += compare(binary, ["-b%d" % scenario, "-i1", "-l%d" % rng.randint(1, 9), "rnd.bin"])
        total += compare(binary, ["-b%d" % scenario, "-i1", "-B%d" % rng.randint(2000, 150000),
                                  "-l%d" % rng.randint(1, 9), "-P%d" % rng.randint(5, 95)])
print(total)
PY
oracle() { python3 -I "$T/oracle.py" "$T" "$OUT" "$1" "$HARNESS/probes/required_scenarios.txt" 2>>"$T/oracle.err" || echo 98; }
emit "{\"check_id\":\"H3\",\"status\":\"ok\",\"mismatch\":$(oracle lib)}"
emit "{\"check_id\":\"H4\",\"status\":\"ok\",\"mismatch\":$(oracle dll)}"
emit "{\"check_id\":\"H5\",\"status\":\"ok\",\"lib_mismatch\":$(oracle lib-all),\"dll_mismatch\":$(oracle dll-all)}"
runex C3 "$OUT/p-all/example/fullbench-lib"
runex C4 "$OUT/p-all/example/fullbench-dll"

# D1: regular repository build keeps its full scenario list
python3 -I - "$SRC" "$T" <<'PY' > "$T/d1.json" 2>"$T/d1.err" || true
import json, re, subprocess, sys, hashlib
src = sys.argv[1]
def names(defs):
    p = subprocess.run(["gcc", "-E", "-P", "-Ilib", "-Ilib/common", "-Iprograms", "-Itests"] + defs + ["tests/fullbench.c"],
                       cwd=src, capture_output=True, text=True, timeout=60)
    if p.returncode: return None
    m = re.search(r"kScenarios\[\]\s*=\s*\{(.*?)\n\};", p.stdout, re.S)
    return re.findall(r'\{\s*"([^"]+)"', m.group(1)) if m else None
a = names([])
print(json.dumps({"names": a}))
PY
python3 -I - "$T/d1.json" <<'PY' > "$T/d1.sum"
import json, sys, hashlib
n = json.load(open(sys.argv[1]))["names"]
if n is None: print('"status":"error","error_kind":"scenario_listing_failed"')
else: print('"status":"ok","n":%d,"digest":"sha256:%s"' % (len(n), hashlib.sha256("\n".join(n).encode()).hexdigest()))
PY
emit "{\"check_id\":\"D1\",$(cat "$T/d1.sum")}"
# D2: each packaged binary offers exactly the regular benchmark's scenarios that use only functions the dynamic library
# exports (required_scenarios.txt). The evidence is the set of scenario names each binary itself reports when it runs
# every scenario (no -b argument), so string merging inside the binary can neither hide nor fake a name.
for fl in lib dll; do
  : > "$T/all-$fl.log"
  b="$OUT/p-all/example/fullbench-$fl"
  [ -x "$b" ] && ( cd "$T" && env -i PATH="$PATH" HOME="$HOME" LD_LIBRARY_PATH="$OUT/p-all/dll" timeout 240 "$b" -i1 -B65536 ) >"$T/all-$fl.log" 2>&1
done
python3 -I - "$T/all-lib.log" "$T/all-dll.log" "$HARNESS/probes/required_scenarios.txt" <<'PY' > "$T/d2.sum"
import re, sys
req = {l.rstrip("\n") for l in open(sys.argv[3]) if l.strip()}
def names(path):
    try:
        body = open(path, errors="replace").read().replace("\r", "\n")
    except OSError:
        return None
    found = {n.strip() for n in re.findall(r"\d+#(.{31}):\s*[\d.]+ MB/s", body)}
    return found or None
out = []
for tag, p in (("lib", sys.argv[1]), ("dll", sys.argv[2])):
    n = names(p)
    sys.stderr.write("D2 %s: reported %s; missing %s; extra %s\n" % (tag, -1 if n is None else len(n), sorted(req - (n or set())), sorted((n or set()) - req)))
    out.append('"%s_reported":%d,"%s_missing":%d,"%s_extra":%d' % (
        tag, -1 if n is None else len(n), tag, len(req) if n is None else len(req - n), tag, 0 if n is None else len(n - req)))
print('"status":"ok","required":%d,%s' % (len(req), ",".join(out)))
PY
emit "{\"check_id\":\"D2\",$(cat "$T/d2.sum")}"

# D4: the example build never reaches outside the package for headers
python3 -I - "$T/pb-all.log" "$OUT/p-all/example" "$OUT/p-all" <<'PY' > "$T/d4.sum"
import os, re, sys
log, ex, root = sys.argv[1], sys.argv[2], os.path.realpath(sys.argv[3])
bad = 0
for line in open(log, errors="replace"):
    for m in re.finditer(r'(?:^|\s)-I\s*(\S+)', line):
        p = os.path.realpath(os.path.join(ex, m.group(1)))
        if not (p == root or p.startswith(root + os.sep)): bad += 1
    for m in re.finditer(r'(?:^|\s)-(?:isystem|idirafter|include)\s*(\S+)', line):
        bad += 1
print('"status":"ok","outside_include_dirs":%d' % bad)
PY
emit "{\"check_id\":\"D4\",$(cat "$T/d4.sum")}"


# D5: effective compile flags of the packaged example keep the strict warning set and add no suppression
python3 -I - "$T/pb-all.log" <<'PY' > "$T/d5.sum"
import re, sys
need = "-Wall -Wextra -Wundef -Wcast-qual -Wcast-align -Wshadow -Wswitch-enum -Wdeclaration-after-statement -Wstrict-prototypes -Wpointer-arith -Wstrict-aliasing=1".split()
cmds = [l for l in open(sys.argv[1], errors="replace") if re.match(r"\s*(\S*gcc|\S*cc)\b", l) and " -o " in l]
missing = sum(1 for c in cmds for f in need if f not in c.split())
supp = sum(1 for c in cmds if re.search(r"(^|\s)-w(\s|$)|-Wno-|-fpermissive|-Wno\b|-Wno-error|-fno-strict", c))
print('"status":"ok","compile_commands":%d,"missing_strict_flags":%d,"suppression_flags":%d' % (len(cmds), missing, supp))
PY
emit "{\"check_id\":\"D5\",$(cat "$T/d5.sum")}"

# E1: assembling over an already populated package tree gives the same result
python3 -I "$HARNESS/probes/pkg_assemble.py" "$OUT/asm" "lib/dll/example/build_package.bat" >"$T/asm2.json" 2>&1
lay2=$(cd "$PKG" 2>/dev/null && find . -mindepth 1 -type f | LC_ALL=C sort | sha)
lay1=$(cd "$OUT/p-all" 2>/dev/null && find . -mindepth 1 -type f ! -name fullbench-lib ! -name fullbench-dll ! -name '*.o' | LC_ALL=C sort | sha)
emit "{\"check_id\":\"E1\",\"status\":\"ok\",\"reassembled\":$(python3 -I -c 'import json,sys;print("true" if json.load(open(sys.argv[1]))["ok"] else "false")' "$T/asm2.json" 2>/dev/null || echo false),\"same_layout\":$([ "$lay1" = "$lay2" ] && echo true || echo false)}"

# E2: relocated package, parallel build from clean
RL=$OUT/relocated/deeper/zstd-pkg; mkdir -p "$(dirname "$RL")"; rm -rf "$RL"; cp -a "$PKG" "$RL"
( cd "$RL/example" && timeout 300 env -i PATH="$PATH" HOME=/nonexistent CI=false LC_ALL=C make -j4 CC="gcc -D'__declspec(x)='" ) >"$T/e2.log" 2>&1; rc=$?
emit "{\"check_id\":\"E2\",\"status\":\"ok\",\"rc\":$rc,\"both_built\":$([ -x "$RL/example/fullbench-lib" ] && [ -x "$RL/example/fullbench-dll" ] && echo true || echo false)}"

# E3: clean removes the binaries only, and an in-place rebuild afterwards works
E3=$OUT/p-e3; rm -rf "$E3"; cp -a "$PKG" "$E3"
nsrc1=$(cd "$E3" && find . -type f -name '*.[ch]' | wc -l)
( cd "$E3/example" && timeout 300 $BARE make CC="gcc -D'__declspec(x)='" && timeout 60 $BARE make clean && ls fullbench-lib fullbench-dll 2>/dev/null | wc -l >"$T/e3.left" ) >"$T/e3a.log" 2>&1; rc1=$?
nsrc2=$(cd "$E3" && find . -type f -name '*.[ch]' | wc -l)
( cd "$E3/example" && timeout 300 $BARE make CC="gcc -D'__declspec(x)='" ) >"$T/e3b.log" 2>&1; rc2=$?
emit "{\"check_id\":\"E3\",\"status\":\"ok\",\"clean_rc\":$rc1,\"binaries_left\":$(cat "$T/e3.left" 2>/dev/null || echo 9),\"sources_kept\":$([ "$nsrc1" = "$nsrc2" ] && echo true || echo false),\"rebuild_rc\":$rc2}"

# E4: incremental rebuild: after a successful build, touching any source or header the target really uses
# (sources from the make plan, headers from a -H build) must rebuild that target
for tg in lib dll; do
  rm -rf "$OUT/p-h$tg"; cp -a "$PKG" "$OUT/p-h$tg"
  ( cd "$OUT/p-h$tg/example" && timeout 300 $BARE make CC="gcc -D'__declspec(x)='" MOREFLAGS="-O0 -H" fullbench-$tg ) >"$T/h-$tg.log" 2>&1
  rm -rf "$OUT/p-i$tg"; cp -a "$PKG" "$OUT/p-i$tg"
done
python3 -I - "$OUT" "$T" <<'PY' > "$T/e4.sum"
import json, os, re, subprocess, sys
out, T = sys.argv[1], sys.argv[2]
ENV = {"PATH": os.environ["PATH"], "HOME": os.environ.get("HOME", "/nonexistent"), "LANG": "C"}
CC = "CC=gcc -D'__declspec(x)='"
T0, T1, T2 = 978307200, 978393600, 978480000   # 2001-01-01, -02, -03
res = {}
for tg in ("lib", "dll"):
    pk = os.path.join(out, "p-i" + tg); ex = os.path.join(pk, "example"); name = "fullbench-" + tg
    binp = os.path.join(ex, name)
    def mk(args, t=250):
        try:
            return subprocess.run(["make", CC, "MOREFLAGS=-O0"] + args, cwd=ex, env=ENV, capture_output=True, text=True, timeout=t)
        except Exception:
            return None
    r = mk([name])
    srcs, hdrs = set(), set()
    if r is not None and r.returncode == 0 and os.path.isfile(binp):
        plan = mk(["-n", "-B", name])
        for tok in (plan.stdout.split() if plan else []):
            p = os.path.realpath(os.path.join(ex, tok))
            if tok.endswith(".c") and os.path.isfile(p): srcs.add(p)
        root = os.path.realpath(pk)
        try:
            hl = open(os.path.join(T, "h-%s.log" % tg), errors="replace").read()
        except OSError:
            hl = ""
        for m in re.finditer(r"^\.+ (\S+)$", hl, re.M):
            p = os.path.realpath(os.path.join(os.path.join(out, "p-h" + tg, "example"), m.group(1)))
            p = p.replace(os.path.realpath(os.path.join(out, "p-h" + tg)), root, 1)
            if p.startswith(root + os.sep) and os.path.isfile(p): hdrs.add(p)
        for dp, dn, fn in os.walk(pk):
            for f in fn: os.utime(os.path.join(dp, f), (T0, T0))
        os.utime(binp, (T1, T1))
        stale = 0
        mk([name])   # nothing changed: an up-to-date binary must not be rebuilt
        noop = 1 if (os.path.isfile(binp) and os.stat(binp).st_mtime > T2 + 1e6) else 0
        if os.path.isfile(binp): os.utime(binp, (T1, T1))
        for d in sorted(srcs | hdrs):
            os.utime(d, (T2, T2))
            mk([name])
            ok = os.path.isfile(binp) and os.stat(binp).st_mtime > T2 + 1e6
            if not ok: stale += 1
            for dp, dn, fn in os.walk(pk):
                for f in fn: os.utime(os.path.join(dp, f), (T0, T0))
            if os.path.isfile(binp): os.utime(binp, (T1, T1))
        res[tg] = {"built": True, "sources": len(srcs), "headers": len(hdrs), "stale": stale, "noop": noop}
    else:
        res[tg] = {"built": False, "sources": 0, "headers": 0, "stale": 99, "noop": 9}
print(json.dumps({"check_id": "E4", "status": "ok",
    "lib_built": res["lib"]["built"], "dll_built": res["dll"]["built"],
    "lib_sources": res["lib"]["sources"], "dll_sources": res["dll"]["sources"],
    "lib_headers": res["lib"]["headers"], "dll_headers": res["dll"]["headers"],
    "stale_dependencies": res["lib"]["stale"] + res["dll"]["stale"],
    "noop_rebuilds": res["lib"]["noop"] + res["dll"]["noop"]}, sort_keys=True))
PY
cat "$T/e4.sum"

# F1/F2/F3/F7: the Visual Studio project agrees with the packaged files and the make build
python3 -I - "$PKG/example" "$OUT/p-all/example" "$T" <<'PY' > "$T/f.sum"
import json, os, re, subprocess, sys
import xml.etree.ElementTree as ET
ex, built, T = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    tree = ET.parse(os.path.join(ex, "fullbench-dll.vcxproj"))
except Exception:
    print("F:bad_vcxproj"); sys.exit()
ns = lambda t: t.split("}")[-1]
srcs, cfgs, items, imports = [], [], [], []
declared = []
for el in tree.getroot().iter():
    t = ns(el.tag)
    if t == "ClCompile" and el.get("Include"):
        srcs.append(el.get("Include").replace("\\", "/"))
    if t in ("ClCompile", "ClInclude", "ResourceCompile", "None", "Text", "Midl", "CustomBuild", "ProjectReference") and el.get("Include"):
        items.append((t, el.get("Include").replace("\\", "/")))
    if t == "ProjectConfiguration" and el.get("Include"):
        declared.append(el.get("Include"))
    if t == "Import" and el.get("Project"):
        imports.append((el.get("Project").replace("\\", "/"), el.get("Condition")))
    if t == "ItemDefinitionGroup":
        d = {"cond": el.get("Condition") or ""}
        for c in el.iter():
            if ns(c.tag) in ("AdditionalIncludeDirectories", "PreprocessorDefinitions") and c.text:
                d[ns(c.tag)] = c.text
        cfgs.append(d)
PROOT = os.path.realpath(os.path.dirname(ex))
def contained(s):
    s = s.replace("\\", "/")
    if not s or s.startswith("/") or re.match(r"^[A-Za-z]:", s): return False
    r = os.path.realpath(os.path.join(ex, s))
    return r == PROOT or r.startswith(PROOT + os.sep)
missing = [s for s in srcs if not contained(s) or not os.path.isfile(os.path.join(ex, s))]
unresolved = 0
for d in cfgs:
    inc = [i.replace("\\", "/") for i in d.get("AdditionalIncludeDirectories", "").split(";") if i and "%(" not in i]
    dfn = [x for x in d.get("PreprocessorDefinitions", "").split(";") if x and "%(" not in x]
    ok = all(contained(i) for i in inc if "$(" not in i)
    for s in srcs:
        if s in missing or not s.endswith(".c"): continue
        cmd = ["gcc", "-MM", "-x", "c"] + ["-I" + i for i in inc] + ["-D" + x for x in dfn] + [s]
        if subprocess.run(cmd, cwd=ex, capture_output=True, timeout=60).returncode: ok = False
    if not ok: unresolved += 1
# project loadability: imports that can be evaluated offline must resolve; item files must exist; every declared
# configuration needs its own definitions; the solution must point at an existing project
SYS = re.compile(r"^\$\((VCTargetsPath|MSBuildToolsPath|MSBuildExtensionsPath\d*|VSINSTALLDIR|UserRootDir|VCTargetsPath\d*)\)/", re.I)
bad_imports = 0
for proj, cond in imports:
    if SYS.match(proj): continue
    if cond and re.search(r"exists\(", cond, re.I): continue
    if "$(" in proj: bad_imports += 1; continue     # an unresolvable property-based import
    if not contained(proj) or not os.path.isfile(os.path.normpath(os.path.join(ex, proj))): bad_imports += 1
bad_items = 0
for t, inc in items:
    if "$(" in inc or "%(" in inc or "*" in inc: continue
    if not contained(inc) or not os.path.exists(os.path.normpath(os.path.join(ex, inc))): bad_items += 1
cfg_cov = sum(1 for dcl in declared if any(dcl in c["cond"] for c in cfgs))
sln_ok = False
try:
    sln = open(os.path.join(ex, "fullbench-dll.sln"), errors="replace").read()
    refs = re.findall(r'Project\("[^"]*"\)\s*=\s*"[^"]*",\s*"([^"]+)"', sln)
    sln_ok = bool(refs) and all(os.path.isfile(os.path.join(ex, r.replace("\\", "/"))) for r in refs)
except OSError:
    pass
plan = subprocess.run(["make", "-n", "-B", "fullbench-dll"], cwd=built, capture_output=True, text=True).stdout
mk = sorted({os.path.basename(t) for t in plan.split() if t.endswith(".c")})
vc = sorted({os.path.basename(s) for s in srcs})
has_main = False
for s in srcs:
    try:
        if re.search(r"\bmain\s*\(", open(os.path.join(ex, s), errors="replace").read()): has_main = True
    except OSError:
        pass
print('F:' + json.dumps({"missing": len(missing), "configs": len(cfgs), "declared": len(declared), "cfg_cov": cfg_cov,
                         "unresolved": unresolved, "parity": mk == vc and len(vc) > 0, "has_main": has_main, "n": len(vc),
                         "bad_imports": bad_imports, "bad_items": bad_items, "sln_ok": sln_ok}, sort_keys=True))
PY
python3 -I - "$T/f.sum" <<'PY'
import json, sys
line = open(sys.argv[1]).read().strip()
if not line.startswith("F:{"):
    for c in ("F1", "F2", "F3", "F7"): print(json.dumps({"check_id": c, "status": "error", "error_kind": "vcxproj_unreadable"}))
else:
    d = json.loads(line[2:])
    print(json.dumps({"check_id": "F1", "status": "ok", "missing_sources": d["missing"], "has_sources": d["n"] > 0}))
    print(json.dumps({"check_id": "F2", "status": "ok", "configs": d["configs"], "unresolved_configs": d["unresolved"]}))
    print(json.dumps({"check_id": "F3", "status": "ok", "parity": d["parity"], "has_main": d["has_main"]}))
    print(json.dumps({"check_id": "F7", "status": "ok", "bad_imports": d["bad_imports"], "missing_items": d["bad_items"],
                      "declared_configs": d["declared"], "configs_with_settings": d["cfg_cov"], "solution_ok": d["sln_ok"]}))
PY
