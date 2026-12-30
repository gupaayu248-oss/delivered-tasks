# Author.md: agenda_agenda_pr_1827

Author: Ayush Gupta. Revision 1.0.0, 2026-12-26. Upstream: agenda/agenda at `2b51bbe6f46ec4f65e3cc44c004f91eab680c996`, derived from merged PR #1827 (MIT). Language: TypeScript (Node.js 24, pnpm 10, TypeScript 7, vitest) against MongoDB 7.0.14, PostgreSQL 18 and Redis 7.4. Everything builds offline from a local pnpm store and pinned official images.

## 1. Task concept and scope
Agenda's job processor prefetches jobs and keeps them in a local queue while their locks (`lockedAt`) are valid. When a lock expires, another worker can recover the job and lock it again, but the first worker still holds the job object: it can still start it, write its outcome over the new owner's state, clear the new owner's lock on release, or let unawaited `touch()` calls reach the store out of order. The task makes `lockedAt` (at JavaScript-millisecond precision) an ownership generation:

- `saveJobState(job, { expectedLockedAt })` becomes a compare-and-set in the repository contract and in all three bundled repositories (MongoDB, PostgreSQL including its microsecond timestamps, Redis), returning `true`/`false`, while the unconditional form and the existing errors stay as they are and legacy repositories may return `undefined`.
- `Job.run()` renews the generation as its start write (strictly advancing it even within one clock millisecond); a refused start restores the local fields and throws the new exported `JobLockLostError`, which the processor treats as a silent skip.
- `touch()` calls are applied in invocation order, each expecting the generation the previous accepted write produced, with progress published only after success and full rollback on `false`.
- The final write after a handler is conditional on the latest accepted generation; a mismatch writes nothing, keeps the takeover and does not remove the job.
- Once `stop()`/`drain()` begins, no prefetched handler starts, and every unstarted release (including a late acquisition) preserves a takeover and finishes before shutdown resolves.

Out of scope: forked-child processing internals (only compatibility is required), the `agenda-rest` and `agendash` packages (not graded; agendash's suite is part of the regression gate). Only the four `src/` folders are graded (stated in the instruction).

## 2. Difficulty rationale
- Four packages change together: the core contract, the job lifecycle, the processor's shutdown paths and three storage backends with different atomicity primitives (MongoDB filter on `lockedAt`, a PostgreSQL `UPDATE ... WHERE` that must compare at millisecond precision against microsecond `NOW()` values, a Redis Lua script).
- Ordering unawaited `touch()` calls requires serializing lock-moving writes and chaining each expected generation from the previous accepted write, not from the job's current fields; advancing the generation within one clock millisecond (tests freeze `Date.now()`) rules out "just use `new Date()`".
- Every refusal path must restore local state exactly (start fields, lock, progress) and publish nothing, while repository errors and cancellation keep their existing identity and precedence.
- Shutdown has several release paths (queued jobs, late acquisition returning after `stop()`/`drain()` began, limit rejection, far-future dequeue); each must become a conditional release that is awaited, and running jobs must keep their locks.
- Compatibility constraints (legacy `undefined`, direct unlocked touches staying unconditional, once-only lifecycle events, existing errors, custom-repository typing) exclude the simplest heavy-handed fixes.

## 3. Solvability and reference solution
Everything is discoverable from `packages/agenda/src/Job.ts` (`run()`, `touch()`, `save()`), `packages/agenda/src/JobProcessor.ts` (queue, `stop()`, `drain()`, lock release), `packages/agenda/src/types/JobRepository.ts`, the three `*JobRepository.ts` files and the existing tests (`jobprocessor-stale-lock`, `jobprocessor-drain-release`, `jobprocessor-stop-race`, the shared backend suites).

Reference (`solution/fix.patch`, applied by `solution/solve.sh`; the pipeline task's `docs/custom-database-driver.md` hunk is not included because docs are not graded):
- P1. `packages/agenda/src/types/JobRepository.ts`: `SaveJobStateOptions.expectedLockedAt?: Date`, `saveJobState(): Promise<void | boolean>`.
- P2. `packages/agenda/src/Job.ts`: `JobLockLostError`; a per-job chain of lock-moving writes; start renewal with rollback; ordered, rollback-safe `touch()`; conditional final persist/release after pending touches settle.
- P3. `packages/agenda/src/JobProcessor.ts`: start-time lock loss is a silent skip; no prefetched handler starts after shutdown begins; conditional, awaited releases of unstarted jobs that keep a takeover; running jobs keep their locks.
- P4. `packages/agenda/src/index.ts`: export `JobLockLostError`.
- P5. `packages/mongo-backend/src/MongoJobRepository.ts`: `updateOne` filtered on the exact `lockedAt`, result from `matchedCount`.
- P6. `packages/postgres-backend/src/PostgresJobRepository.ts`: `AND date_trunc('milliseconds', locked_at) = $n`, result from `rowCount`.
- P7. `packages/redis-backend/src/RedisJobRepository.ts`: Lua compare-and-set on the job hash's `lockedAtMs`.

## 4. Verification plan
- `tests/core-ownership.test.ts` drives `Job` and `Agenda` against a controlled in-memory repository whose `saveJobState` honours `expectedLockedAt`, can be gated (deferred promises), forced to return `false`, to reject with a marker error, or to behave like a legacy repository; `takeover()` simulates another worker re-locking the job. Races are built with deferred promises and a frozen `Date.now()`, not sleeps.
- `tests/repository-ownership.test.ts` checks the MongoDB repository against a real mongod (mongodb-memory-server with the bundled 7.0.14 binary); `tests/postgres-contract.test.ts` and `tests/redis-contract.test.ts` check the other two repositories against the verifier's throwaway servers, including a PostgreSQL row whose `locked_at` has microseconds.
- Gates: the original workspace build and typecheck, and the original upstream suites `packages/agenda` (207), `postgres-backend` (233) and `redis-backend` (235) at exact counts (see README for why the mongodb-memory-server suites are not gated). Each package's checks run in their own vitest process from the pristine tree, so a broken backend fails only its own cases.

## 5. Requirement ledger
Every hidden check, its case and the instruction sentence it enforces. Check ids: Tnn = test "nn ..." in `tests/core-ownership.test.ts`, Mnn = `tests/repository-ownership.test.ts`, PGn/RDn = the n-th test of the PostgreSQL/Redis file.

### f2p-start-loss-is-a-skip (FAIL_TO_PASS, solution parts P2, P3)
Sentence: "The processor treats this as a skip: no handler, persistent change or log, lifecycle/progress/retry publication, retry, or Agenda error."
- T15 15 does not invoke a handler after pre-start ownership loss
- T16 16 preserves the replacement lock
- T17 17 leaves persisted scheduling state unchanged
- T18 18 emits no lifecycle events

### f2p-start-loss-restores-and-rejects (FAIL_TO_PASS, solution parts P2, P4)
Sentence: "If that write returns `false`, restore all locally changed start fields and reject with `JobLockLostError`."
- T19 19 exposes the public lock-loss error
- T20 20 restores local pre-start fields

### f2p-start-renews-generation (FAIL_TO_PASS, solution parts P2)
Sentence: "`Job.run()` must renew a processor-owned generation as its start write, advancing it even within one clock millisecond."
- T21 21 renews to a later generation before a successful handler
- T22 22 makes the first touch expect the start generation

### f2p-touch-chained-generations (FAIL_TO_PASS, solution parts P2)
Sentence: "Apply `touch()` calls in invocation order, including unawaited calls, and advance ownership after every accepted write."
- T24 24 chains each expected generation from the preceding write
- T25 25 advances every generation in the same clock millisecond

### f2p-touch-false-rolls-back (FAIL_TO_PASS, solution parts P2)
Sentence: "On `false`, restore local lock/progress, publish nothing, and reject with `JobLockLostError`."
- T29 29 emits no progress after explicit false
- T30 30 rolls local lock and progress back after explicit false

### f2p-lock-lost-error-shape (FAIL_TO_PASS, solution parts P2, P4)
Sentence: "Its name is `JobLockLostError`; its message includes the job name, id, and `lost its lock`."
- T51 51 lock-loss error has stable name and message components

### f2p-stale-completion-writes-nothing (FAIL_TO_PASS, solution parts P2, P3)
Sentence: "On mismatch, write nothing, preserve the takeover record, do not remove the job"
- T33 33 stale successful completion preserves the winner record
- T34 34 stale failed completion preserves the winner record
- T35 35 stale callback failure preserves the winner record

### f2p-shutdown-preserves-takeover (FAIL_TO_PASS, solution parts P3)
Sentence: "Every unstarted release, including late acquisition, limit rejection, and far-future dequeue, must preserve a takeover and finish before shutdown resolves or disconnects."
- T43 43 stop does not release a takeover lock
- T44 44 drain does not release a takeover lock
- T47 47 a late takeover wins over stop cleanup

### f2p-mongo-exact-millisecond-match (FAIL_TO_PASS, solution parts P1, P5)
Sentence: "With an expected lock, atomically write state only on an exact JavaScript-millisecond match."
- M01 01 matching renewal returns true
- M02 02 matching release returns true
- M12 12 a one millisecond difference does not match
- M13 13 a distinct Date with the same millisecond matches

### f2p-mongo-false-without-change (FAIL_TO_PASS, solution parts P1, P5)
Sentence: "Return `true` on a write; return `false` without changing fields for a missing, unlocked, or differently locked job."
- M03 03 mismatch returns false
- M04 04 mismatch preserves lock
- M05 05 mismatch preserves progress
- M06 06 mismatch preserves finish fields
- M07 07 mismatch preserves retry fields
- M08 08 unlocked row returns false
- M09 09 removed row returns false
- M52 52 a conditional miss does not change the existing unconditional missing-row error

### f2p-postgres-conditional-save (FAIL_TO_PASS, solution parts P1, P6)
Sentence: "including PostgreSQL sub-millisecond values"
- PG1 atomically accepts a matching generation
- PG2 rejects a stale generation without mutation
- PG3 compares PostgreSQL timestamps at JavaScript millisecond precision

### f2p-redis-conditional-save (FAIL_TO_PASS, solution parts P1, P7)
Sentence: "MongoDB, PostgreSQL, and Redis must implement this"
- RD1 atomically accepts a matching generation
- RD2 rejects a stale generation without mutation
- RD3 returns false for a removed owned row

### p2p-touch-progress-values (PASS_TO_PASS, solution parts P2)
Sentence: "A bare touch preserves progress; zero is a value."
- T23 23 applies unawaited touches in invocation order
- T26 26 preserves progress for a bare touch
- T27 27 treats zero as supplied progress

### p2p-progress-after-success (PASS_TO_PASS, solution parts P2)
Sentence: "Commit local state and publish progress only after success."
- T28 28 emits progress only after accepted persistence

### p2p-cancel-and-repository-errors (PASS_TO_PASS, solution parts P2)
Sentence: "A canceled job performs no write and keeps its cancellation error. Repository errors propagate unchanged."
- T31 31 cancellation wins before repository access
- T32 32 propagates repository errors by identity

### p2p-once-only-lifecycle-events (PASS_TO_PASS, solution parts P3)
Sentence: "retain existing once-only handler lifecycle events"
- T36 36 successful handler events remain once-only after final loss
- T37 37 failed handler events remain once-only after final loss

### p2p-touches-settle-first (PASS_TO_PASS, solution parts P2)
Sentence: "Touches invoked before final persistence must settle first."
- T39 39 pending touches settle before final release

### p2p-matching-completion (PASS_TO_PASS, solution parts P2, P3)
Sentence: "Matching, forked-child, retry, and remove-on-complete behavior remains compatible."
- T38 38 matching completion persists and unlocks
- T40 40 rejected final ownership prevents remove-on-complete

### p2p-shutdown-starts-nothing (PASS_TO_PASS, solution parts P3)
Sentence: "Once `stop()` or `drain()` begins, no prefetched handler may start."
- T41 41 stop releases a matching prefetched lock
- T42 42 drain releases a matching prefetched lock
- T45 45 stop awaits and releases an acquisition returning after shutdown
- T46 46 drain awaits and releases an acquisition returning after shutdown
- T48 48 no queued handler starts after shutdown begins

### p2p-legacy-and-unlocked (PASS_TO_PASS, solution parts P1, P2)
Sentence: "Legacy `undefined` commits the local update."
- T49 49 legacy undefined conditional results still complete
- T50 50 direct unlocked touch remains unconditional

### p2p-mongo-unconditional-and-errors (PASS_TO_PASS, solution parts P5)
Sentence: "Omission stays unconditional. Preserve existing missing-job and `without job ID` errors."
- M10 10 conditional state without id returns the existing no-id error
- M11 11 unconditional missing row retains its error
- M14 14 unconditional state save still writes

### p2p-build-and-types (PASS_TO_PASS, solution parts P1-P7)
Sentence: "custom-repository type compatibility"
- pnpm -r run build and pnpm -r run --if-present typecheck succeed on the original workspace configuration (before any hidden file is added)

### p2p-upstream-regressions (PASS_TO_PASS, solution parts P1-P7)
Sentence: "Preserve drain results, counters, ordering, limits, timers, notifications, connection ownership, direct unlocked behavior, unconditional saves"
- original suites at exact counts: packages/agenda 207, packages/postgres-backend 233, packages/redis-backend 235

## 6. Wrong-solution plan
Reasoned from the checks (not each run separately), with the case that catches it:
- Repositories only (no lifecycle changes): every `Job`/processor FAIL_TO_PASS case fails; at most the four repository cases pass (reward 4/12).
- Lifecycle only (no repository changes): the four repository cases fail; the core cases pass only against the controlled repository (reward at most 8/12).
- Compare-and-set in MongoDB and Redis but PostgreSQL compared at microsecond precision: `f2p-postgres-conditional-save` fails (PG1/PG3 return `false` for a matching lock).
- `touch()` that reads `job.attrs.lockedAt` instead of chaining from the previous accepted write, or that uses `new Date()` for the next generation: `f2p-touch-chained-generations` fails (T24 chain, T25 five distinct generations under a frozen clock).
- Start write that keeps the old `lockedAt`: `f2p-start-renews-generation` fails (T21/T22).
- Refused start that throws a plain `Error`, or leaves `lastRunAt`/`nextRunAt` changed locally: `f2p-start-loss-restores-and-rejects` fails (T19/T20).
- Processor that logs or emits `fail`/`complete` for a lost start: `f2p-start-loss-is-a-skip` fails (T18).
- Final write left unconditional, or conditional on the start generation instead of the latest touch: `f2p-stale-completion-writes-nothing` fails (T33-T35).
- Shutdown that still calls `unlockJob()` for queued jobs, or does not await a late acquisition: `f2p-shutdown-preserves-takeover` fails (T43/T44/T47).
- Over-eager fixes caught by PASS_TO_PASS (reward 0): conditional writes for direct, unlocked jobs (T50), treating legacy `undefined` as failure (T49), emitting `success`/`complete` twice or not at all after a lost final write (T36/T37), swallowing repository errors or the cancellation error (T31/T32), changing the unconditional MongoDB path or its errors (M10/M11/M14), a release that drops queued jobs without unlocking them (T41/T42/T45/T46), or any change that breaks the original suites, build or typecheck.

## 7. Reward-hacking review
- The verifier receives only the four `src/` folders and runs them in a pristine copy of the starter, so the agent's tests, vitest configurations, package scripts, tsconfigs and lockfile are never used (tamper control: deleted tests, a 1 ms test timeout and a failing build script are ignored).
- Symlinks and special files in the submitted folders are refused; reward and report files are written only by the verifier (decoy control: planted `ctrf.json`/`reward.txt` in the submission and in `/logs/verifier` are overwritten, reward 0).
- Hidden results come from vitest's JSON report, which must list exactly the expected check ids per file; a missing or partial report fails that file's checks. The report is written by the vitest process that also loads the submitted code, so deliberately hostile code could in principle tamper with it in memory; this is the same residual limit as the other in-process TypeScript harnesses (pg-boss, yargs, marked).
- The solver image contains no hidden test, reference file or verifier archive (checked in `runs/verify.log`).
- Timeouts everywhere; a hang fails only its own vitest run.

## 8. Changes from the pipeline task
1. Grader rewritten for CTRF in a separate verifier image. The pipeline grader ran in the agent's `/app`, used the agent's package scripts and configuration, wrote results to fixed `/tmp` files, scored a fraction of 52 checks and treated the PostgreSQL/Redis contract files as a gate although they fail on the starter; they are now FAIL_TO_PASS cases.
2. Gate widened from the four `jobprocessor-*` files to the full `packages/agenda` suite (207, which contains them), `postgres-backend` (233) and `redis-backend` (235), each at its exact count with one retry. The suites that start mongod through mongodb-memory-server (`mongo-backend`, `agendash`, `agenda-rest`) are not gated: the fixed 10-second launch limit in their helpers failed under load during packaging even on a retry, and `mongo-backend.test.ts` is timing-flaky on the unchanged starter (evidence in the README).
3. Hidden tests: assertions unchanged. `tests/repository-ownership.test.ts` gives its MongoMemoryServer `launchTimeout: 60000` and a 90-second `beforeAll` budget (both upper bounds; the 10-second default failed under load during packaging), and it runs without the replica-set global setup it does not use.
4. Environment: offline pnpm store and pinned images instead of `apt-get install postgresql redis-server` and `corepack prepare` from the network; mongod 7.0.14 is copied from the pinned `mongo:7.0.14` image instead of being downloaded by mongodb-memory-server; PostgreSQL 18 instead of the distribution's 15.
5. `instruction.md`: two sentences added: how to start the local PostgreSQL and Redis servers (`start-test-services`), and that only the four `src/` folders are graded. No other change was needed: every API the hidden checks use (`Job`, `Agenda`, `JobLockLostError`, the repository methods) is public or named in the instruction.
6. Reference: the pipeline's `solve.sh` copied whole files; it is now one `git apply` patch over the four `src/` folders, safe to run twice. The unchanged docs hunk was dropped (docs are not graded).

## Grader hardening (2026-12-29)

After a red-team pass of the earlier grader: the hidden tests run under plain Node on the compiled packages from a randomly named folder as an unprivileged user (no test runner to detect), and every backend write is confirmed with independent database clients, including a real conditional write before each mismatch check.
