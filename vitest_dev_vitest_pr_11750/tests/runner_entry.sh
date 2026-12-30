#!/usr/bin/env bash
# Candidate-side harness for vitest_dev_vitest_pr_11750. tests/test.sh runs it as the unprivileged user `runner` with
# `env -i` in $SRC: a fresh copy of the pristine starter repository plus the submitted packages/vitest/src,
# packages/utils/src and packages/web-worker/src. It prints one JSON line per check on stdout; tests/score_checks.py
# (root) compares them with tests/expected/checks.json, which this user cannot read.
#
# Converted from the Debugging-and-Repair task: the dependency extraction, the build of the runtime bundles (G1, the
# pipeline's own commands, extended to @vitest/expect and @vitest/web-worker so the regression gate can load them) and
# the counting probe are the pipeline's. G2 now runs a fixed set of the repository's unit test files around module
# loading, source maps, stack traces, snapshots and web workers at exact counts (the pipeline ran
# test/sourcemap.test.ts only), and a probe check without a result line is re-run alone, so a crash or hang fails only
# the checks it affects.
set -u
emit() { printf '%s\n' "$1"; }
cd "$SRC" || exit 0

# The dependency tree is supplied by the root-owned offline vendor archive, never by the candidate tree.
find . -type d -name node_modules -prune -exec rm -rf {} +
if ! tar -xf /opt/vendor/deps.tar -C "$SRC" 2>"$OUT/extract.err"; then
  tail -n 20 "$OUT/extract.err" >&2
  emit '{"check_id":"G1","status":"error","error_kind":"vendor_extract_failed"}'
  exit 0
fi

# G1: the runtime packages build offline from the candidate sources with the repository's own build configuration.
if timeout 600 pnpm -r --filter '@vitest/mocker...' --filter '@vitest/expect...' run build >"$OUT/build-deps.log" 2>&1 &&
   rm -rf "$SRC/packages/vitest/dist" &&
   (cd "$SRC/packages/vitest" && timeout 600 pnpm exec rollup -c "$HARNESS/probes/runtime-rollup.config.mjs") >"$OUT/build-vitest.log" 2>&1 &&
   [ -f "$SRC/packages/vitest/dist/node.js" ] &&
   timeout 300 pnpm -C packages/web-worker run build >"$OUT/build-web-worker.log" 2>&1; then
  emit '{"check_id":"G1","status":"ok"}'
else
  tail -n 35 "$OUT/build-deps.log" "$OUT/build-vitest.log" "$OUT/build-web-worker.log" >&2 2>/dev/null
  emit '{"check_id":"G1","status":"error","error_kind":"build_failed"}'
  exit 0   # no other line: every other check fails closed
fi

# G2: pristine unit test files (threads, forks and vmThreads projects of test/unit), counted from vitest's own JSON
# report. Retried once if the run itself fails.
GATE_FILES="test/sourcemap.test.ts test/error.test.ts test/inline-snap.test.ts test/snapshot-file.test.ts
test/dynamic-import.test.ts test/imports.test.ts test/import-meta-resolve.test.ts test/import-diagnostics.test.ts
test/vm-code-cache.test.ts test/web-worker-node.test.ts test/web-worker-jsdom.test.ts test/web-worker-mock.test.ts
test/file-path.test.ts test/url-ssr.test.ts test/resolve-file-url.test.ts test/cached-resolver.test.ts
test/hooks-stack.test.ts test/basic.test.ts test/exports.test.ts test/dual-package-hazard.test.ts
test/mocking/retry-dynamic-import.test.ts"
run_gate() {   # $1 attempt
  rm -f "$OUT/gate.json"
  # shellcheck disable=SC2086
  timeout --kill-after=10 600 pnpm -C test/unit exec vitest run $GATE_FILES --reporter=json \
    --outputFile="$OUT/gate.json" >"$OUT/gate_$1.log" 2>&1
}
gate_line() {  # $1 vitest exit code
  python3 -I - "$OUT/gate.json" "$1" <<'PY'
import json, sys
rc = int(sys.argv[2])
fields = {"passed": -1, "failed": -1, "pending": -1, "todo": -1, "total": -1}
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    fields = {"passed": d["numPassedTests"], "failed": d["numFailedTests"], "pending": d["numPendingTests"],
              "todo": d["numTodoTests"], "total": d["numTotalTests"]}
    failed = [f"{t['name'].split('/test/unit/')[-1]} :: {a.get('fullName', '')}"
              for t in d.get("testResults", []) for a in t.get("assertionResults", []) if a.get("status") == "failed"]
    for f in failed[:20]:
        print("gate failure: " + f, file=sys.stderr)
except Exception as exc:
    print(f"gate report unreadable: {exc}", file=sys.stderr)
status = "ok" if rc == 0 and fields["failed"] == 0 else "error"
print(json.dumps({"check_id": "G2", "status": status, **fields}, separators=(",", ":")))
PY
}
run_gate 1; g=$?
if [ "$g" -ne 0 ]; then
  echo "gate attempt 1 failed (exit $g); retrying once" >&2
  gate_line "$g" >/dev/null
  run_gate 2; g=$?
fi
gate_line "$g"

# Probe: the pipeline's counting harness (root-owned code). Results arrive on file descriptor 3. A check that got no
# line in the full run is re-run alone (PROBE_ONLY) with fresh output and cache directories.
IDS="A1 A2 A3 A4 A5 C1 F1 E1 E2 B4 D1 D3 D4 E4 E5 F3 B1 B2 C2 C3 B3 E3 F2"
run_probe() {  # $1 PROBE_ONLY (empty = all), $2 time limit, $3 result file, $4 output directory
  mkdir -p "$4"
  PROBE_ONLY="$1" PROBE_OUTPUT="$4" timeout --kill-after=10 "$2" node "$HARNESS/probes/probe.mjs" \
    3>"$3" >>"$OUT/probe.stdout" 2>>"$OUT/probe.log"
  return 0
}
run_probe "" 900 "$OUT/probe.lines" "$OUT/probe"
grep '^{"check_id":' "$OUT/probe.lines"
for id in $IDS; do
  grep -q "^{\"check_id\":\"$id\"" "$OUT/probe.lines" && continue
  echo "re-running probe check $id alone" >&2
  run_probe "$id" 300 "$OUT/probe_$id.lines" "$OUT/probe_$id"
  grep "^{\"check_id\":\"$id\"" "$OUT/probe_$id.lines" | head -n 1
done
tail -n 30 "$OUT/probe.log" >&2
exit 0
