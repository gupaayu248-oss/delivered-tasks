#!/usr/bin/env bash
# Verifier for agenda_agenda_pr_1827 (standard CTRF scoring, Audit 1 builder guide section 4).
#
# Grading input: only the four submitted source folders (task.toml artifacts):
#   /app/packages/agenda/src, /app/packages/mongo-backend/src,
#   /app/packages/postgres-backend/src, /app/packages/redis-backend/src
# They are placed inside a pristine copy of the starter monorepo kept in this image at
# /opt/agenda-base, with that copy's own node_modules, so every package.json, tsconfig, vitest
# configuration, test helper and upstream test file is the original one whatever the submission
# did to its own copies. Throwaway PostgreSQL 18 and Redis 7.4 servers are started for the run;
# the MongoDB tests start the bundled mongod 7.0.14 through mongodb-memory-server.
#
# Every case in tests/requirements.json is reported exactly once in /logs/verifier/ctrf.json, also
# when the submission is missing, fails to build or crashes. A case passes only when all of its
# checks pass. Reward: 0 if any PASS_TO_PASS case fails, otherwise passed FAIL_TO_PASS cases / all
# FAIL_TO_PASS cases; the same number is written to /logs/verifier/reward.txt.
set -uo pipefail

out=/logs/verifier
mkdir -p "$out"
rm -f "$out/ctrf.json" "$out/reward.txt" "$out/reward.json"

# Case table: "<case id>:<check>|<check>|...".
#   Tnn  test "nn ..." in tests/core-ownership.test.ts        (packages/agenda)
#   Mnn  test "nn ..." in tests/repository-ownership.test.ts  (packages/mongo-backend)
#   PGn  test n of tests/postgres-contract.test.ts            (packages/postgres-backend)
#   RDn  test n of tests/redis-contract.test.ts               (packages/redis-backend)
#   BUILD     the original workspace build and typecheck
#   UPSTREAM  the original upstream suites run below, at their known counts
F2P_CASES=(
  "f2p-start-loss-is-a-skip:T15|T16|T17|T18"
  "f2p-start-loss-restores-and-rejects:T19|T20"
  "f2p-start-renews-generation:T21|T22"
  "f2p-touch-chained-generations:T24|T25"
  "f2p-touch-false-rolls-back:T29|T30"
  "f2p-lock-lost-error-shape:T51"
  "f2p-stale-completion-writes-nothing:T33|T34|T35"
  "f2p-shutdown-preserves-takeover:T43|T44|T47"
  "f2p-mongo-exact-millisecond-match:M01|M02|M12|M13"
  "f2p-mongo-false-without-change:M03|M04|M05|M06|M07|M08|M09|M52"
  "f2p-postgres-conditional-save:PG1|PG2|PG3"
  "f2p-redis-conditional-save:RD1|RD2|RD3"
)
P2P_CASES=(
  "p2p-touch-progress-values:T23|T26|T27"
  "p2p-progress-after-success:T28"
  "p2p-cancel-and-repository-errors:T31|T32"
  "p2p-once-only-lifecycle-events:T36|T37"
  "p2p-touches-settle-first:T39"
  "p2p-matching-completion:T38|T40"
  "p2p-shutdown-starts-nothing:T41|T42|T45|T46|T48"
  "p2p-legacy-and-unlocked:T49|T50"
  "p2p-mongo-unconditional-and-errors:M10|M11|M14"
  "p2p-build-and-types:BUILD"
  "p2p-upstream-regressions:UPSTREAM"
)

SUBMITTED=(packages/agenda/src packages/mongo-backend/src packages/postgres-backend/src packages/redis-backend/src)
PGBIN=/usr/lib/postgresql/18/bin
# Original upstream suites and their known passing counts at the base commit (the same on the
# starter and the reference). Each runs from the pristine test files; one retry absorbs a timing
# hiccup on a loaded runner, while a real regression fails both attempts. Suites that start mongod
# through mongodb-memory-server (all of mongo-backend, agendash, agenda-rest) are not run: its
# fixed 10-second launch limit, set in their own test helpers, failed under load during packaging
# even with a retry (see README). MongoDB behaviour is covered by the hidden MongoDB checks.
UPSTREAM_SUITES=(
  "packages/agenda||207"
  "packages/postgres-backend||233"
  "packages/redis-backend||235"
)

# Result of each check: 1 = passed. Anything not recorded counts as failed.
declare -A RESULT=()
infra_error=0

case_passed() {
    local check
    local IFS='|'
    for check in $1; do
        [[ "${RESULT[$check]:-0}" == 1 ]] || return 1
    done
    return 0
}

stop_services() {
    if [[ -n "${pgdata:-}" && -s "$pgdata/postmaster.pid" ]]; then
        runuser -u postgres -- "$PGBIN/pg_ctl" -D "$pgdata" -m immediate -w -t 60 stop >/dev/null 2>&1
    fi
    if [[ -n "${redis_started:-}" ]]; then
        redis-cli -h 127.0.0.1 -p 6379 shutdown nosave >/dev/null 2>&1
    fi
}

write_report() {
    local entry id checks rows="" sep="" tests=0 passed=0 failed=0
    local f2p_total=0 f2p_passed=0 p2p_failed=0 status
    stop_services
    if (( infra_error )); then
        # No report: a missing ctrf.json/reward.txt means "verifier never ran" and is re-run, not scored.
        echo "INFRA_ERROR: no report written"
        [[ -n "${work:-}" && -d "$work" ]] && rm -rf "$work"
        [[ -n "${svcroot:-}" && -d "$svcroot" ]] && rm -rf "$svcroot"
        return
    fi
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
    printf '{"results": {"tool": {"name": "agenda-lock-ownership-verifier"}, "summary": {"tests": %d, "passed": %d, "failed": %d}, "tests": [%s]}}\n' \
        "$tests" "$passed" "$failed" "$rows" > "$out/ctrf.json"
    if (( p2p_failed > 0 || f2p_passed == 0 )); then
        echo 0 > "$out/reward.txt"
    elif (( f2p_passed == f2p_total )); then
        echo 1 > "$out/reward.txt"
    else
        awk -v p="$f2p_passed" -v t="$f2p_total" 'BEGIN { printf "%.6f\n", p / t }' > "$out/reward.txt"
    fi
    echo "REWARD $(cat "$out/reward.txt") (FAIL_TO_PASS $f2p_passed/$f2p_total, PASS_TO_PASS failures $p2p_failed)"
    [[ -n "${work:-}" && -d "$work" ]] && rm -rf "$work"
    [[ -n "${svcroot:-}" && -d "$svcroot" ]] && rm -rf "$svcroot"
}
trap write_report EXIT

# ---- Take the submission: the four source folders only, regular files and directories only. ----
for rel in "${SUBMITTED[@]}"; do
    src="/app/$rel"
    if [[ -L "$src" || ! -d "$src" ]]; then
        echo "the submitted artifact $src is missing or is not a directory"
        exit 1
    fi
    if find "$src" -type l -print -quit | grep -q .; then
        echo "refusing symbolic links inside $src"
        exit 1
    fi
    if find "$src" ! -type f ! -type d -print -quit | grep -q .; then
        echo "refusing special files inside $src"
        exit 1
    fi
done

work=$(mktemp -d /var/tmp/grade-XXXXXX)
# Everything except the root node_modules is copied; that one is shared read-only. The package-level
# node_modules hold only relative links (into the root store and to the workspace packages).
tar -C /opt/agenda-base --anchored --exclude=./node_modules -cf - . | tar -C "$work" -xf -
ln -s /opt/agenda-base/node_modules "$work/node_modules"
for rel in "${SUBMITTED[@]}"; do
    rm -rf "${work:?}/$rel"
    cp -r --no-preserve=ownership "/app/$rel" "$work/$rel"
done
cd "$work" || exit 1
export PATH="$work/node_modules/.bin:$PATH"
export CI=1 NO_COLOR=1
unset POSTGRES_TEST_URL REDIS_TEST_URL MONGO_URI DEBUG

# ---- Throwaway services for this run. ----
svcroot=$(mktemp -d /var/tmp/svc-XXXXXX)
pgdata="$svcroot/pg"; pgsock="$svcroot/sock"
mkdir -p "$pgdata" "$pgsock"
chown -R postgres:postgres "$svcroot"
if runuser -u postgres -- "$PGBIN/initdb" -D "$pgdata" -U postgres --auth-local=trust --auth-host=scram-sha-256 \
        >"$svcroot/initdb.log" 2>&1 \
    && runuser -u postgres -- "$PGBIN/pg_ctl" -D "$pgdata" -l "$svcroot/pg.log" -w -t 120 \
        -o "-c listen_addresses=127.0.0.1 -c port=5432 -c max_connections=200 -c fsync=off -k $pgsock" start >/dev/null 2>&1 \
    && runuser -u postgres -- "$PGBIN/psql" -h "$pgsock" -U postgres -qc "CREATE ROLE agenda LOGIN PASSWORD 'agenda'" \
    && runuser -u postgres -- "$PGBIN/createdb" -h "$pgsock" -U postgres -O agenda agenda_test \
    && "$PGBIN/pg_isready" -q -h 127.0.0.1 -p 5432 \
    && redis-server --bind 127.0.0.1 --port 6379 --save '' --appendonly no --daemonize yes --logfile "$svcroot/redis.log" \
    && redis_started=1 \
    && for _ in $(seq 1 100); do redis-cli -h 127.0.0.1 -p 6379 ping >/dev/null 2>&1 && break; sleep 0.2; done \
    && redis-cli -h 127.0.0.1 -p 6379 ping >/dev/null 2>&1 \
    && mongod --version >/dev/null 2>&1; then
    echo "== PostgreSQL 18 on 127.0.0.1:5432, Redis 7.4 on 127.0.0.1:6379, mongod $(mongod --version | sed -n 's/^db version //p') =="
else
    cat "$svcroot/initdb.log" "$svcroot/pg.log" "$svcroot/redis.log" 2>/dev/null
    echo "the test services could not be started; this is an infrastructure error, not a submission result"
    infra_error=1
    exit 2
fi
export POSTGRES_TEST_URL=postgresql://agenda:agenda@localhost:5432/agenda_test
export REDIS_TEST_URL=redis://localhost:6379

# ---- Build: agenda first (the backends import its dist), then the original workspace build and
# typecheck, before any hidden file is added. ----
echo "== build =="
(cd packages/agenda && timeout 600 tsc -b) >"$work/build-agenda.log" 2>&1 || tail -n 40 "$work/build-agenda.log"
build_ok=1
timeout 1200 pnpm -r --no-bail run build >"$work/build.log" 2>&1 || build_ok=0
timeout 1200 pnpm -r --no-bail run --if-present typecheck >"$work/typecheck.log" 2>&1 || build_ok=0
if (( build_ok )); then
    echo "PASS workspace build and typecheck"
    RESULT[BUILD]=1
else
    tail -n 60 "$work/build.log"; tail -n 60 "$work/typecheck.log"
    echo "FAIL workspace build or typecheck"
fi

# ---- Hidden behavioral checks: plain Node on the compiled packages (dist), as the unprivileged user
# `runner`, from a folder with a random name that the submission cannot write to. ----
id -u runner >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin runner
RUID=$(id -u runner); RGID=$(id -g runner)
chown -R root:root /tests; chmod -R go-rwx /tests
chmod 755 "$work"; chmod -R a+rX,go-w "$work"; chmod 755 "$svcroot"
as_runner() {
    setpriv --reuid="$RUID" --regid="$RGID" --clear-groups --no-new-privs --inh-caps=-all \
        env -i HOME="$rhome" TMPDIR="$rhome" PATH="/usr/local/bin:/usr/bin:/bin" CI=1 NO_COLOR=1 \
        POSTGRES_TEST_URL="$POSTGRES_TEST_URL" REDIS_TEST_URL="$REDIS_TEST_URL" \
        MONGOMS_VERSION=7.0.14 MONGOMS_SYSTEM_BINARY=/usr/local/bin/mongod MONGOMS_DISABLE_POSTINSTALL=1 "$@"
}

# run_hidden <package dir> <test file> <prefix> <expected ids, space separated> <title map mode>
# Mode "num": a test's id is <prefix> + the two digits its title starts with.
# Mode "ord": a test's id is <prefix> + its 1-based position in the file (titles have no number).
# One retry only when mongodb-memory-server could not launch mongod (an infrastructure delay).
run_hidden() {
    local pkg=$1 file=$2 prefix=$3 expected=$4 mode=$5 out_file status got attempt dir nonce line title st n id
    local -a ids=() states=()
    echo "== hidden checks: $pkg/$file =="
    for attempt in 1 2; do
        dir=$(mktemp -d "$work/$pkg/.h-XXXXXXXX")
        rhome=$(mktemp -d /var/tmp/run-XXXXXX); chown "$RUID:$RGID" "$rhome"
        install -m 0644 "/tests/$file" "$dir/main.mts"
        install -m 0644 /tests/harness.mjs "$dir/harness.mjs"
        chmod 755 "$dir"
        nonce=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
        out_file="$svcroot/hidden-$prefix.out"
        (cd "$pkg" && printf '%s\n' "$nonce" | as_runner timeout --kill-after=10 600 node "$dir/main.mts") \
            >"$out_file" 2>"$svcroot/hidden-$prefix.log"
        status=$?
        pkill -KILL -u "$RUID" 2>/dev/null
        rm -rf "$dir" "$rhome"
        grep -q "Instance failed to start" "$svcroot/hidden-$prefix.log" || break
        echo "mongod did not start in time (attempt $attempt)"
    done
    tail -n 30 "$svcroot/hidden-$prefix.log" | cut -c1-300
    mapfile -t lines < <(python3 -I -c '
import json, sys
path, nonce, prefix, mode = sys.argv[1:5]
n = 0
for raw in open(path, encoding="utf-8", errors="replace"):
    if not raw.startswith(nonce + " "):
        continue
    status, title = json.loads(raw[len(nonce) + 1:])
    n += 1
    cid = prefix + (title[:2] if mode == "num" else str(n))
    print(cid + " " + ("passed" if status == "passed" else "failed"))
' "$out_file" "$nonce" "$prefix" "$mode")
    got=$(printf '%s\n' "${lines[@]}" | cut -d' ' -f1 | sort -u | tr '\n' ' ')
    if [[ "$got" == "$(tr ' ' '\n' <<<"$expected" | grep . | sort -u | tr '\n' ' ')" && ${#lines[@]} -eq $(wc -w <<<"$expected") ]]; then
        for line in "${lines[@]}"; do
            echo "CHECK $line"
            [[ "${line#* }" == passed ]] && RESULT["${line%% *}"]=1
        done
    else
        echo "report for $file is incomplete or malformed (${#lines[@]} results: $got; exit $status); its checks fail"
    fi
}

run_hidden packages/agenda core-ownership.test.ts T "$(seq -f 'T%02g' 15 51 | tr '\n' ' ')" num
run_hidden packages/mongo-backend repository-ownership.test.ts M "$(seq -f 'M%02g' 1 14 | tr '\n' ' ') M52" num
run_hidden packages/postgres-backend postgres-contract.test.ts PG "PG1 PG2 PG3" ord
run_hidden packages/redis-backend redis-contract.test.ts RD "RD1 RD2 RD3" ord

# ---- Original upstream suites at their known counts. ----
upstream_ok=1
for entry in "${UPSTREAM_SUITES[@]}"; do
    IFS='|' read -r pkg files expected <<<"$entry"
    ok=0
    for attempt in 1 2; do
        json="$work/upstream-${pkg##*/}-$attempt.json"
        # shellcheck disable=SC2086
        (cd "$pkg" && timeout 1200 ./node_modules/.bin/vitest run $files --reporter=json --outputFile.json="$json") \
            >"$work/upstream-${pkg##*/}-$attempt.log" 2>&1
        status=$?
        read -r up_pass up_fail < <(node -e '
            try {
                const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
                process.stdout.write(`${r.numPassedTests} ${r.numFailedTests + r.numFailedTestSuites}\n`);
            } catch { process.stdout.write("0 -1\n"); }
        ' "$json")
        if (( status == 0 && up_fail == 0 && up_pass == expected )); then
            echo "PASS upstream $pkg ${files:-(all)} ($up_pass tests, attempt $attempt)"
            ok=1
            break
        fi
        echo "upstream $pkg ${files:-(all)} attempt $attempt: exit $status, passed $up_pass of $expected, failures $up_fail"
        node -e '
            try {
                const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
                for (const f of r.testResults || []) {
                    if (f.status === "failed" && !(f.assertionResults || []).length) console.log("  SUITE FAILED", f.name, String(f.message || "").split("\n")[0].slice(0, 200));
                    for (const a of f.assertionResults || [])
                        if (a.status === "failed") console.log("  FAILED", a.fullName, "::", String((a.failureMessages || [])[0] || "").split("\n")[0].slice(0, 200));
                }
            } catch {}
        ' "$json"
    done
    (( ok )) || { upstream_ok=0; tail -n 40 "$work/upstream-${pkg##*/}-2.log"; echo "FAIL upstream $pkg"; }
done
(( upstream_ok )) && RESULT[UPSTREAM]=1

exit 0
