# agenda_agenda_pr_1827: stale Agenda workers must not change a recovered job

Package `originbench/agenda_agenda_pr_1827`, revision 1.0.0 (Harbor schema 1.4, scoring: standard CTRF).

Agenda is a job scheduler for Node.js, written in TypeScript, with MongoDB, PostgreSQL and Redis backends in one pnpm monorepo. A worker can keep a prefetched job until its lock expires; another worker then recovers the job, but the first worker can still run it, overwrite its state or clear the new lock, and concurrent `touch()` calls can land out of order. The task is to treat a job's stored `lockedAt` millisecond as its ownership generation: a compare-and-set `saveJobState(job, { expectedLockedAt })` in all three repositories, a start write that renews the generation, `touch()` writes applied in invocation order with rollback on a lost lock, a conditional final write, and shutdown (`stop()`/`drain()`) that starts no prefetched handler and never clears a takeover. The solver sees `instruction.md` and the repository at `/app`.

## Layout
| Path | Content |
|---|---|
| `task.toml` | Harbor 1.4 configuration. Exports the four graded `src/` folders to a separate verifier. |
| `instruction.md` | The only text the solver receives. |
| `Author.md` | Design ledger: scope, difficulty, solution parts, every check mapped to an instruction sentence, wrong-solution plan, reward-hacking review, changes from the pipeline task. |
| `environment/Dockerfile` | Solver image, built with no network from digest-pinned bases. |
| `environment/repo/` | The upstream monorepo at the base commit, without Git history. |
| `environment/pnpm-offline.tar.xz` | pnpm 10.30.3 (the repository's `packageManager`) and a pnpm store filled from `pnpm-lock.yaml`. |
| `environment/start-test-services.sh` | Starts the local PostgreSQL 18 and Redis 7.4 servers the backend suites expect at their default URLs; installed as `/usr/local/bin/start-test-services`, the command named in `instruction.md`. |
| `solution/solve.sh`, `solution/fix.patch` | Reference solution: one patch over the four graded `src/` folders (7 files). |
| `tests/Dockerfile` | Separate verifier image, built with no network from the same pinned bases. |
| `tests/test.sh` | Verifier entry point. Writes `/logs/verifier/ctrf.json` and `/logs/verifier/reward.txt`. |
| `tests/requirements.json` | `requirements-v1` cases: 12 FAIL_TO_PASS, 11 PASS_TO_PASS, each quoting `instruction.md`. |
| `tests/manifest.json` | Check registry: every hidden check with its case, instruction sentence and solution part. |
| `tests/core-ownership.test.ts` | 37 hidden checks for `packages/agenda` (start, `touch()`, completion, shutdown, compatibility) against a controlled in-memory repository. |
| `tests/repository-ownership.test.ts` | 15 hidden checks for the MongoDB repository (bundled mongod through mongodb-memory-server). |
| `tests/postgres-contract.test.ts`, `tests/redis-contract.test.ts` | 3 hidden checks each for the PostgreSQL and Redis repositories. |
| `tests/agenda-base.tar.gz` | The starter monorepo without the four graded `src/` folders, used by the verifier as the pristine tree. |
| `tests/pnpm-offline.tar.gz` | pnpm and the offline store for the verifier image. |
| `runs/` | Evidence for this revision: 3 oracle runs and 1 no-op run (see below). |
| `MANIFEST.sha256` | SHA-256 of every other file in the package. |

## Source and license
Source: https://github.com/agenda/agenda, merged pull request #1827, base commit 2b51bbe6f46ec4f65e3cc44c004f91eab680c996. Agenda is by Ryan Schmukler and the Agenda contributors.
License: MIT (upstream Agenda). The license text is kept unchanged in `environment/repo/LICENSE.md`.

- The pnpm store in `environment/pnpm-offline.tar.xz` and `tests/pnpm-offline.tar.gz` holds unmodified public packages from the npm registry (and the pnpm 10.30.3 package itself), each under its own license.
- PostgreSQL 18 (PostgreSQL License), Redis 7.4 (BSD-3-Clause, as shipped in the official image) and MongoDB 7.0.14's `mongod` (Server Side Public License) are copied unmodified from the official `postgres:18-bookworm`, `redis:7.4-bookworm` and `mongo:7.0.14` images, each pinned by digest, and are used only to run the test suites locally.
- `instruction.md` (two sentences added), the verifier and the reference patch layout were written or adapted for this task by Ayush Gupta.

## Environment and isolation
- Both images are built with `--network none` from `node:24-bookworm`, `postgres:18-bookworm`, `redis:7.4-bookworm` and `mongo:7.0.14`, all pinned by digest. `pnpm install --offline --frozen-lockfile --ignore-scripts` installs exactly the versions in `pnpm-lock.yaml` from the local store. Install scripts are skipped: the two allowed ones (`esbuild`, `mongodb-memory-server`) only verify the esbuild binary and download a mongod, which the image already provides (`MONGOMS_SYSTEM_BINARY=/usr/local/bin/mongod`, version 7.0.14 as in the original task).
- The solver image contains the starter monorepo (no `.git`, no symlinks in the package, no credentials) with its `node_modules`, the three database servers and `/usr/local/bin/start-test-services`. It contains no hidden test, reference file or answer.
- The verifier receives only `/app/packages/{agenda,mongo-backend,postgres-backend,redis-backend}/src`. It copies the pristine starter from `/opt/agenda-base` (built from `tests/agenda-base.tar.gz`, with its own `node_modules` from the offline store), puts the submitted folders in it, starts throwaway PostgreSQL 18 (as the unprivileged user `postgres`, `pg_ctl -w`) and Redis 7.4 servers in fresh temporary directories, builds, runs the checks and stops the servers. The original package manifests, lockfile, tsconfigs, vitest configurations, test helpers and upstream tests are therefore always used; `instruction.md` states that only the four `src/` folders are graded.
- If a test service cannot be started, the verifier writes no report (an infrastructure error that must be re-run), never a zero.
- The verifier never runs `solution/solve.sh`.

## Grading
`tests/test.sh` follows the standard CTRF option of the Audit 1 builder guide.

- Every case of `tests/requirements.json` is reported exactly once in `/logs/verifier/ctrf.json`, with status `passed` or `failed`, also when a submitted folder is missing, fails to build or crashes. A case passes only when all of its checks pass.
- Reward: 0 if any PASS_TO_PASS case fails; otherwise passed FAIL_TO_PASS cases divided by 12. The same number is written to `/logs/verifier/reward.txt`. The unchanged starter scores 0 and the reference scores 1.
- The split comes from five no-op runs of the hidden files on the starter: each FAIL_TO_PASS case contains only checks that fail there every time, each PASS_TO_PASS case only checks that pass there every time.
- FAIL_TO_PASS cases (40 hidden checks): a lost start is a silent skip; local start fields restored and `JobLockLostError` thrown; the start write renews the generation; `touch()` writes chained in invocation order; rollback on a refused `touch()`; the error's name and message; a stale completion writes nothing; shutdown preserves a takeover; MongoDB exact-millisecond matching; MongoDB `false` without mutation; the PostgreSQL and the Redis conditional save.
- PASS_TO_PASS cases (18 hidden checks plus two gates): `touch()` progress values, progress published only after success, cancellation and repository errors, once-only lifecycle events, touches settling before the final write, matching completion, shutdown starting nothing, legacy and unlocked behaviour, MongoDB unconditional saves and existing errors; the original workspace build and typecheck (`pnpm -r run build`, `pnpm -r run --if-present typecheck`, before any hidden file is added); and the original upstream suites at exact counts: `packages/agenda` (207 tests, including the four `jobprocessor-*` regressions the pipeline task gated on), `packages/postgres-backend` (233) and `packages/redis-backend` (235).
- Each package's checks run in their own vitest process, so a broken backend fails only its own cases (all backends import the built `agenda` package, which is built first from the submitted `packages/agenda/src`). Results are read from vitest's JSON reports; each hidden file must report exactly its expected check ids.
- The upstream suites that start mongod through mongodb-memory-server (`mongo-backend`, `agendash`, `agenda-rest`) are not part of the gate. Their own test helpers give mongod a fixed 10-second launch limit, and under load during packaging whole runs were lost when mongod did not start in time, on the starter and the reference alike and also on a retry. In addition, `mongo-backend`'s `test/mongo-backend.test.ts` has timed integration tests that failed at random on the unchanged starter and on the reference (a different set of 9 to 10 time-window, debounce, fork-mode and lock-limit tests per run). MongoDB behaviour is covered by the 15 hidden MongoDB checks, three of which (unconditional saves and the existing errors) are PASS_TO_PASS.
- The hidden MongoDB file gives its own mongod 60 seconds to launch (`launchTimeout`, an upper bound only), runs without the package's replica-set global setup (which it does not use), and is re-run once if mongod still could not be launched. Each upstream suite gets one retry. A real regression fails every attempt.
- Symlinks and special files inside the submitted folders are refused, every command has a timeout, and candidate-written reward or report files are overwritten by the verifier's own.

## Expert time estimate
300 minutes for an engineer who knows TypeScript and the three databases but not this codebase (`metadata.expert_minutes`). This is an estimate, not a measurement.

## Run evidence
Made on 2026-12-26 by building both images from this package with `--network none` and running the separate verifier with only the four `src/` folders transferred (2 CPUs and 4 GB per container, four gradings at a time; one grading takes about 2.5 minutes).

| Run | Result | Where |
|---|---|---|
| Oracle 1, 2, 3 (`solution/solve.sh` on a clean starter) | reward 1 each; 23 of 23 cases passed in every run (58 hidden checks, build and typecheck, 675 upstream tests) | `runs/oracle/run_1/` to `run_3/` |
| No-op (starter untouched) | reward 0; all 11 PASS_TO_PASS cases passed (build, typecheck, 675 upstream tests), all 12 FAIL_TO_PASS cases failed | `runs/nop/run_1/` |
| Controls: `packages/agenda/src/Job.ts` removed, `packages/mongo-backend/src/MongoJobRepository.ts` emptied, decoy `ctrf.json`/`reward.txt` planted in two submitted folders and in the verifier's `/logs/verifier` | reward 0 each, 23 cases reported (the first two fail to build) | `runs/controls.log` |
| Control: the agent's `jobprocessor-stop-race` and `postgres-backend` tests deleted, its agenda vitest `testTimeout` set to 1 ms and its redis-backend `build` script set to `exit 1` (confirmed in its files) | ignored: only the four `src/` folders were transferred; the pristine suites and scripts ran; reward 1 with the reference | `runs/controls.log` |

Each run folder holds the verifier output (`verifier.log`), `ctrf.json` and `reward.txt`. `runs/verify.log` holds the image checks (tool versions, no `.git`, no hidden file or reference in the solver image), the no-op and oracle sessions, and a final check that every built file is byte-identical to this package; `runs/summary.json` lists the per-case results.

## Originality
Built from a public GitHub pull request. The instruction, hidden checks, verifier and reference patch were written for this task and are not taken from a public benchmark.
