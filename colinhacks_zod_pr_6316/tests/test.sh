#!/usr/bin/env bash
# Verifier for colinhacks_zod_pr_6316 (standard CTRF scoring, Audit 1 builder guide section 4).
#
# Grading input: only the runtime files of the submitted /app/packages/zod/src (task.toml exports artifacts =
# ["/app/packages/zod/src"]). Test files inside it (anything under a tests/ folder and any *.test.ts) are ignored. The
# runtime files are placed in a fresh copy of the pristine starter repository kept in this image at /opt/zod-base
# (built from tests/zod-base.tar.gz), so every test file, configuration file and script is always the original one.
# The candidate-side harness (runner_entry.sh + probes/probe.mts) runs as the unprivileged user `runner` with
# `env -i`; it cannot read /tests, so it never sees the expected values (tests/expected/checks.json) or this scorer.
# Work is measured by exact counters (no clocks), results by digests of the expected answers.
#
# Every case in tests/requirements.json is reported exactly once in /logs/verifier/ctrf.json, also when the submission
# is missing, does not load, crashes or hangs. A case passes only when all of its checks pass. Reward: 0 if any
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
  "f2p-safeparse-construction:A1"
  "f2p-fresh-error-own-properties:A2"
  "f2p-throwing-parse-construction:A3"
  "f2p-message-rendered-once:A4"
  "f2p-async-parse-construction:B1"
  "f2p-mini-construction:B2"
  "f2p-direct-construction:B3"
  "f2p-encode-decode-construction:B4"
  "f2p-schema-method-construction:B5"
  "f2p-object-schema-construction:F2"
  "f2p-add-issue-one-at-a-time:C1"
  "f2p-add-issues-in-batches:C2"
  "f2p-add-issue-after-read:C3"
  "f2p-helpers-never-render:D1"
  "f2p-minimal-renders-across-cycles:E2"
)
P2P_CASES=(
  "p2p-sources-load:G1"
  "p2p-message-text-unchanged:A5"
  "p2p-error-shape-unchanged:A6"
  "p2p-foreign-objects-untouched:D2"
  "p2p-detached-helpers:D3"
  "p2p-assigned-message:D4"
  "p2p-subclass-helpers:D5"
  "p2p-instances-independent:E1"
  "p2p-errors-collectable:E3"
  "p2p-generated-corpus-unchanged:F1"
  "p2p-same-length-errors-independent:F3"
  "p2p-upstream-regressions:G2"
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
    printf '{"results": {"tool": {"name": "zod-error-construction-verifier"}, "summary": {"tests": %d, "passed": %d, "failed": %d}, "tests": [%s]}}\n' \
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
    if [[ -n "${SB:-}" && -d "$SB" ]]; then
        pkill -9 -u runner >/dev/null 2>&1
        rm -rf --one-file-system "$SB"
    fi
}
trap write_report EXIT

[[ "$(id -u)" == 0 ]] || { echo "the verifier must run as root"; exit 1; }
PY=/usr/bin/python3
unset PYTHONPATH PYTHONHOME PYTHONSTARTUP PYTHONUSERBASE LD_PRELOAD LD_AUDIT NODE_OPTIONS
export LC_ALL=C.UTF-8 LANG=C.UTF-8

# Hidden material is root-only from here on.
chown -R root:root "$TESTS_DIR" 2>/dev/null
chmod -R go-rwx "$TESTS_DIR" 2>/dev/null
for f in expected/checks.json runner_entry.sh probes/probe.mts probes/vitest.gate.config.mjs score_checks.py; do
    [[ -f "$TESTS_DIR/$f" ]] || { echo "verifier file tests/$f is missing"; exit 1; }
done
[[ -d /opt/zod-base/packages/zod && -d /opt/vendor/node_modules ]] || { echo "the pristine starter or the vendored node_modules is missing"; exit 1; }

# ---- Take the submission: runtime files of /app/packages/zod/src only, regular files and directories only. ----
submitted=/app/packages/zod/src
if [[ -L /app || -L /app/packages || -L /app/packages/zod || -L "$submitted" || ! -d "$submitted" ]]; then
    echo "the submitted artifact /app/packages/zod/src is missing, is not a directory or is a symbolic link"
    exit 1
fi
bad="$(find "$submitted" ! -type f ! -type d -print -quit)"
if [[ -n "$bad" ]]; then
    echo "refusing symbolic links and special files inside /app/packages/zod/src (first: $bad)"
    exit 1
fi

SB="$(mktemp -d /var/tmp/grade-XXXXXX)"
mkdir -p "$SB"/{src,out,home,tmp,harness}
cp -a /opt/zod-base/. "$SB/src/"
dest="$SB/src/packages/zod/src"
mkdir -p "$dest"
# runtime files only: test files (anything under a tests/ folder, any *.test.ts) always come from the pristine starter
( cd "$submitted" && find . -type f ! -path '*/tests/*' ! -name '*.test.ts' -print0 ) |
while IFS= read -r -d '' rel; do
    mkdir -p "$dest/$(dirname "$rel")"
    cp --no-preserve=ownership,mode "$submitted/$rel" "$dest/$rel"
done
echo "submitted runtime files placed: $(cd "$submitted" && find . -type f ! -path '*/tests/*' ! -name '*.test.ts' | wc -l)"
cp "$TESTS_DIR/runner_entry.sh" "$SB/harness/runner_entry.sh"
cp -r "$TESTS_DIR/probes" "$SB/harness/probes"
chown -R root:root "$SB/harness"; chmod -R a+rX,go-w "$SB/harness"
id -u runner >/dev/null 2>&1 || useradd -M -r -s /usr/sbin/nologin runner
RUID="$(id -u runner)"; RGID="$(id -g runner)"
chown -R "$RUID:$RGID" "$SB/src" "$SB/out" "$SB/home" "$SB/tmp"
chmod 711 "$SB"
RESULTS="$SB/results.jsonl"; RLOG="$SB/runner.log"
: > "$RESULTS"; : > "$RLOG"; chmod 600 "$RESULTS" "$RLOG"

echo "=== runner_entry.sh (user runner, env -i, total limit 2000 s)"
( cd "$SB/src" && setpriv --reuid="$RUID" --regid="$RGID" --clear-groups --no-new-privs --inh-caps=-all \
    env -i HOME="$SB/home" TMPDIR="$SB/tmp" LANG=C.UTF-8 LC_ALL=C.UTF-8 \
    PATH=/opt/vendor/node_modules/.bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SRC="$SB/src" OUT="$SB/out" HARNESS="$SB/harness" \
    timeout --kill-after=15 2000 bash "$SB/harness/runner_entry.sh" ) > "$RESULTS" 2> "$RLOG"
echo "runner_entry.sh exit code: $?"
pkill -9 -u runner >/dev/null 2>&1
echo "--- runner stderr (last 60 lines)"; tail -n 60 "$RLOG"

echo "=== checks"
while read -r tag cid verdict rest; do
    [[ "$tag" == CHECK ]] || { echo "$tag $cid $verdict $rest"; continue; }
    [[ "$verdict" == PASS ]] && RESULT[$cid]=1
    echo "$cid $verdict${rest:+ $rest}"
done < <("$PY" -I "$TESTS_DIR/score_checks.py" --expected "$TESTS_DIR/expected/checks.json" --results "$RESULTS")
exit 0
