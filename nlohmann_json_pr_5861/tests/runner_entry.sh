#!/usr/bin/env bash
# Runs as the unprivileged user `runner` in $SRC (the pristine starter with the submitted include/ and single_include/).
# stdout: one JSON line per check.
set -u
emit() { printf '%s\n' "$1"; }
T0=$SECONDS
WORKDIR="$OUT/build"
mkdir -p "$WORKDIR"

# G1: the candidate headers (multi-header sources and single header) compile with the probes, offline, original flags.
# The probe is compiled once per document type and part to keep the compiler small (the GC parameters only
# lower the compiler's peak memory; they do not change the generated code).
CXXFLAGS="-std=c++17 -O2 --param ggc-min-expand=10 --param ggc-min-heapsize=32768"
build() { # dist include-dir part kind
  timeout 400 g++ $CXXFLAGS -DPROBE_PART="$3" -DPROBE_KIND="$4" -I"$2" "$HARNESS/probes/probe.cpp" -o "$OUT/probe_$1_$3_$4" >>"$OUT/build.log" 2>&1
}
ok=1
for part in 1 2; do
  for kind in 1 2 3; do
    build multi "$SRC/include" "$part" "$kind" || ok=0
  done
done
build single "$SRC/single_include" 1 1 || ok=0
build single "$SRC/single_include" 2 1 || ok=0
build single "$SRC/single_include" 2 3 || ok=0
# A probe that can talk to the profiler, make code at run time or swap the allocator is not measurable.
if [ "$ok" = 1 ]; then
  strip_free=("$OUT"/probe_*)
  timeout 300 python3 -I "$HARNESS/probes/tamper.py" "${strip_free[@]}" || ok=0
fi
if [ "$ok" != 1 ]; then
  tail -n 40 "$OUT/build.log" >&2
  emit '{"check_id":"G1","status":"error","error_kind":"build_failed"}'
  exit 0
fi
emit '{"check_id":"G1","status":"ok"}'

# G2: small public-interface regression gate (documented flatten/unflatten/diff/patch behaviour), both distributions
if timeout 120 "$OUT/probe_multi_1_1" smoke >"$OUT/smoke_multi.log" 2>&1 && grep -qx 'SMOKE OK' "$OUT/smoke_multi.log" \
   && timeout 120 "$OUT/probe_single_1_1" smoke >"$OUT/smoke_single.log" 2>&1 && grep -qx 'SMOKE OK' "$OUT/smoke_single.log"; then
  emit '{"check_id":"G2","status":"ok","failed":0}'
else
  tail -n 10 "$OUT/smoke_multi.log" "$OUT/smoke_single.log" >&2
  emit '{"check_id":"G2","status":"error","failed":1}'
fi

echo "compile+gate: $((SECONDS - T0)) s" >&2
cd "$WORKDIR" && python3 -I "$HARNESS/probes/drive.py" 2>>"$OUT/drive.err"

# G3: the repository's own doctest unit tests for these functions (json_patch: diff/patch, json_pointer:
# flatten/unflatten, diagnostics, ordered_json, alt-string = custom string type), built from the PRISTINE test sources
# of the starter against the submitted multi-header sources. Only the suite that needs the separately downloaded
# JSON_TestData (json-patch-tests files) and the matching "test suite is downloaded" probe are excluded; the exact
# per-file test-case and assertion counts are compared by the root-only scorer.
G3_FILES="unit-json_patch unit-json_pointer unit-diagnostics unit-ordered_json unit-alt-string"
GFLAGS="-std=c++17 -O0 -DDOCTEST_CONFIG_SUPER_FAST_ASSERTS -DJSON_TEST_KEEP_MACROS -DJSON_TEST_USING_MULTIPLE_HEADERS=1 -Wno-deprecated-declarations"
GINC="-I$HARNESS/gate -isystem $SRC/tests/thirdparty/doctest -I$SRC/tests/src -I$SRC/include"
GOUT="$OUT/gate"; mkdir -p "$GOUT"
g3_compile() { timeout 500 g++ $GFLAGS $GINC -c "$1" -o "$2" >>"$GOUT/build.log" 2>&1; }
g3ok=1
g3_compile "$SRC/tests/src/unit.cpp" "$GOUT/unit_main.o" || g3ok=0
pids=()
for f in $G3_FILES; do
  ( g3_compile "$SRC/tests/src/$f.cpp" "$GOUT/$f.o" && timeout 200 g++ "$GOUT/unit_main.o" "$GOUT/$f.o" -o "$GOUT/$f" >>"$GOUT/build.log" 2>&1 ) &
  pids+=($!)
  if (( ${#pids[@]} >= 2 )); then wait "${pids[0]}" || g3ok=0; pids=("${pids[@]:1}"); fi
done
for p in "${pids[@]}"; do wait "$p" || g3ok=0; done
if [ "$g3ok" != 1 ]; then
  tail -n 30 "$GOUT/build.log" >&2
  emit '{"check_id":"G3","status":"error","error_kind":"build_failed","failed":1}'
else
  g3json="{"; g3sep=""; g3failed=0
  for f in $G3_FILES; do
    timeout 300 "$GOUT/$f" --no-colors --test-case-exclude="check test suite is downloaded" \
        --subcase-exclude="Tests from github.com/json-patch/json-patch-tests" >"$GOUT/$f.log" 2>&1
    rc=$?
    tc=$(grep -E '^\[doctest\] test cases:' "$GOUT/$f.log" | tail -1 | tr -dc '0-9 |' )
    as=$(grep -E '^\[doctest\] assertions:' "$GOUT/$f.log" | tail -1 | tr -dc '0-9 |' )
    read -r tc_total tc_passed tc_failed tc_skipped <<<"$(echo "$tc" | tr '|' ' ')"
    read -r as_total as_passed as_failed <<<"$(echo "$as" | tr '|' ' ')"
    [ "$rc" = 0 ] && grep -qx '\[doctest\] Status: SUCCESS!' "$GOUT/$f.log" || g3failed=$((g3failed + 1))
    g3json+="$g3sep\"$f\": [${tc_passed:--1}, ${tc_failed:--1}, ${as_passed:--1}, ${as_failed:--1}, $rc]"; g3sep=", "
    echo "G3 $f: rc=$rc test cases [$tc] assertions [$as]" >&2
    [ "$rc" = 0 ] || tail -n 15 "$GOUT/$f.log" >&2
  done
  g3json+="}"
  emit "{\"check_id\":\"G3\",\"status\":\"ok\",\"failed\":$g3failed,\"files\":$g3json}"
fi
echo "unit-test gate: $((SECONDS - T0)) s" >&2
echo "total: $((SECONDS - T0)) s" >&2
