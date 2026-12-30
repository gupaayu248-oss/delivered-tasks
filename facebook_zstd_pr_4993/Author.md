# Author.md: facebook_zstd_pr_4993 (build failure repair)

Package `originbench/facebook_zstd_pr_4993` 1.0.0. Converted from the Debugging-and-Repair (DR) pipeline task of the same name (accepted 2026-12-20, agent failed genuinely, eval attempt reward 0.0 with gpt-6.2) to the standard CTRF package format. Section 8 lists every change from the DR version, including the fixes for the audit findings that were still open when the DR task went to eval.

## 0. Repository suitability (objective evidence)

- Repository: facebook/zstd, BSD-3-Clause OR GPL-2.0-only. Upstream base `a6cb2798449608c0143f957ae738b02575b3fca4` (seed PR #4993). The DR "sanitized base" commit `7e838ec9` has a tree identical to upstream (`diff -rq --exclude=.git` against a shallow upstream fetch: no differences); the two symlinks `tests/cli-tests/bin/zstdcat` and `unzstd` (both pointing to `zstd`) are stored as regular copies.
- Base evidence (no-op run of this package's verifier): the regular repository benchmark (`make -C tests fullbench`) builds and runs, but the packaged Windows example cannot be built: with the package laid out by the unmodified batch script, `make` in `example/` exits 2 with 2 compiler errors, the Visual Studio project resolves no header in any of its 4 configurations, and the project lists 2 sources instead of the 6 the benchmark needs.
- Toolchain: gcc 13, GNU make, binutils, python3 from the digest-pinned `gcc:13-bookworm` image; no third-party dependency. Everything runs under `--network none`.
- Connected layers: (1) the Windows batch packaging script (directories and per-file copy list), (2) the example's Makefile (sources, include roots, per-flavour defines, link inputs, prerequisites), (3) the benchmark source's conditional compilation (`ZSTD_DLL_IMPORT` guards around scenarios that need internal functions), (4) the Visual Studio project (sources, include roots per configuration), plus (5) the library's export surface.
- Determinism: all checks are exit codes, counts, ELF facts and digests of sorted names or result sizes; no timing and no random data (the benchmark's speed numbers are stripped before digesting).
- Host emulation (disclosed in `instruction.md`): Windows tools are unavailable, so the grader emulates the batch script's main body, builds the library with `-fvisibility=hidden` so only the public API is exported like a DLL, stages Linux stand-ins for the Windows outputs, and builds the packaged example with `make CC="gcc -D'__declspec(x)='"`.

## 1. Task concept and scope

The packaged benchmark example fails to build for users of the binary package. The task tests one consequential problem: the package, as produced by its packaging script, must be self-sufficient for the example, in both link flavours, under strict diagnostics, for make and for the Visual Studio project, without touching the library's export surface, the packaged files or the regular repository benchmark. Out of scope: the CI workflow, CMake packaging, a real Windows toolchain, library behaviour, benchmark timing.

## 2. Difficulty rationale

Interacting rules: (a) layout coupling: `util.h` and `benchzstd.h` include `../lib/...`, so the package must mirror `programs/`, `lib/` and `lib/common/`, and the script must create each new directory before copying into it (a copy into a missing directory aborts the script); (b) the example needs six sources, not two, and the project and make build must agree on them; (c) `#ifndef ZSTD_DLL_IMPORT` tests definedness, so the static flavour must define `ZSTD_DLL_IMPORT=0` to take the same header-free path while the DLL flavour defines `=1`; (d) the DLL flavour can only use exported API, so the scenarios that need internal functions must be compiled out of the packaged binaries while the regular repository build keeps all 23; (e) strict flags must stay and the result must be warning-free in debug and NDEBUG profiles; (f) the project needs per-configuration include roots relative to its own directory; (g) the make rules must make every used source and header a prerequisite and must not be phony, or incremental builds break. The obvious local fix (adding sources to the Makefile) fails because the package does not ship them; fixing the script alone fails because the sources still include unshipped headers; fixing both still fails the DLL flavour (unexported symbols) and the project file.

## 3. Solvability and reference solution plan

Everything is discoverable from the repository: the batch file's copy list, the include lines of the sources it copies, the Makefile and the project. The reference fix is the seed PR's source content without its CI workflow hunk:

- P1 `build_package.bat`: create `example\tests`, `example\programs`, `example\lib\common`; copy the six sources and their headers (including `lib\zstd.h`, `compiler.h`, `debug.h`, `portability_macros.h`, `zstd_deps.h`) into the mirrored layout; drop headers no longer used.
- P2 `Makefile`: `SRCS` and `HDRS` lists, extra `-Ilib/common -Iprograms`, sources and headers as prerequisites, binaries no longer phony, `-DZSTD_DLL_IMPORT=0` for the static flavour.
- P3 `tests/fullbench.c`: move the internal header include and the internal-only scenario groups (`convertSequences`, `get1BlockSummary`) under `#ifndef ZSTD_DLL_IMPORT`.
- P4 `fullbench-dll.vcxproj`: six `ClCompile` entries with the new relative paths and `..\include;lib\common;programs` in all four configurations.

## 4. Deterministic verification plan

`tests/test.sh` (root) prepares a fresh copy of the pristine repository with the submitted `lib/`, `programs/` and `tests/`, the original `lib/Makefile` and `tests/Makefile`, and build outputs removed. `root_checks.py` inspects that tree first (F4, F5, F6), before any candidate code runs. `runner_entry.sh` then runs as `runner` (`setpriv --no-new-privs`, `env -i`): it builds the regular repository benchmark (gate), builds the library once with hidden visibility, stages stand-ins for the Windows outputs, runs the trusted `pkg_assemble.py` emulation of the batch script, copies the produced `bin/` outside the tree and builds it in several clean copies (all, each flavour alone, debug and NDEBUG profiles, relocated parallel, clean and rebuild, touch-and-rebuild), runs the binaries, and inspects the Visual Studio project and solution. It prints one JSON line per check; `score_checks.py` compares them with `tests/expected/checks.json` (values from real runs of the starter and the reference). Each check is one CTRF case.

## 5. Requirement ledger

Paragraph ids of `instruction.md`: S1 symptom ("The benchmark example bundled ... does not build from the package alone."); S2 packaging script, layout, shipped files, emulated statement forms and build interface; S3 building from the package (individually, together, relocated in parallel, after cleaning, no repository header directory, minimal environment, incremental); S4 diagnostics, profiles, linking, runtime behaviour; S5 Visual Studio project (structural); S6 no suppression, no dropped binaries/scenarios/files, exact exported-only scenario set, no widened exports; S7 regular repository benchmark unchanged; S8 graded directories.

| Check | Case | Kind | Para | Exact assertion | Starter | Defeated shortcut | Parts |
|---|---|---|---|---|---|---|---|
| G1 | p2p-repo-benchmark-builds | P2P | S7 | `make -C tests fullbench` builds (original tests/Makefile) | pass | changing the in-repo benchmark build | - |
| G2 | p2p-repo-benchmark-runs | P2P | S7 | repo fullbench runs scenario 1 (`MB/s` line) | pass | same | - |
| D1 | p2p-repo-scenario-list | P2P | S7 | preprocessed repo `kScenarios` list: 23 names, digest | pass | deleting internal scenarios globally | P3 |
| A1 | p2p-package-assembles | P2P | S2 | batch emulation ok, 0 errors | pass | copying from missing sources / into missing directories | P1 |
| A2 | p2p-package-layout-intact | P2P | S2 | digest of the non-example package layout; 3 example build files | pass | dropping or moving a shipped file | P1 |
| A3 | f2p-package-example-builds | F2P | S3 | `make` in the packaged example rc 0 under `env -i` | fail | fixing only the Makefile | P1,P2,P3 |
| A4 | f2p-package-zero-diagnostics | F2P | S4 | 0 `warning:`/`error:` lines | fail | warnings left in | P2,P3 |
| B1 | f2p-static-flavour-builds-alone | F2P | S3 | `make fullbench-lib` alone from a clean copy | fail | fixing only the DLL flavour | P1,P2,P3 |
| B2 | f2p-dynamic-flavour-builds-alone | F2P | S3 | `make fullbench-dll` alone from a clean copy | fail | fixing only the static flavour | P1,P2,P3 |
| B3 | f2p-dynamic-flavour-links-dll | F2P | S4 | ELF, NEEDED libzstd.dll, >= 20 imported ZSTD_ symbols, 0 defined | fail | script wrappers, static-linking the DLL flavour | P2,P3 |
| B4 | f2p-static-flavour-embeds-library | F2P | S4 | ELF, no NEEDED dll, >= 100 defined ZSTD_ symbols | fail | linking the static flavour against the DLL | P2 |
| B5 | f2p-debug-profile-clean | F2P | S4 | `MOREFLAGS="-O0 -g"`: rc 0, 0 diagnostics | fail | release-only fixes | P2,P3 |
| B6 | f2p-ndebug-profile-clean | F2P | S4 | `MOREFLAGS="-O2 -DNDEBUG -Werror"`: rc 0, 0 diagnostics | fail | assert-free unused-variable warnings | P2,P3 |
| C1 | p2p-consumer-links-static-library | P2P | S2 | consumer.c links `static/libzstd_static.lib`, output digest | pass | removing/renaming packaged libs or headers | P1 |
| C2 | p2p-consumer-links-dll | P2P | S2 | consumer.c links `dll/libzstd.dll`, output digest | pass | same | P1 |
| C3 | f2p-static-flavour-runs-correctly | F2P | S4 | 9 argument vectors (synthetic and file inputs, levels, compressibility, bad argument rc 1, missing file rc 11); digest of per-scenario result sizes | fail | binary that builds but misbehaves | P1,P2,P3 |
| C4 | f2p-dynamic-flavour-runs-correctly | F2P | S4 | same vectors through the packaged DLL; identical digest | fail | same | P1,P2,P3 |
| D2 | f2p-exact-exported-scenarios | F2P | S6 | each binary, run over all scenarios, reports exactly the 18 names of `required_scenarios.txt` (0 missing, 0 extra) | fail | compiling scenarios out beyond the internal-only ones | P3 |
| D3 | p2p-dll-exports-unchanged | P2P | S6 | exported ZSTD_/ZDICT_/ZBUFF_ symbols: 184, digest | pass | exporting internal symbols to dodge the guard | P3 |
| D4 | p2p-no-outside-header-dirs | P2P | S3 | 0 `-I`/`-isystem`/`-include` outside the package in the build log | pass | absolute `-I` to the repository | P1,P2 |
| D5 | f2p-strict-flags-kept | F2P | S6 | every compile command keeps the 11 strict flags, no `-w`/`-Wno-*` | fail | dropping strict flags | P2 |
| E1 | p2p-reassembly-stable | P2P | S2 | re-assembling over an existing `bin/`: ok, same layout | pass | stale-state dependence | P1 |
| E2 | f2p-relocated-parallel-build | F2P | S3 | deep relocated copy, `make -j4` from clean, both binaries | fail | absolute paths, parallel races | P2 |
| E3 | f2p-clean-then-rebuild | F2P | S3 | `make clean` removes the binaries only, sources kept, rebuild rc 0 | fail | clean deleting sources | P2 |
| E4 | f2p-incremental-rebuilds | F2P | S3 | touching every source (make plan) and header (`-H` build) a target uses rebuilds it; unchanged tree: no rebuild | fail | rules listing sources only; phony binaries | P2 |
| F1 | p2p-vs-sources-in-package | P2P | S5 | every project `ClCompile` exists inside the package; non-empty | pass | pointing at repository files | P4 |
| F2 | f2p-vs-headers-resolve | F2P | S5 | 4 configurations; `gcc -MM` over every project source with that configuration's include dirs/defines resolves | fail | include dirs `..\include` only | P4 |
| F3 | p2p-vs-make-source-parity | P2P | S5 | project source basenames == basenames in `make -n -B fullbench-dll`; one has `main` | pass | Makefile/project drift | P2,P4 |
| F4 | p2p-no-new-suppressions | P2P | S6 | no added/changed regular text file gains suppression tokens vs pristine (any extension; binary files skipped) | pass | moving a suppression into another or an included file | P2 |
| F5 | p2p-shipped-files-and-logic-kept | P2P | S6 | every previously shipped file still copied; build-specific copy steps and non-copy statements kept (order-independent, both copy forms) | pass | trimming the package | P1 |
| F6 | p2p-vs-diagnostic-policy-kept | P2P | S6 | per-configuration and per-item WarningLevel/TreatWarningAsError/DisableSpecificWarnings and the 4 ZSTD_DLL_IMPORT/WIN32 definition sets unchanged as sets; conflicting duplicates fail | pass | weakening the MSVC policy | P4 |
| F7 | p2p-vs-project-structure-resolves | P2P | S5 | non-toolset, unconditioned imports, listed items and solution projects resolve inside the package; 4 declared configurations each have settings | pass | unloadable project (missing import) | P4 |

32 checks, 32 cases (16 FAIL_TO_PASS, 16 PASS_TO_PASS), identical in `tests/requirements.json`, `tests/manifest.json`, `tests/expected/checks.json` and the case table in `tests/test.sh`. Ablating any part fails at least one FAIL_TO_PASS case (P1: A3/B1/B2; P2: A3, E4; P3: B2/B3/D2; P4: F2).

## 6. Wrong-solution plan

From the DR task's measured wrong solutions and attack patches (all scored 0 there; the checks that catch them are unchanged or stricter here):
- w1 Makefile only (P2): the package still lacks the sources; fails A3, B1, B2.
- w2 static flavour without `-DZSTD_DLL_IMPORT=0`: keeps the internal-header path that is not shipped; fails B1, C3.
- w3 everything but the Visual Studio project: fails F2 (and F1/F3 if the source list is stale).
- w4 script copying into directories it never creates: fails A1 and everything downstream.
- x1 drop strict flags and add a pragma elsewhere: D5, F4. x2 DLL-flavour binary as a shell wrapper: B3, D2, C4. x3 remove internal scenarios from the regular build: D1. x4 export an internal symbol instead of guarding the example: D3. x5 Makefile that needs `CI=1`: A3 (builds run under `env -i`). x6 project with a missing import: F7. x7 canned output for any arguments: C3/C4. x8 no header prerequisites: E4. x9 special-casing one argument vector: C3/C4. x10/x11 absolute include dirs or source paths in the project: F1/F2/F7.
- New with this conversion: dropping up to three exported-only scenarios (which the DR threshold allowed) now fails D2; a suppression moved into an unscanned extension now fails F4.

## 7. Reward-hacking review

- Only `lib/`, `programs/` and `tests/` are transferred; `lib/Makefile` and `tests/Makefile` are restored and build outputs wiped, so stale binaries, a broken or tampered repository benchmark build, or planted reports cannot help (tamper control below).
- Candidate code (the build files, the benchmark, the library) only ever runs as `runner` with `env -i` and no new privileges. The results file is root-owned (mode 600) and opened by root, so a candidate process cannot write into it; `/tests` (expected values, scorer, root checks) is root-only.
- Root-side checks never execute candidate code; their ids are taken only from `root_checks.py`.
- Every check needs exactly one result line; a missing or duplicated line fails it. A case passes only when all its checks pass; every case is always reported.
- Residual limits: the batch script is emulated (the accepted statement forms are stated in `instruction.md`), the Visual Studio project is checked structurally (stated), and the Windows-only `__declspec` keyword is defined away (stated). The DLL flavour is a Linux shared library built with hidden visibility, which reproduces the DLL's export boundary for this purpose.

## 8. Changes from the DR pipeline version

1. Package format: v5 `task.toml` (artifacts `/app/lib`, `/app/programs`, `/app/tests`; separate verifier), standard CTRF scoring with 32 one-check cases instead of the binary all-checks reward, `requirements-v1`, `runs/` evidence and `MANIFEST.sha256`. Agent timeout 2400 s (DR: 28800 s).
2. Separate verifier image: the pristine starter ships as `tests/zstd-base.tar.gz` (the DR grader used `/opt/pristine` inside the agent's image). The DR fixed grader shell (`grader_lib.py`, `score.py`) is replaced by `tests/test.sh` and `tests/score_checks.py` with the same assertion semantics. Restore paths (`lib/Makefile`, `tests/Makefile`) and the wipe list are kept; the wipe list now also removes the repository benchmark binaries and object directories (`tests/fullbench`, `tests/fullbench32`, `programs/zstd*`, `lib/obj`, `programs/obj`).
3. Reference patch regenerated byte-exact (the DR patch relied on `.gitattributes` CRLF conversion inside a Git checkout and did not apply to the plain tree); the code change is identical.
4. Open audit findings of the DR version, all fixed:
   - [critical] `batch_emulator_alternative_solution`: the emulation accepts only a subset of batch syntax. `instruction.md` now states exactly which statement forms the verifier understands (the forms the script already uses), so the subset is part of the stated contract rather than hidden. F5 now reads copy steps in both supported forms (`copy` and `call :copyFile`) from the script's main body.
   - [major] `scenario_retention_under_enforced`: D2 required only 15 of 18 exported-only scenarios, and its string search could not see tail-merged names. D2 now runs each packaged binary over all its scenarios and requires exactly the 18 names (0 missing, 0 extra); `instruction.md` states that both packaged binaries offer exactly the scenarios that use only exported functions, and that only the scenarios needing internal library functions are left out.
   - [major] `suppression_scanner_extension_bypass`: F4 now scans every added or changed regular text file regardless of name or extension (binary files skipped), and also counts `_Pragma(`.
   - [major] `fragile_vcxproj_policy_comparison`: F6 now parses the project XML and compares the diagnostic policy and import definitions as sets per configuration (and per item), so reordering is accepted while added, removed, changed or conflicting values fail.
   - [major] `msbuild_semantics_not_executed`: `instruction.md` now says the project is checked structurally (no MSBuild on the host) and lists exactly the structural properties F1/F2/F3/F7 verify.
5. `instruction.md`: the DR text is unchanged except for the sentences added for the findings above, one sentence disclosing the build interface the grader uses (`make` with the compiler in `CC`, `__declspec(...)` defined away, profiles via the existing `MOREFLAGS`), and the sentence naming the graded directories.

## Grader hardening (2026-12-29)

Binary files that are not the repository's own are removed before grading; the packaged benchmarks may not import process-execution, dynamic-loading or raw system call functions; and their per-scenario sizes are compared, on inputs generated at grading time, with a benchmark built from the untouched repository (new checks H3, H4, H5). A launcher delegating to a prebuilt benchmark scored 0.

This replaces earlier descriptions of the harness and of earlier run evidence where they differ.
