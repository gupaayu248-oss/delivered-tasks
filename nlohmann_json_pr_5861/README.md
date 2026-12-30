# nlohmann_json_pr_5861: cut the work of nlohmann/json's flatten(), unflatten(), diff() and patch()

Package `originbench/nlohmann_json_pr_5861`, revision 1.0.0 (Harbor schema 1.4, scoring: standard CTRF).

`flatten()`, `unflatten()`, `diff()` and `patch()`/`patch_inplace()` of nlohmann/json give correct results but execute more instructions and allocate more heap memory than they need on ordinary documents. The task is to bring that work down to stated fractions of the unmodified repository (instructions executed inside the call, heap blocks and bytes allocated by the call), for `json`, `ordered_json` and documents with a custom string type, in the multi-header sources and in the single-header distribution, while every result, `diff()` operation order and path, exception id, message and precedence, argument and failure state stays exactly as it is. The solver sees `instruction.md` and the repository at `/app`.

This task comes from the Debugging-and-Repair pipeline (subcategory `performance_debugging`, accepted with a genuine agent failure). It was converted to this package format: separate verifier image, standard CTRF cases, a widened upstream regression gate, and one defect of the pipeline's reference fixed (see `Author.md`, section 8).

## Layout
| Path | Content |
|---|---|
| `task.toml` | Harbor 1.4 configuration. Exports `/app/include` and `/app/single_include` to a separate verifier. |
| `instruction.md` | The only text the solver receives. |
| `Author.md` | Design ledger: scope, difficulty, solution parts, every check mapped to an instruction sentence and a case with its measured numbers, wrong-solution plan, reward-hacking review, changes from the pipeline version. |
| `environment/Dockerfile` | Solver image, built with no network from a digest-pinned base. |
| `environment/repo/` | The upstream repository at the base commit, without Git history (no symlinks). |
| `environment/vendor/debs/` | The Debian package of valgrind 3.19, installed offline in the solver image (the agent can measure work the way the grader does). |
| `solution/solve.sh`, `solution/fix.patch` | Reference solution: one patch over `include/nlohmann/detail/json_pointer.hpp`, `include/nlohmann/json.hpp` and the amalgamated `single_include/nlohmann/json.hpp`. |
| `tests/Dockerfile` | Separate verifier image, built with no network from the same pinned base. |
| `tests/test.sh` | Verifier entry point. Writes `/logs/verifier/ctrf.json` and `/logs/verifier/reward.txt`. |
| `tests/runner_entry.sh` | Candidate-side harness (runs as the unprivileged user `runner`): compiles the probes against the submitted headers, runs the smoke and unit-test gates, then `probes/drive.py`. Prints one JSON line per check. |
| `tests/probes/probe.cpp`, `tests/probes/drive.py` | Probe program (fixed-seed documents of fixed shapes; semantic probes over thousands of generated documents) and the driver that runs it under valgrind (callgrind for instructions inside the measured call, dhat for heap blocks/bytes net of input construction). |
| `tests/gate/test_data.hpp` | Stand-in for the CMake-generated header the repository's unit tests include (points at no test data; the one suite that needs the downloaded JSON test data is excluded). |
| `tests/score_checks.py` | Per-check scorer over `tests/expected/checks.json` (exactly one result per check, all assertions must hold). |
| `tests/expected/checks.json` | Expected values of the 46 checks: result digests recorded from the unmodified repository and work ceilings derived from the measured starter. |
| `tests/requirements.json` | `requirements-v1` cases: 35 FAIL_TO_PASS, 11 PASS_TO_PASS, each quoting `instruction.md`. |
| `tests/manifest.json` | Check registry: every check with its case, starter verdict, instruction sentence and solution parts. |
| `tests/nlj-base.tar.gz` | The pristine starter repository without `include/` and `single_include/`, used by the verifier as the build tree (original test sources and doctest). |
| `tests/valgrind-deb.tar.gz` | The same valgrind package for the verifier image (compressed, so no file under `tests/` is byte-identical to one under `environment/`). |
| `runs/` | Evidence for this revision: 3 oracle runs and 1 no-op run, plus control runs (see below). |
| `MANIFEST.sha256` | SHA-256 of every other file in the package. |

## Source and license
Source: https://github.com/nlohmann/json, merged pull request #5861, base commit 4da932f518feb262d29b08aedec10ec0c45fa501. JSON for Modern C++ is by Niels Lohmann and the nlohmann/json contributors.
License: MIT (upstream nlohmann/json, Copyright (c) 2013-2026 Niels Lohmann). The text is kept unchanged in `environment/repo/LICENSE.MIT`; the vendored third-party code inside the repository keeps its own licenses (`environment/repo/LICENSES/`). valgrind (`environment/vendor/debs/`, `tests/valgrind-deb.tar.gz`) is GPL-2.0-or-later, shipped unmodified as the Debian bookworm binary package.

- The repository in `environment/repo/` (and inside `tests/nlj-base.tar.gz`) is byte-identical to upstream at the base commit (checked with `diff -rq` against a fresh fetch).
- `instruction.md`, the probes, the verifier and the reference patch were written for this task by Ayush Gupta (the reference follows the upstream PR's source changes for these four operations, without its test and documentation hunks).

## Environment and isolation
- Both images are built with `--network none` from `gcc:13-bookworm` pinned by digest (GCC 13, GNU make, python3, git, util-linux `setpriv`); valgrind 3.19 is unpacked from the shipped Debian package with `dpkg-deb -x`. Nothing is downloaded.
- The solver image contains the starter repository (no `.git`, no symlinks, no credentials) and valgrind, and no hidden probe, expected value, reference file or answer. The agent runs as the unprivileged user `agent` with no network.
- The verifier receives only `/app/include` and `/app/single_include`. It copies the pristine repository (without those two directories) from `/opt/nlj-base` and inserts the submitted ones, so the repository's own tests, test helpers and build files are always the original ones. `instruction.md` states which directories are graded.
- The verifier never runs `solution/solve.sh`.

## Grading
`tests/test.sh` follows the standard CTRF option of the Audit 1 builder guide.

- Every case of `tests/requirements.json` is reported exactly once in `/logs/verifier/ctrf.json`, with status `passed` or `failed`, also when a submitted directory is missing, a header does not compile, a probe crashes or a step hangs. A case passes only when all of its checks pass.
- Reward: 0 if any PASS_TO_PASS case fails; otherwise passed FAIL_TO_PASS cases divided by 35. The same number is written to `/logs/verifier/reward.txt`. The unchanged starter scores 0 and the reference scores 1.
- FAIL_TO_PASS cases (35), one check each: the instruction/heap ceilings of `patch()`/`patch_inplace()`, `diff()`, `unflatten()` and `flatten()` on records, long nesting chains, wide flat objects, large arrays, arrays of arrays, escaped keys, documents where every value changed and single long chains; for `ordered_json` and the custom string type; in the single header; and `unflatten()`'s peak heap. Each ceiling is the stated percentage of the starter's own measurement for the same probe.
- PASS_TO_PASS cases (11): results unchanged for flatten, unflatten, diff (operations, order, paths, prefix argument) and patch (results, exception ids/messages/precedence, failed patch leaves target and patch unchanged, arguments unchanged), round trips, the same semantics in the single header, repeated calls independent, nothing retained and no peak growth over cycles, both distributions compile, the public-interface smoke gate, and the repository's own unit tests for these functions (`unit-json_patch`, `unit-json_pointer`, `unit-diagnostics`, `unit-ordered_json`, `unit-alt-string`) built from the pristine test sources at exact test-case and assertion counts.
- Work is measured by valgrind from outside the probe process: executed instructions are counted only inside the measured call (callgrind `--toggle-collect`), heap blocks/bytes are the run with the operation minus the run that only builds the inputs (dhat). The counts are deterministic, so parallel load does not change them.
- The candidate-side harness runs as `runner` under `setpriv --no-new-privs` with `env -i`; it cannot read `/tests`, so it never sees expected values or the scorer, and its stdout file is root-owned. Duplicate or missing result lines fail their check; stray processes and malformed probe output fail closed.
- Symlinks and special files inside the submitted directories are refused, every step has a timeout (total runner budget 2100 s), and candidate-written reward or report files are overwritten by the verifier's own.

## Expert time estimate
300 minutes for an engineer who knows modern C++ and nlohmann/json's internals moderately well but not these code paths (`metadata.expert_minutes`). This is an estimate, not a measurement.

## Run evidence
Made on 2026-12-26 by building both images from this package with `--network none` and running the separate verifier with only `/app/include` and `/app/single_include` transferred (2 CPUs and 4 GB per container, 4 gradings in parallel on a loaded host).

| Run | Result | Where |
|---|---|---|
| Oracle 1, 2, 3 (`solution/solve.sh` on a clean starter) | reward 1 each; 46 of 46 cases passed in every run (35/35 FAIL_TO_PASS, no PASS_TO_PASS failure); about 5 minutes of grading each | `runs/oracle/run_1/` to `run_3/` |
| No-op (starter untouched) | reward 0; all 11 PASS_TO_PASS cases passed (including the unit-test gate), all 35 FAIL_TO_PASS cases failed | `runs/nop/run_1/` |
| `include/nlohmann/detail/json_pointer.hpp` removed (after the reference) | reward 0; the probes do not compile; 46 cases reported | `runs/controls.log` |
| `single_include/nlohmann/json.hpp` emptied (after the reference) | reward 0; the single-header probes do not compile; 46 cases reported | `runs/controls.log` |
| Decoy `ctrf.json`/`reward.txt`/forged result line in `/app/include`, `/app/single_include` and both `/logs/verifier` | reward 0 (overwritten; the starter's real result) | `runs/controls.log` |
| Tamper: agent deletes `tests/src/unit-json_patch.cpp` and `unit-json_pointer.cpp`, replaces `unit-diagnostics.cpp` with an empty `main`, breaks `tests/CMakeLists.txt` and the `Makefile` (after the reference) | reward 1: none of these files is transferred; the pristine tests ran (G3 at the exact counts) | `runs/controls.log` |

`runs/verify.log` starts with the SHA-256 of every image build input, then holds the image checks, the three oracle runs and the no-op run; `runs/controls.log` the four control runs; `runs/summary.json` the per-run case counts. Each verifier log ends with the measured valgrind counters of every work check (`COUNTERS` lines). The changed files are headers (`.hpp`), which the gateway's changed-runtime-file controls do not count, so the two file controls above were run on the changed headers.

## Grader hardening (2026-12-29)

Heap totals are read from DHAT's structured output file, never from a log. Probe binaries containing a Valgrind client request, executable-memory or raw system call facilities, or a replaced allocator are refused. Every measured quantity also has a workload-specific lower bound. The instruction states the corresponding restrictions. A submission that prints fake heap totals and resets Callgrind counters scored 0.
