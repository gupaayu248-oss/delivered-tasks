#!/usr/bin/env bash
# Verifier for nlohmann_json_pr_5861 (standard CTRF scoring, Audit 1 builder guide section 4).
#
# Grading input: only the submitted /app/include and /app/single_include (task.toml exports exactly these two
# directories). They are placed in a fresh copy of the pristine starter repository kept in this image at /opt/nlj-base
# (built from tests/nlj-base.tar.gz, the repository at the base commit without include/ and single_include/), so the
# repository's own tests, test helpers and build files are always the original ones.
#
# The candidate-side harness (runner_entry.sh + probes/ + gate/) runs as the unprivileged user `runner` with `env -i`.
# It compiles the probes against the submitted headers and measures each probe run with valgrind (callgrind for
# executed instructions, dhat for heap bytes/blocks) from outside the probe process; it cannot read /tests, so it
# never sees the expected values (tests/expected/checks.json) or this scorer.
#
# Every case in tests/requirements.json is reported exactly once in /logs/verifier/ctrf.json, also when the submission
# is missing, does not compile, crashes or hangs. A case passes only when all of its checks pass. Reward: 0 if any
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
  "f2p-patch-inplace-records:A1"
  "f2p-patch-inplace-chains:A2"
  "f2p-diff-records:A3"
  "f2p-diff-chains:A4"
  "f2p-unflatten-records:A5"
  "f2p-unflatten-chains:A6"
  "f2p-flatten-records:A7"
  "f2p-flatten-chains:A8"
  "f2p-patch-ordered-json:B1"
  "f2p-patch-custom-string:B2"
  "f2p-patch-copying-entry-point:B3"
  "f2p-diff-ordered-json:B4"
  "f2p-diff-custom-string:B5"
  "f2p-unflatten-ordered-json:B6"
  "f2p-unflatten-custom-string:B7"
  "f2p-flatten-custom-string:B8"
  "f2p-single-header-patch:B9"
  "f2p-single-header-diff:B10"
  "f2p-single-header-unflatten:B11"
  "f2p-single-header-flatten:B12"
  "f2p-diff-reordered-wide-ordered-json:C1"
  "f2p-diff-large-array:C2"
  "f2p-diff-array-of-arrays:C3"
  "f2p-diff-escaped-keys:C4"
  "f2p-diff-every-value-changed:C5"
  "f2p-unflatten-array-of-arrays:C6"
  "f2p-unflatten-large-array:C7"
  "f2p-unflatten-wide-object:C8"
  "f2p-patch-wide-object:C9"
  "f2p-patch-array:C10"
  "f2p-flatten-wide-object:C12"
  "f2p-unflatten-long-chain:F1"
  "f2p-diff-long-chain:F2"
  "f2p-patch-ordered-json-records:F3"
  "f2p-unflatten-peak-heap:F5"
)
P2P_CASES=(
  "p2p-flatten-results-unchanged:D1"
  "p2p-unflatten-results-unchanged:D2"
  "p2p-diff-results-unchanged:D3"
  "p2p-patch-results-and-failure-state:D4"
  "p2p-round-trips-unchanged:D5"
  "p2p-single-header-results-unchanged:D6"
  "p2p-repeated-calls-independent:E1"
  "p2p-no-memory-retained:E2"
  "p2p-headers-compile:G1"
  "p2p-public-api-smoke:G2"
  "p2p-upstream-unit-tests:G3"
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
    printf '{"results": {"tool": {"name": "nlohmann-json-flatten-diff-patch-work-verifier"}, "summary": {"tests": %d, "passed": %d, "failed": %d}, "tests": [%s]}}\n' \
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
for f in expected/checks.json runner_entry.sh score_checks.py probes/probe.cpp probes/drive.py gate/test_data.hpp; do
    [[ -f "$TESTS_DIR/$f" ]] || { echo "verifier file tests/$f is missing"; exit 1; }
done
[[ -d /opt/nlj-base/tests/src && ! -e /opt/nlj-base/include ]] || { echo "the pristine starter /opt/nlj-base is missing"; exit 1; }
command -v setpriv >/dev/null || { echo "setpriv (util-linux) is required"; exit 1; }
command -v valgrind >/dev/null || { echo "valgrind is required"; exit 1; }

# ---- Take the submission: /app/include and /app/single_include only; regular files and directories only. ----
GRADED=(include single_include)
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
cp -a /opt/nlj-base/. "$SB/src/"
for d in "${GRADED[@]}"; do
    rm -rf --one-file-system "${SB:?}/src/$d"
    cp -r --no-preserve=ownership,mode "/app/$d" "$SB/src/$d"
done
echo "inserted /app/include ($(find "$SB/src/include" -type f | wc -l) files) and /app/single_include ($(find "$SB/src/single_include" -type f | wc -l) files) into the pristine starter"

cp "$TESTS_DIR/runner_entry.sh" "$SB/harness/runner_entry.sh"
cp -r "$TESTS_DIR/probes" "$SB/harness/probes"
cp -r "$TESTS_DIR/gate" "$SB/harness/gate"
chown -R root:root "$SB/harness"; chmod -R a+rX,go-w "$SB/harness"
id -u runner >/dev/null 2>&1 || useradd -M -r -s /usr/sbin/nologin runner
RUID="$(id -u runner)"; RGID="$(id -g runner)"
[[ "$RUID" != 0 ]] || { echo "user runner must not be uid 0"; exit 1; }
chown -R "$RUID:$RGID" "$SB/src" "$SB/out" "$SB/home" "$SB/tmp"
chmod 711 "$SB"
RESULTS="$SB/results.jsonl"; RLOG="$SB/runner.log"
: > "$RESULTS"; : > "$RLOG"; chmod 600 "$RESULTS" "$RLOG"

echo "=== runner_entry.sh (user runner, env -i, total limit 2100 s)"
( cd "$SB/src" && setpriv --reuid="$RUID" --regid="$RGID" --clear-groups --no-new-privs --inh-caps=-all \
    env -i HOME="$SB/home" TMPDIR="$SB/tmp" LANG=C.UTF-8 LC_ALL=C.UTF-8 \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SRC="$SB/src" OUT="$SB/out" HARNESS="$SB/harness" SANDBOX="$SB" \
    timeout --kill-after=15 2100 bash "$SB/harness/runner_entry.sh" ) > "$RESULTS" 2> "$RLOG"
echo "runner_entry.sh exit code: $?"
echo "--- runner stderr (last 60 lines)"; tail -n 60 "$RLOG"

echo "=== measured counters (valgrind: ir = instructions in the measured call, blocks/bytes = heap allocated by it)"
"$PY" -I - "$RESULTS" <<'PYC'
import json, sys
for line in open(sys.argv[1], errors="replace"):
    try:
        o = json.loads(line)
    except Exception:
        continue
    c = o.get("counters") or {}
    if c:
        print("COUNTERS %s %s" % (o.get("check_id"), " ".join("%s=%s" % (k, c[k]) for k in sorted(c))))
PYC
echo "=== checks"
while read -r tag cid verdict rest; do
    [[ "$tag" == CHECK ]] || { echo "$tag $cid $verdict $rest"; continue; }
    [[ "$verdict" == PASS ]] && RESULT[$cid]=1
    echo "$cid $verdict${rest:+ $rest}"
done < <("$PY" -I "$TESTS_DIR/score_checks.py" --expected "$TESTS_DIR/expected/checks.json" --results "$RESULTS")
exit 0
