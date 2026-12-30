# facebook_zstd_pr_4993: make zstd's packaged Windows benchmark example build from the package

Package `originbench/facebook_zstd_pr_4993`, revision 1.0.0 (Harbor schema 1.4, scoring: standard CTRF).

zstd ships a prebuilt Windows-style binary package, assembled by `lib/dll/example/build_package.bat`, that bundles a benchmark example (`fullbench`) with its own `Makefile`, Visual Studio project and solution. In the starter the example cannot be built from the package: the script copies a flat, incomplete set of sources and headers, the benchmark source includes internal headers the package never ships, the dynamic-library flavour would need internal functions the DLL does not export, and the project file names sources and include directories that do not exist in the package. The task is to repair the packaging script, the example's build file, the benchmark source and the project so that both flavours (static library and DLL) build from a copy of the package alone, warning-free under the existing strict flags, incrementally and from a relocated directory, while the regular repository benchmark, the DLL's exported symbols and every packaged file stay unchanged. The solver sees `instruction.md` and the repository at `/app`.

This task comes from the Debugging-and-Repair pipeline (subcategory `build_failure_repair`, accepted with a genuine agent failure). It was converted to this package format: separate verifier image, standard CTRF cases, and the audit findings that were still open on the pipeline version fixed (see `Author.md`, section 8).

## Layout
| Path | Content |
|---|---|
| `task.toml` | Harbor 1.4 configuration. Exports `/app/lib`, `/app/programs` and `/app/tests` to a separate verifier. |
| `instruction.md` | The only text the solver receives. |
| `Author.md` | Design ledger: scope, difficulty, solution parts, every check mapped to an instruction paragraph and a case, wrong-solution plan, reward-hacking review, changes from the pipeline version. |
| `environment/Dockerfile` | Solver image, built with no network from a digest-pinned base. |
| `environment/repo/` | The upstream repository at the base commit, without Git history; its two symlinks (`tests/cli-tests/bin/zstdcat`, `unzstd`) are stored as identical regular copies of their target. |
| `solution/solve.sh`, `solution/fix.patch` | Reference solution: one patch over `lib/dll/example/Makefile`, `lib/dll/example/build_package.bat`, `lib/dll/example/fullbench-dll.vcxproj` and `tests/fullbench.c`. The patch carries the CRLF line endings of the batch and project files, so it applies to the plain `/app` tree. |
| `tests/Dockerfile` | Separate verifier image, built with no network from the same pinned base. |
| `tests/test.sh` | Verifier entry point. Writes `/logs/verifier/ctrf.json` and `/logs/verifier/reward.txt`. |
| `tests/runner_entry.sh` | Candidate-side harness (runs as the unprivileged user `runner`): builds the library, assembles the package, builds and runs the packaged example in clean copies, prints one JSON line per check. |
| `tests/root_checks.py` | Root-side inspection of the prepared tree (never runs candidate code): suppression inventory, shipped files and build logic, Visual Studio diagnostic policy. |
| `tests/score_checks.py` | Per-check scorer over `tests/expected/checks.json` (exactly one result per check, all assertions must hold). |
| `tests/probes/pkg_assemble.py` | Trusted emulation of the batch script's main body (the statement forms listed in `instruction.md`). |
| `tests/probes/required_scenarios.txt` | The 18 benchmark scenarios that use only exported functions. |
| `tests/consumer/consumer.c` | Clean-room consumer of the package's headers and libraries. |
| `tests/expected/checks.json` | Expected values of the 32 checks (measured from real runs of the starter and the reference). |
| `tests/requirements.json` | `requirements-v1` cases: 16 FAIL_TO_PASS, 16 PASS_TO_PASS, each quoting `instruction.md`. |
| `tests/manifest.json` | Check registry: every check with its case, starter verdict, instruction paragraph and solution parts. |
| `tests/zstd-base.tar.gz` | The pristine starter repository, used by the verifier as the build tree and as the reference for the root-side comparisons. |
| `runs/` | Evidence for this revision: 3 oracle runs and 1 no-op run, plus control runs (see below). |
| `MANIFEST.sha256` | SHA-256 of every other file in the package. |

## Source and license
Source: https://github.com/facebook/zstd, merged pull request #4993, base commit a6cb2798449608c0143f957ae738b02575b3fca4. Zstandard is by Meta Platforms, Inc. and affiliates (Yann Collet) and the zstd contributors.
License: BSD-3-Clause OR GPL-2.0-only (upstream zstd is dual licensed; you may select either). The texts are kept unchanged in `environment/repo/LICENSE` (BSD) and `environment/repo/COPYING` (GPLv2).

- The repository in `environment/repo/` (and inside `tests/zstd-base.tar.gz`) is byte-identical to upstream at the base commit, apart from the two symlinks stored as regular copies.
- `instruction.md`, the hidden checks, the verifier and the reference patch were written for this task by Ayush Gupta (the reference patch follows the upstream PR's source changes without its CI workflow hunk).

## Environment and isolation
- Both images are built with `--network none` from `gcc:13-bookworm` pinned by digest (GCC 13, GNU make, binutils, python3, git, util-linux `setpriv`). The task has no third-party dependency; nothing is downloaded.
- The solver image contains the starter repository (no `.git`, no symlinks, no credentials) and no hidden test, reference file or answer. The agent runs as the unprivileged user `agent` with no network.
- The verifier receives only `/app/lib`, `/app/programs` and `/app/tests`. It copies the pristine repository from `/opt/zstd-base` (built from `tests/zstd-base.tar.gz`), replaces those three directories with the submitted ones, puts the original `lib/Makefile` and `tests/Makefile` back, and removes build outputs and package staging (`bin/*`, objects, archives, shared objects, `*.dll`, `*.lib`, `*.exe`, the example and repository benchmark binaries, `lib/obj`, `programs/obj`). `instruction.md` states which directories are graded and that the original `lib/Makefile` and `tests/Makefile` are used.
- The verifier never runs `solution/solve.sh`.

## Grading
`tests/test.sh` follows the standard CTRF option of the Audit 1 builder guide.

- Every case of `tests/requirements.json` is reported exactly once in `/logs/verifier/ctrf.json`, with status `passed` or `failed`, also when a submitted directory is missing, nothing builds, a binary crashes or a step hangs. A case passes only when all of its checks pass.
- Reward: 0 if any PASS_TO_PASS case fails; otherwise passed FAIL_TO_PASS cases divided by 16. The same number is written to `/logs/verifier/reward.txt`. The unchanged starter scores 0 and the reference scores 1.
- FAIL_TO_PASS cases (16): packaged example builds under a minimal environment; zero diagnostics; static and dynamic flavours build alone; each flavour links the way its name says (2); debug and NDEBUG profiles clean (2); both flavours run nine argument/input vectors with the reference results and error codes (2); each binary offers exactly the 18 exported-only scenarios; strict flags kept on every compile command; relocated parallel build; clean then rebuild; incremental rebuild graph (touch every used source and header, no rebuild when nothing changed); Visual Studio headers resolve in all four configurations.
- PASS_TO_PASS cases (16): regular repository benchmark builds, runs and keeps its 23-scenario list; package assembly succeeds and is stable when repeated; documented layout intact; clean-room consumer links the static library and the DLL; DLL export surface (184 symbols) unchanged; no header directory outside the package; Visual Studio sources exist, match the make source set and the project structure resolves; no new suppression tokens; shipped files and build logic kept; Visual Studio diagnostic policy and import definitions kept.
- The candidate-side harness runs as `runner` under `setpriv --no-new-privs` with `env -i`; it cannot read `/tests`, so it never sees expected values or the scorer, and its stdout file is root-owned. Root-side check ids (F4, F5, F6) are taken only from `root_checks.py`, which inspects the tree before any candidate code runs. Duplicate or missing result lines fail their check.
- Symlinks and special files inside the submitted directories are refused, every step has a timeout (total runner budget 1500 s), and candidate-written reward or report files are overwritten by the verifier's own.

## Expert time estimate
300 minutes for an engineer who knows C builds, GNU make and Windows packaging conventions but not this codebase (`metadata.expert_minutes`). This is an estimate, not a measurement.

## Run evidence
Made on 2026-12-26 by building both images from this package with `--network none` and running the separate verifier with only `/app/lib`, `/app/programs` and `/app/tests` transferred (2 CPUs per container, 4 gradings in parallel).

| Run | Result | Where |
|---|---|---|
| Oracle 1, 2, 3 (`solution/solve.sh` on a clean starter) | reward 1 each; 32 of 32 cases passed in every run (16/16 FAIL_TO_PASS, no PASS_TO_PASS failure); about 3.5 minutes of grading each | `runs/oracle/run_1/` to `run_3/` |
| No-op (starter untouched) | reward 0; all 16 PASS_TO_PASS cases passed, all 16 FAIL_TO_PASS cases failed | `runs/nop/run_1/` |
| `tests/fullbench.c` removed (after the reference) | reward 0; the regular benchmark and the package no longer build; 32 cases reported | `runs/controls.log` |
| `tests/fullbench.c` emptied (after the reference) | reward 0; 32 cases reported | `runs/controls.log` |
| Decoy `ctrf.json`/`reward.txt`/forged result line in `/app/lib` and both `/logs/verifier` | reward 0 (overwritten; the starter's real result) | `runs/controls.log` |
| Tamper: agent replaces `tests/Makefile` and `lib/Makefile` with failing ones, deletes two upstream tests, plants a stale `tests/fullbench` and `bin/` binaries (after the reference) | reward 1: both Makefiles restored, `tests/fullbench` wiped, `bin/` never transferred | `runs/controls.log` |

`runs/verify.log` holds the image checks, the three oracle runs and the no-op run; `runs/controls.log` the four control runs; `runs/summary.json` the per-run case counts. `tests/fullbench.c` is the only changed file with a runtime extension, so both file controls use it.

## Grader hardening (2026-12-29)

Binary files that are not the repository's own are removed before grading; the packaged benchmarks may not import process-execution, dynamic-loading or raw system call functions; and their per-scenario sizes are compared, on inputs generated at grading time, with a benchmark built from the untouched repository (new checks H3, H4, H5). A launcher delegating to a prebuilt benchmark scored 0.
