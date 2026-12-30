#!/usr/bin/env bash
# Verifier for facebook_zstd_pr_4993 (standard CTRF scoring, Audit 1 builder guide section 4).
#
# Grading input: only the submitted /app/lib, /app/programs and /app/tests (task.toml exports exactly these three
# directories). They are placed in a fresh copy of the pristine starter repository kept in this image at
# /opt/zstd-base (built from tests/zstd-base.tar.gz); the original lib/Makefile and tests/Makefile are put back and
# build outputs (tests/wipe list below) are removed, so the regular repository benchmark build is always the original
# one and stale binaries cannot help. Everything else (build/, contrib/, top-level files ...) is the original.
#
# Root-side inspection (root_checks.py: suppression inventory, shipped files, Visual Studio policy) reads the prepared
# tree before any candidate code runs. The candidate-side harness (runner_entry.sh + probes/ + consumer/) then runs as
# the unprivileged user `runner` with `env -i`; it cannot read /tests, so it never sees the expected values
# (tests/expected/checks.json) or this scorer.
#
# Every case in tests/requirements.json is reported exactly once in /logs/verifier/ctrf.json, also when the submission
# is missing, does not build, crashes or hangs. A case passes only when all of its checks pass. Reward: 0 if any
# PASS_TO_PASS case fails, otherwise passed FAIL_TO_PASS cases / all FAIL_TO_PASS cases; the same number is written to
# /logs/verifier/reward.txt.
set -uo pipefail
umask 022

out=/logs/verifier
mkdir -p "$out"
rm -f "$out/ctrf.json" "$out/reward.txt" "$out/reward.json"
TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# Case table: "<case id>:<check ids>". Check ids are the ones in tests/expected/checks.json and tests/manifest.json.
F2P_CASES=(
  "f2p-package-example-builds:A3"
  "f2p-package-zero-diagnostics:A4"
  "f2p-static-flavour-builds-alone:B1"
  "f2p-dynamic-flavour-builds-alone:B2"
  "f2p-dynamic-flavour-links-dll:B3"
  "f2p-static-flavour-embeds-library:B4"
  "f2p-debug-profile-clean:B5"
  "f2p-ndebug-profile-clean:B6"
  "f2p-static-flavour-runs-correctly:C3 H3"
  "f2p-dynamic-flavour-runs-correctly:C4 H4"
  "f2p-exact-exported-scenarios:D2 H5"
  "f2p-strict-flags-kept:D5"
  "f2p-relocated-parallel-build:E2"
  "f2p-clean-then-rebuild:E3"
  "f2p-incremental-rebuilds:E4"
  "f2p-vs-headers-resolve:F2"
)
P2P_CASES=(
  "p2p-repo-benchmark-builds:G1"
  "p2p-repo-benchmark-runs:G2"
  "p2p-repo-scenario-list:D1"
  "p2p-package-assembles:A1"
  "p2p-package-layout-intact:A2"
  "p2p-consumer-links-static-library:C1"
  "p2p-consumer-links-dll:C2"
  "p2p-dll-exports-unchanged:D3"
  "p2p-no-outside-header-dirs:D4"
  "p2p-reassembly-stable:E1"
  "p2p-vs-sources-in-package:F1"
  "p2p-vs-make-source-parity:F3"
  "p2p-no-new-suppressions:F4"
  "p2p-shipped-files-and-logic-kept:F5"
  "p2p-vs-diagnostic-policy-kept:F6"
  "p2p-vs-project-structure-resolves:F7"
)

declare -A RESULT=()
case_passed() {
    local check
    for check in $1; do
        [[ "${RESULT[$check]:-0}" == 1 ]] || return 1
    done
    return 0
}

write_report() {
    local entry id checks rows="" sep="" tests=0 passed=0 failed=0
    local f2p_total=0 f2p_passed=0 p2p_failed=0 status
    for entry in "${F2P_CASES[@]}" "${P2P_CASES[@]}"; do
        id=${entry%%:*}; checks=${entry#*:}
        if case_passed "$checks"; then status=passed; passed=$((passed + 1)); else status=failed; failed=$((failed + 1)); fi
        tests=$((tests + 1))
        if [[ "$id" == f2p-* ]]; then
            f2p_total=$((f2p_total + 1)); [[ "$status" == passed ]] && f2p_passed=$((f2p_passed + 1))
        elif [[ "$status" == failed ]]; then
            p2p_failed=$((p2p_failed + 1))
        fi
        echo "CASE $id $status"
        rows+="${sep}{\"name\": \"$id\", \"status\": \"$status\"}"; sep=", "
    done
    printf '{"results": {"tool": {"name": "zstd-dll-example-package-verifier"}, "summary": {"tests": %d, "passed": %d, "failed": %d}, "tests": [%s]}}\n' \
        "$tests" "$passed" "$failed" "$rows" > "$out/ctrf.json"
    if (( p2p_failed > 0 || f2p_passed == 0 )); then
        echo 0 > "$out/reward.txt"
    elif (( f2p_passed == f2p_total )); then
        echo 1 > "$out/reward.txt"
    else
        awk -v p="$f2p_passed" -v t="$f2p_total" 'BEGIN { printf "%.6f\n", p / t }' > "$out/reward.txt"
    fi
    chmod 644 "$out/ctrf.json" "$out/reward.txt" 2>/dev/null
    echo "REWARD $(cat "$out/reward.txt") (FAIL_TO_PASS $f2p_passed/$f2p_total, PASS_TO_PASS failures $p2p_failed)"
    [[ -n "${SB:-}" && -d "$SB" ]] && rm -rf --one-file-system "$SB"
}
trap write_report EXIT

[[ "$(id -u)" == 0 ]] || { echo "the verifier must run as root"; exit 1; }
PY=/usr/bin/python3
unset PYTHONPATH PYTHONHOME PYTHONSTARTUP PYTHONUSERBASE LD_PRELOAD LD_AUDIT
export LC_ALL=C.UTF-8 LANG=C.UTF-8

# Hidden material is root-only from here on.
chown -R root:root "$TESTS_DIR" 2>/dev/null
chmod -R go-rwx "$TESTS_DIR" 2>/dev/null
for f in expected/checks.json runner_entry.sh score_checks.py root_checks.py probes/pkg_assemble.py \
         probes/required_scenarios.txt consumer/consumer.c; do
    [[ -f "$TESTS_DIR/$f" ]] || { echo "verifier file tests/$f is missing"; exit 1; }
done
[[ -d /opt/zstd-base/lib && -d /opt/zstd-base/tests ]] || { echo "the pristine starter /opt/zstd-base is missing"; exit 1; }
command -v setpriv >/dev/null || { echo "setpriv (util-linux) is required"; exit 1; }

# ---- Take the submission: /app/lib, /app/programs, /app/tests only; regular files and directories only. ----
GRADED=(lib programs tests)
[[ -L /app ]] && { echo "/app is a symbolic link"; exit 1; }
for d in "${GRADED[@]}"; do
    if [[ -L "/app/$d" || ! -d "/app/$d" ]]; then
        echo "the submitted artifact /app/$d is missing, is not a directory or is a symbolic link"
        exit 1
    fi
    bad="$(find "/app/$d" ! -type f ! -type d -print -quit)"
    if [[ -n "$bad" ]]; then
        echo "refusing symbolic links and special files inside /app/$d (first: $bad)"
        exit 1
    fi
done

SB="$(mktemp -d /var/tmp/grade-XXXXXX)"
mkdir -p "$SB"/{src,out,home,tmp,harness}
cp -a /opt/zstd-base/. "$SB/src/"
for d in "${GRADED[@]}"; do
    rm -rf --one-file-system "${SB:?}/src/$d"
    cp -r --no-preserve=ownership,mode "/app/$d" "$SB/src/$d"
done
# The regular repository benchmark build stays the original one.
for f in lib/Makefile tests/Makefile; do
    cp --no-preserve=ownership,mode "/opt/zstd-base/$f" "$SB/src/$f"
done
# Build outputs and package staging never carry over from the agent's tree.
"$PY" -I - "$SB/src" <<'PY'
import fnmatch, os, shutil, sys
root = sys.argv[1]
pats = ["bin/*", "*.o", "*.a", "*.so", "*.so.*", "*.dll", "*.lib", "*.exe", "fullbench-lib", "fullbench-dll",
        "tests/fullbench", "tests/fullbench32", "programs/zstd", "programs/zstd32", "lib/obj", "programs/obj"]
gone = []
for dp, dn, fn in os.walk(root, topdown=True):
    for name in list(dn) + fn:
        p = os.path.join(dp, name); rel = os.path.relpath(p, root).replace(os.sep, "/")
        if any(fnmatch.fnmatchcase(rel, x) or ("/" not in x and fnmatch.fnmatchcase(name, x)) for x in pats):
            if os.path.isdir(p) and not os.path.islink(p):
                shutil.rmtree(p); dn.remove(name) if name in dn else None
            else:
                os.remove(p)
            gone.append(rel)
# No prebuilt program travels with the sources: any binary file that is not the repository's own is removed, whatever its name.
for d in ("lib", "programs", "tests"):
    for dp, dn, fn in os.walk(os.path.join(root, d)):
        for name in fn:
            p = os.path.join(dp, name); rel = os.path.relpath(p, root)
            data = open(p, "rb").read()
            if not (data.startswith((b"\x7fELF", b"!<arch>", b"MZ")) or b"\0" in data):
                continue
            q = os.path.join("/opt/zstd-base", rel)
            if os.path.isfile(q) and open(q, "rb").read() == data:
                continue
            os.remove(p); gone.append(rel.replace(os.sep, "/"))
            print("removed prebuilt or binary file: " + rel)
print("wiped %d build/staging path(s)%s" % (len(gone), (": " + ", ".join(gone[:8])) if gone else ""))
PY

echo "=== root_checks.py (inspection of the prepared tree, before any candidate code runs)"
ROOTRES="$SB/root_results.jsonl"
"$PY" -I "$TESTS_DIR/root_checks.py" --src "$SB/src" --pristine /opt/zstd-base > "$ROOTRES" 2> "$SB/root_checks.log" \
    || echo "root_checks.py exited non-zero (its checks fail closed)"
cat "$ROOTRES"; tail -n 20 "$SB/root_checks.log"

cp "$TESTS_DIR/runner_entry.sh" "$SB/harness/runner_entry.sh"
cp -r "$TESTS_DIR/probes" "$SB/harness/probes"
cp -r "$TESTS_DIR/consumer" "$SB/harness/consumer"
chown -R root:root "$SB/harness"; chmod -R a+rX,go-w "$SB/harness"
id -u runner >/dev/null 2>&1 || useradd -M -r -s /usr/sbin/nologin runner
RUID="$(id -u runner)"; RGID="$(id -g runner)"
[[ "$RUID" != 0 ]] || { echo "user runner must not be uid 0"; exit 1; }
chown -R "$RUID:$RGID" "$SB/src" "$SB/out" "$SB/home" "$SB/tmp"
chmod 711 "$SB"
RESULTS="$SB/results.jsonl"; RLOG="$SB/runner.log"
: > "$RESULTS"; : > "$RLOG"; chmod 600 "$RESULTS" "$RLOG"

echo "=== runner_entry.sh (user runner, env -i, total limit 1500 s)"
( cd "$SB/src" && setpriv --reuid="$RUID" --regid="$RGID" --clear-groups --no-new-privs --inh-caps=-all \
    env -i HOME="$SB/home" TMPDIR="$SB/tmp" LANG=C.UTF-8 LC_ALL=C.UTF-8 PATH=/usr/local/bin:/usr/bin:/bin \
    SRC="$SB/src" OUT="$SB/out" HARNESS="$SB/harness" SANDBOX="$SB" \
    timeout --kill-after=15 1500 bash "$SB/harness/runner_entry.sh" ) > "$RESULTS" 2> "$RLOG"
echo "runner_entry.sh exit code: $?"
echo "--- runner stderr (last 60 lines)"; tail -n 60 "$RLOG"

# Root-side checks come only from root_checks.py; any line the candidate side printed for those ids is discarded.
ALL="$SB/all_results.jsonl"
"$PY" -I - "$RESULTS" "$ROOTRES" > "$ALL" <<'PY'
import json, sys
ROOT_IDS = {"F4", "F5", "F6"}
for path, keep_root in ((sys.argv[1], False), (sys.argv[2], True)):
    for line in open(path, errors="replace"):
        try:
            cid = json.loads(line).get("check_id")
        except Exception:
            continue
        if (cid in ROOT_IDS) == keep_root:
            print(line.rstrip("\n"))
PY

echo "=== checks"
while read -r tag cid verdict rest; do
    [[ "$tag" == CHECK ]] || { echo "$tag $cid $verdict $rest"; continue; }
    [[ "$verdict" == PASS ]] && RESULT[$cid]=1
    echo "$cid $verdict${rest:+ $rest}"
done < <("$PY" -I "$TESTS_DIR/score_checks.py" --expected "$TESTS_DIR/expected/checks.json" --results "$ALL")
exit 0
