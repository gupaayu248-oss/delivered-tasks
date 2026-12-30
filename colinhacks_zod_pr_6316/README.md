# colinhacks_zod_pr_6316: cheap failed-parse errors in zod v4

Package `originbench/colinhacks_zod_pr_6316`, revision 1.0.0 (Harbor schema 1.4, scoring: standard CTRF).

zod is a TypeScript schema validation library. In the starter, every failed parse in the v4 API builds a `ZodError` that pretty-prints all of its issues to JSON for `message` up front, defines a closure-bearing `toString` and five more helper properties as own properties of every instance, and re-renders the whole message after every `addIssue` / `addIssues`. A caller that only checks `success`, or catches and discards the error, pays for all of it. The task is to make building the error cheap through every entry point (sync, async, throwing, non-throwing, encode/decode, schema methods, `zod/mini`, direct construction): render the message only when it is read and at most once per set of issues, carry at most five own properties, make adding issues cost linear work, never change objects or prototypes zod does not own, keep dropped errors collectable, and change nothing callers can observe. The solver sees `instruction.md` and the repository at `/app`.

This task comes from the Task Factory Debugging-and-Repair pipeline (category performance debugging), where it was accepted after a genuine agent failure. Its hidden probe checks, expected values and offline dependencies are reused; the packaging, the separate verifier, the wider upstream gate and the CTRF scoring are new (see "Changes from the pipeline task").

## Layout
| Path | Content |
|---|---|
| `task.toml` | Harbor 1.4 configuration. Exports `/app/packages/zod/src` to a separate verifier. |
| `instruction.md` | The only text the solver receives. |
| `Author.md` | Design ledger: scope, difficulty, solution parts, every check mapped to an instruction sentence and case, wrong-solution plan, reward-hacking review. |
| `environment/Dockerfile` | Solver image, built with no network from a digest-pinned base. |
| `environment/repo/` | The upstream repository at the base commit, without Git history; its three symlinks (`README.md`, `CLAUDE.md`, `.cursorrules`) are stored as regular copies of their targets. |
| `environment/node-modules.tar` | The vendored development toolchain (vitest 4.1.5, tsx 4.19.3, typescript 5.5.4, @types/node and their dependencies), unpacked to `/app/node_modules`. |
| `solution/solve.sh`, `solution/fix.patch` | Reference solution: one patch to three files under `packages/zod/src/v4/` (`core/errors.ts`, `core/core.ts`, `classic/errors.ts`). |
| `tests/Dockerfile` | Separate verifier image, built with no network from the same pinned base. |
| `tests/test.sh` | Verifier entry point (root). Writes `/logs/verifier/ctrf.json` and `/logs/verifier/reward.txt`. |
| `tests/runner_entry.sh` | Candidate-side harness, run as the unprivileged user `runner`: runs the probe checks and the upstream gate and prints one JSON result line per check. |
| `tests/probes/probe.mts` | 25 deterministic probe checks plus the load gate G1 (exact counters: message renderings, issue-payload reads, own properties, live weak references after `gc()`; result digests). Public API only. |
| `tests/probes/vitest.gate.config.mjs` | Grader-side vitest configuration for the upstream gate G2. |
| `tests/expected/checks.json` | Expected values and assertions for all 27 checks (root-only during grading). |
| `tests/score_checks.py` | Per-check scorer (assertion semantics of the pipeline's fixed scorer). |
| `tests/requirements.json` | `requirements-v1` cases: 15 FAIL_TO_PASS, 12 PASS_TO_PASS, each quoting `instruction.md`. |
| `tests/manifest.json` | Check registry: every check with its case, instruction sentence, solution parts and starter result. |
| `tests/zod-base.tar.gz` | The starter repository without the runtime files of `packages/zod/src` (its test files are kept): the verifier's pristine tree. |
| `tests/node-modules.tar.gz` | The vendored toolchain for the verifier image. |
| `runs/` | Evidence for this revision: 3 oracle runs and 1 no-op run, plus `verify.log`, `controls.log`, `summary.json`. |
| `MANIFEST.sha256` | SHA-256 of every other file in the package. |

## Source and license
Source: https://github.com/colinhacks/zod, merged pull request #6316 ("lazy ZodError construction"), base commit f722bcddab2bb02bb7c2d801d736f042b99a2cfb. zod is by Colin McDonnell and the zod contributors.
License: MIT (upstream zod, Copyright (c) 2025 Colin McDonnell). The license text is kept unchanged in `environment/repo/LICENSE`.

- The npm packages in `environment/node-modules.tar` and `tests/node-modules.tar.gz` are unmodified releases from the npm registry under their own licenses (recorded in each package's `package.json` / license file).
- `instruction.md`, the probes, the expected values, the verifier and the reference patch were written for this task by Ayush Gupta (Task Factory). The reference keeps the idea of the upstream PR (render the message lazily) and goes further: helper properties off the instance, linear `addIssue`, ownership-safe `init`, collectability. The PR's unrelated `__proto__` hardening, docs and record changes are not part of the task.

## Environment and isolation
- Both images are built with `--network none` from `node:22-bookworm` pinned by digest. The vendored toolchain comes from the shipped archive; nothing is downloaded. zod has no runtime dependencies.
- The solver image contains the starter repository (no `.git`, no symlinks, no credentials) and the toolchain in `/app/node_modules`. It contains no probe, expected value, verifier or reference file. The agent runs as the unprivileged user `agent` with no network.
- The verifier receives only `/app/packages/zod/src` (`artifacts = ["/app/packages/zod/src"]`). It refuses symbolic links and special files, copies the pristine repository from `/opt/zod-base` into a fresh `mktemp -d /var/tmp/grade-XXXXXX` tree and puts only the submitted runtime files into it: files under a `tests/` folder and `*.test.ts` files of the submission are ignored, so every test file, configuration file and script is the original one. `instruction.md` states this.
- `tests/` is made root-only before any candidate code runs. The harness runs as the unprivileged user `runner` with `env -i`, a fixed `PATH` and no capabilities (`setpriv --no-new-privs`), so it can read neither the expected values nor the scorer. The verifier never runs `solution/solve.sh`.

## Grading
`runner_entry.sh` (user `runner`), with the vendored root-owned toolchain linked as `node_modules`:
1. **Probes (G1, A–F):** `node --expose-gc --import tsx probes/probe.mts` imports the candidate's `packages/zod/src/index.ts` and `mini/index.ts`. Before importing candidate code it wraps `JSON.stringify` (calls with a replacer function = message renderings), captures `Proxy`, `Reflect` and `fs.writeSync`, and builds issue payloads as counting `Proxy` objects, so rendering through any serializer is seen. Each result line is written with the captured `writeSync`. If that process stops early (crash, exit, hang), every check without a result line is re-run alone in its own process with a 60 s limit.
2. **G2:** the upstream regression gate. vitest runs every test file of `packages/zod/src` (the pristine copies) except three that import packages that are not vendored; its JSON report must show exactly 1863 tests passed, 0 failed, 0 skipped and no failed suite.

`score_checks.py` (root) requires exactly one result line per check and checks every assertion in `tests/expected/checks.json`: exact counters (renderings, payload reads, own properties, live weak references), work ratios between two sizes for `addIssue(s)`, and SHA-256 digests of the observable results (message texts, key lists, helper outputs), which are identical on the starter and the reference. There are no clocks, sleeps or stress volume. A case passes only when all of its checks pass; reward is 0 if any PASS_TO_PASS case fails, otherwise passed FAIL_TO_PASS cases / 15.

| FAIL_TO_PASS (15) | check | PASS_TO_PASS (12) | check |
|---|---|---|---|
| safeparse-construction | A1 | sources-load | G1 |
| fresh-error-own-properties | A2 | message-text-unchanged | A5 |
| throwing-parse-construction | A3 | error-shape-unchanged | A6 |
| message-rendered-once | A4 | foreign-objects-untouched | D2 |
| async-parse-construction | B1 | detached-helpers | D3 |
| mini-construction | B2 | assigned-message | D4 |
| direct-construction | B3 | subclass-helpers | D5 |
| encode-decode-construction | B4 | instances-independent | E1 |
| schema-method-construction | B5 | errors-collectable | E3 |
| object-schema-construction | F2 | generated-corpus-unchanged | F1 |
| add-issue-one-at-a-time | C1 | same-length-errors-independent | F3 |
| add-issues-in-batches | C2 | upstream-regressions | G2 |
| add-issue-after-read | C3 | | |
| helpers-never-render | D1 | | |
| minimal-renders-across-cycles | E2 | | |

The split comes from a real no-op run: every FAIL_TO_PASS check fails on the starter and every PASS_TO_PASS check passes there.

## Runs (this revision)
See `runs/summary.json`, `runs/verify.log` (oracle 1–3, no-op) and `runs/controls.log` (missing file, emptied file, decoy reports, tampered agent tests and configuration). All runs used images built from this package with `--network none`, 2 CPUs and 4 GB per container, and only `/app/packages/zod/src` was transferred to the verifier.

## Changes from the pipeline task
1. **Separate verifier and CTRF.** The pipeline graded in the solver image as root with a root-only `/opt/pristine` snapshot and a binary reward. Grading now happens in a separate image on a pristine copy of the starter with only the submitted runtime files; the 27 checks are grouped into 27 CTRF cases (one check per case).
2. **Upstream gate widened.** G2 was a slice of three test files (`error`, `detached-methods`, `prototypes`). It is now every test file of `packages/zod/src` except three that import unvendored packages: 1863 tests, at an exact count, passing on both the starter and the reference.
3. **Per-check fallback.** `probe.mts` accepts `PROBE_ONLY=<check id>`; `runner_entry.sh` re-runs any check that produced no line in the main run alone, so one crashing or hanging check cannot fail the others. No assertion, counter or expected value of the probe checks changed.
4. **`instruction.md`:** the pipeline's fixed grading-rules paragraph ("changes that add lint, type or warning suppressions, that modify or delete existing tests ... make the grade fail") is replaced by the sentence saying only the runtime files under `packages/zod/src/` are graded. The v5 grader never uses the submission's tests, configuration or scripts and does not inspect suppressions, so the old paragraph would describe rules that are not applied. The seven requirement paragraphs are unchanged.
5. **Environment:** the DR image's grader parts (`/opt/pristine`, the `runner` user, `/opt/vendor`) are removed from the solver image; the toolchain ships as `node-modules.tar` and is unpacked to `/app/node_modules`. The `.git` directory and the three repository symlinks are gone; the tree is byte-identical to upstream `f722bcdd` otherwise (the pipeline's sanitized base `9a4126e2` has the same tree).
6. **Agent timeout** follows the template (2400 s; the pipeline used 28800 s).
