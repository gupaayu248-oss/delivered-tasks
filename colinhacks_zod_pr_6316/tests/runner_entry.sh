#!/usr/bin/env bash
# Runs as the unprivileged user `runner` in $SRC (a fresh copy of the pristine starter with the submitted
# packages/zod/src runtime files inserted; no .git). Prints exactly one JSON line per check on stdout; diagnostics go
# to stderr. It cannot read /tests, so it never sees the expected values or the scorer.
set -u
NM=/opt/vendor/node_modules
emit() { printf '%s\n' "$1"; }
ALL_CHECKS="G1 A1 A2 A3 A4 A5 A6 B1 B2 B3 B4 B5 C1 C2 C3 D1 D3 D4 D5 E1 E2 E3 F1 F2 F3 D2"

# the candidate tree must not bring its own toolchain: use the root-owned vendored one
rm -rf "$SRC/node_modules" "$SRC"/packages/*/node_modules
ln -s "$NM" "$SRC/node_modules"

run_probe() {  # <timeout seconds> [check id]: probe lines on stdout (only lines that start like a result line)
    PROBE_ONLY="${2:-}" timeout --kill-after=10 "$1" node --expose-gc --import "file://$NM/tsx/dist/esm/index.mjs" \
        "$HARNESS/probes/probe.mts" 2>>"$OUT/probe.err" | grep '^{"check_id"' || true
}

# Probes: counting harness over the public API (G1 and A..F), all checks in one process first.
cd "$SRC" || exit 0
run_probe 420 > "$OUT/probe.jsonl"
cat "$OUT/probe.jsonl"
# A check that produced no line (the probe process crashed, exited or hung before reaching it) is re-run alone in its
# own process, so a failure in one check cannot take the later checks with it.
for id in $ALL_CHECKS; do
    if ! grep -q "^{\"check_id\":\"$id\"" "$OUT/probe.jsonl"; then
        echo "re-running check $id alone" >&2
        run_probe 60 "$id" | grep "^{\"check_id\":\"$id\"" || true
    fi
done
tail -n 40 "$OUT/probe.err" >&2 || true

# G2: upstream regression gate. Every test file of packages/zod/src (always the pristine copies) except three that
# import packages that are not vendored; counts come from vitest's own JSON report.
cp "$HARNESS/probes/vitest.gate.config.mjs" "$OUT/vitest.gate.config.mjs"
timeout --kill-after=10 600 "$NM/.bin/vitest" run --config "$OUT/vitest.gate.config.mjs" --reporter=json \
    --outputFile="$OUT/gate.json" >"$OUT/gate.log" 2>&1
rc=$?
node -e '
const fs = require("fs");
const rc = Number(process.argv[2]);
let line;
try {
  const r = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
  line = { check_id: "G2", status: "ok", exit: rc, tests: r.numTotalTests, passed: r.numPassedTests,
           failed: r.numFailedTests, skipped: (r.numPendingTests || 0) + (r.numTodoTests || 0),
           suites_failed: r.numFailedTestSuites, error_kind: null };
  for (const f of r.testResults || []) {
    const bad = (f.assertionResults || []).filter((a) => a.status === "failed");
    if (bad.length || f.status !== "passed")
      process.stderr.write(`G2 ${f.status} ${f.name}: ${bad.slice(0, 3).map((a) => a.fullName).join(" | ")} ${(f.message || "").slice(0, 200)}\n`);
  }
} catch (e) {
  line = { check_id: "G2", status: "error", exit: rc, error_kind: "no_report" };
}
process.stdout.write(JSON.stringify(line) + "\n");
' "$OUT/gate.json" "$rc"
tail -n 15 "$OUT/gate.log" >&2
exit 0
