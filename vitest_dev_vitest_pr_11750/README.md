# vitest_dev_vitest_pr_11750: no inline source-map payload in compiled Vitest modules

Package `originbench/vitest_dev_vitest_pr_11750`, revision 1.0.0 (Harbor schema 1.4, scoring: standard CTRF).

Vitest is a test runner built on Vite. In the starter, every module Vitest evaluates arrives with its source map
appended as a base64 `//# sourceMappingURL=data:...` comment, so the JavaScript compiler is handed the map text as part
of the module source on every load. Map-heavy modules therefore cost far more compiled characters than their code. The
task is to keep the map available to everything that needs it (stack-trace mapping, the Vite module graph, the
filesystem module cache and a debugger attached to the main process) while ordinary runs compile modules with zero
inline map payload and at most 75% of the starter's compiled characters. That must hold across the `threads`, `forks`,
`vmThreads` and `vmForks` pools, for dependencies fetched warm, and for the in-process server runner. Test values, error
kinds and messages, mapped stack locations, cache reloads, debugger behavior and edit/rerun cycles must stay correct.
The solver sees `instruction.md` and the repository at `/app`.

This task comes from the Task Factory Debugging-and-Repair pipeline (category performance debugging), where it was
accepted after a genuine agent failure. Its hidden probe checks, expected values and offline dependencies are reused;
the packaging, the separate verifier, the wider upstream gate and the CTRF scoring are new (see "Changes from the
pipeline task").

## Layout
| Path | Content |
|---|---|
| `task.toml` | Harbor 1.4 configuration. Exports `packages/vitest/src`, `packages/utils/src` and `packages/web-worker/src` to a separate verifier. |
| `instruction.md` | The only text the solver receives. |
| `Author.md` | Design ledger: scope, difficulty, solution parts, every check mapped to an instruction sentence and case, wrong-solution plan, reward-hacking review, changes from the pipeline task. |
| `environment/Dockerfile` | Solver image, built with no network from a digest-pinned base. |
| `environment/repo/` | The upstream repository at the base commit, without Git history (no symlinks). |
| `environment/vendor.tar.gz` | pnpm 11.28.6 and `deps.tar`, the lockfile-resolved `node_modules` trees of every workspace package (unmodified registry releases), unpacked into `/app`. |
| `solution/solve.sh`, `solution/fix.patch` | Reference solution: one patch to 14 runtime files under the three graded directories (no type-only file is changed; see Notes). |
| `tests/Dockerfile` | Separate verifier image, built with no network from the same pinned base. |
| `tests/test.sh` | Verifier entry point (root). Writes `/logs/verifier/ctrf.json` and `/logs/verifier/reward.txt`. |
| `tests/runner_entry.sh` | Candidate-side harness, run as the unprivileged user `runner`: builds the runtime packages, runs the upstream gate and the probe, prints one JSON result line per check. |
| `tests/probes/probe.mjs` | The probe: 16 generated fixtures run through Vitest's public Node API (`createVitest`) and the Node inspector, giving 23 deterministic checks (exact character counts of compiled module source and inline map payloads, mapped error locations, SHA-256 digests of the test values). |
| `tests/probes/runtime-rollup.config.mjs` | Builds only the runtime bundles of `packages/vitest` from the repository's own rollup configuration. |
| `tests/expected/checks.json` | Expected values and assertions for all 25 checks (root-only during grading). |
| `tests/score_checks.py` | Per-check scorer (assertion semantics of the pipeline's fixed scorer). |
| `tests/requirements.json` | `requirements-v1` cases, each quoting `instruction.md`. |
| `tests/manifest.json` | Check registry: every check with its case, instruction sentence, solution parts and starter result. |
| `tests/vitest-base.tar.gz` | The starter repository without the three graded directories: the verifier's pristine tree. |
| `tests/vendor.tar.xz` | The same vendored archive for the verifier image (compressed differently, so no file is byte-identical to `environment/`). |
| `runs/` | Evidence for this revision: 3 oracle runs and 1 no-op run, plus `verify.log`, `controls.log`, `summary.json`. |
| `MANIFEST.sha256` | SHA-256 of every other file in the package. |

## Source and license
Source: https://github.com/vitest-dev/vitest, merged pull request #11750, base commit f21f224bad11e738840bda1f4b6d64dd7de4a425. Vitest is by VoidZero Inc. and the Vitest contributors.
License: MIT (upstream Vitest, Copyright (c) 2021-Present VoidZero Inc. and Vitest contributors). The license text is kept unchanged in `environment/repo/LICENSE`.

- The packages in `deps.tar` (inside `environment/vendor.tar.gz` and `tests/vendor.tar.xz`) and pnpm itself are unmodified registry releases under their own licenses (recorded in each package's `package.json` / license file).
- `instruction.md`, the probe, the expected values, the verifier and the reference patch were written for this task by Ayush Gupta (Task Factory). The reference follows the idea of the upstream PR: carry the map next to the code instead of inside it, and re-inline it only where a debugger needs it.

## Environment and isolation
- Both images are built with `--network none` from `node:24-bookworm` pinned by digest. pnpm and every dependency come from the shipped vendor archive; nothing is downloaded. In the solver image the agent works as user `agent`; `PNPM_CONFIG_OFFLINE=true`.
- The verifier copies only the three graded directories (regular files and directories; symbolic links and special files are refused) into a fresh copy of `/opt/vitest-base`, unpacks the root-owned `deps.tar` into it and runs everything there as the unprivileged user `runner` with `env -i`. The candidate's package manifests, lockfile, build configuration, tests and any `node_modules` are never used. `/tests` (expected values, scorer) is root-only.
- G1 builds the runtime packages with the repository's own build scripts: `pnpm -r --filter '@vitest/mocker...' --filter '@vitest/expect...' run build` (which builds `@vitest/utils`), the runtime bundles of `packages/vitest` (rollup with the repository's configuration) and `@vitest/web-worker`.
- G2 runs 21 pristine unit test files of `test/unit` around module loading, source maps, stack traces, inline and file snapshots and web workers, in the `threads`, `forks` and `vmThreads` projects, and requires vitest's own JSON report to show exactly 367 passed, 0 failed, 23 skipped, 0 todo (390 total). Both the starter and the reference give exactly these counts. The run is retried once if vitest itself fails.
- The probe runs once over all fixtures; a check that produced no result line is re-run alone (`PROBE_ONLY`) with fresh output and cache directories, together with the fixtures it builds on, so a crash or hang fails only the checks it affects.
- A trap always writes `ctrf.json` (one row per case) and `reward.txt`.

## Scoring
Standard CTRF: reward 0 if any PASS_TO_PASS case fails, otherwise passed FAIL_TO_PASS cases / all FAIL_TO_PASS cases.
The FAIL_TO_PASS / PASS_TO_PASS split comes from a real no-op run (see `tests/manifest.json`, field `starter`).

## Runs (this revision, `runs/`)
Both images built from this package with `--network none`; only the three graded directories are given to the verifier;
2 CPUs and 4 GB per container, 4 runs in parallel on a loaded host.

| Run | Reward | Detail |
|---|---|---|
| Oracle 1, 2, 3 (final 14-file reference) | 1, 1, 1 | 24/24 cases (21 FAIL_TO_PASS, 3 PASS_TO_PASS), 25/25 checks, gate 367 passed / 23 skipped; 108–135 s of grading |
| No-op | 0 | all 3 PASS_TO_PASS passed, all 21 FAIL_TO_PASS failed (same verdicts as the pipeline's no-op) |
| `packages/vitest/src/node/environments/serverRunner.ts` removed (on the reference) | 0 | build fails; 24 rows reported |
| `packages/vitest/src/node/environments/transformService.ts` emptied (on the reference) | 0 | build fails; 24 rows reported |
| `packages/web-worker/src/runner.ts` emptied (on the reference) | 0 | the web-worker build fails; 24 rows reported |
| Decoy `ctrf.json`/`reward.txt` and a forged result line in `/app/packages/vitest/src` and `/logs/verifier` (starter) | 0 | overwritten by the verifier's report |
| Tamper (on the reference): agent deletes `test/unit` `sourcemap.test.ts` and `error.test.ts`, guts `inline-snap.test.ts`, empties `test/unit/vite.config.ts`, makes `packages/vitest/rollup.config.js` throw | 1 | ignored; the pristine files were used |

Every one of the 14 runtime files the reference changes was also removed and, separately, emptied on top of the
reference in a build-only sweep: all 28 variants fail the G1 build (reward 0). `runs/controls.log` also records why the
four declaration-only hunks were dropped (see Notes): with the earlier 18-file reference, removing or emptying each of
those files still scored 1 (8 of 8).

No probe check needed the single-check re-run in any of these runs. `runs/verify.log` starts with the image checks
(tool versions, solver user `agent`, no `.git`, no hidden test, solution or verifier file in the solver image).

## Notes
- `environment/repo` is the upstream tree without Git history and without its one committed symbolic link,
  `test/e2e/project-references/packages/project-b/node_modules/project-a -> ../../project-a` (an e2e fixture link
  inside a `node_modules` folder). The vendored `deps.tar` carries the same link, and both images unpack it into the
  tree, so the built `/app` and the grading tree are unchanged.
- The reference patch changes only runtime files. The upstream change also widened four declaration-only files
  (`packages/vitest/src/types/general.ts`, `types/rpc.ts`, `node/types/config.ts`, `runtime/config.ts`: a `sourceMap`
  field on fetch results and an internal `inspector.openInMainProcess` flag). Those hunks compile to no JavaScript, and
  with them in the reference, removing or emptying any of these files still scored 1 (measured: 4 of 4 removals), so the
  audit's changed-file control could not have caught them. They were dropped; the built runtime code is identical and
  the instruction never asks for those declarations. Consequence: the reference no longer type-checks cleanly for those
  fields under `tsc` (the grader does not type-check; see `Author.md` section 8).
- The pipeline eval of this task was a binary 0, so the partial-credit score under these 21 FAIL_TO_PASS cases is
  unknown until Eval 1.
