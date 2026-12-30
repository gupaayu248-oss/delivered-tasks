#!/usr/bin/env bash
# Verifier for vitest_dev_vitest_pr_11750 (standard CTRF scoring, Audit 1 builder guide section 4).
#
# Grading input: only the submitted /app/packages/vitest/src, /app/packages/utils/src and /app/packages/web-worker/src
# (task.toml artifacts), regular files only. They are placed in a fresh copy of the pristine starter repository kept in
# this image at /opt/vitest-base, which has every other file of the base commit (package manifests, lockfile, build
# configuration, test/, ...) but none of those three directories, so a missing submitted file stays missing. The
# dependencies come from the root-owned vendored archive in /opt/vendor. The candidate-side harness
# (runner_entry.sh + probes/) runs as the unprivileged user `runner` with `env -i`; it cannot read /tests, so it never
# sees the expected values (tests/expected/checks.json) or the scorer. Work is measured by exact character counts of
# the compiled module source and of inline source-map payloads (transformed results, inspector script sources),
# results by SHA-256 digests of the public test values; no clocks.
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
  "f2p-threads-pool-no-inline-map:A1"
  "f2p-forks-pool-no-inline-map:A2"
  "f2p-vmthreads-pool-no-inline-map:A3"
  "f2p-vmforks-pool-no-inline-map:A4"
  "f2p-larger-transformed-source:A5"
  "f2p-shuffled-module-graph:C1"
  "f2p-prime-size-dependency:C2"
  "f2p-shuffled-power-of-two-dependency:C3"
  "f2p-warm-dependency-threads:B1"
  "f2p-warm-dependency-forks:B2"
  "f2p-in-process-server-runner:B4"
  "f2p-cached-dependency-reload:B3"
  "f2p-cache-initial-load:E1"
  "f2p-cache-repeat-load:E2"
  "f2p-rehydrated-graph-map:E3"
  "f2p-ordinary-after-debugger-closes:F2"
  "f2p-mapped-error-parity:D1"
  "f2p-retry-after-missing-import:D4"
  "f2p-marker-like-source-text:F3"
  "f2p-edit-first-cycle:E4"
  "f2p-edit-second-cycle:E5"
)
P2P_CASES=(
  "p2p-debugger-source-map:F1"
  "p2p-missing-import-failure:D3"
  "p2p-existing-tests:G1 G2"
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
    printf '{"results": {"tool": {"name": "vitest-source-map-work-verifier"}, "summary": {"tests": %d, "passed": %d, "failed": %d}, "tests": [%s]}}\n' \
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
unset PYTHONPATH PYTHONHOME PYTHONSTARTUP PYTHONUSERBASE LD_PRELOAD LD_AUDIT NODE_OPTIONS NODE_PATH
export LC_ALL=C.UTF-8 LANG=C.UTF-8

# Hidden material is root-only from here on.
chown -R root:root "$TESTS_DIR" 2>/dev/null
chmod -R go-rwx "$TESTS_DIR" 2>/dev/null
for f in expected/checks.json runner_entry.sh probes/probe.mjs probes/runtime-rollup.config.mjs score_checks.py; do
    [[ -f "$TESTS_DIR/$f" ]] || { echo "verifier file tests/$f is missing"; exit 1; }
done
[[ -d /opt/vitest-base && -f /opt/vendor/deps.tar && -f /opt/vendor/pnpm/bin/pnpm.cjs ]] || { echo "the pristine starter or the vendored dependencies are missing"; exit 1; }

# ---- Take the submission: the three graded directories, regular files and directories only. ----
GRADED=(packages/vitest/src packages/utils/src packages/web-worker/src)
[[ -L /app || ! -d /app ]] && { echo "/app is missing or is a symbolic link"; exit 1; }
for d in "${GRADED[@]}"; do
    if [[ -L "/app/$d" || -L "/app/${d%/src}" || -L "/app/packages" || ! -d "/app/$d" ]]; then
        echo "the submitted artifact /app/$d is missing or is (under) a symbolic link"
        exit 1
    fi
    bad="$(find "/app/$d" ! -type f ! -type d -print -quit)"
    if [[ -n "$bad" ]]; then
        echo "refusing symbolic links and special files in the submitted $d/ (first: $bad)"
        exit 1
    fi
    echo "files taken from the submitted $d/: $(find "/app/$d" -type f | wc -l)"
done

SB="$(mktemp -d /var/tmp/grade-XXXXXX)"
mkdir -p "$SB"/{src,out,home,tmp,harness}
cp -a /opt/vitest-base/. "$SB/src/"
for d in "${GRADED[@]}"; do
    rm -rf "${SB:?}/src/$d"
    cp -r --no-preserve=ownership,mode "/app/$d" "$SB/src/$d"
done
cp "$TESTS_DIR/runner_entry.sh" "$SB/harness/runner_entry.sh"
cp -r "$TESTS_DIR/probes" "$SB/harness/probes"
chown -R root:root "$SB/harness"; chmod -R a+rX,go-w "$SB/harness"
id -u runner >/dev/null 2>&1 || useradd -M -r -s /usr/sbin/nologin runner
RUID="$(id -u runner)"; RGID="$(id -g runner)"
chown -R "$RUID:$RGID" "$SB/src" "$SB/out" "$SB/home" "$SB/tmp"
chmod 711 "$SB"
RESULTS="$SB/results.jsonl"; RLOG="$SB/runner.log"
: > "$RESULTS"; : > "$RLOG"; chmod 600 "$RESULTS" "$RLOG"

echo "=== runner_entry.sh (user runner, env -i, total limit 2100 s)"
( cd "$SB/src" && setpriv --reuid="$RUID" --regid="$RGID" --clear-groups --no-new-privs --inh-caps=-all \
    env -i HOME="$SB/home" TMPDIR="$SB/tmp" LANG=C.UTF-8 LC_ALL=C.UTF-8 NO_COLOR=1 \
    PATH=/usr/local/bin:/usr/bin:/bin PNPM_CONFIG_OFFLINE=true PNPM_CONFIG_VERIFY_DEPS_BEFORE_RUN=false \
    SRC="$SB/src" OUT="$SB/out" HARNESS="$SB/harness" \
    timeout --kill-after=15 2100 bash "$SB/harness/runner_entry.sh" ) > "$RESULTS" 2> "$RLOG"
echo "runner_entry.sh exit code: $?"
pkill -KILL -u "$RUID" 2>/dev/null
echo "--- runner stderr (last 60 lines)"; tail -n 60 "$RLOG"

echo "=== checks"
while read -r tag cid verdict rest; do
    [[ "$tag" == CHECK ]] || { echo "$tag $cid $verdict $rest"; continue; }
    [[ "$verdict" == PASS ]] && RESULT[$cid]=1
    echo "$cid $verdict${rest:+ $rest}"
done < <("$PY" -I "$TESTS_DIR/score_checks.py" --expected "$TESTS_DIR/expected/checks.json" --results "$RESULTS")
exit 0
