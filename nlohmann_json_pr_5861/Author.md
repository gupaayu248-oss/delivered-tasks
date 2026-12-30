# Author.md: nlohmann_json_pr_5861

Package `originbench/nlohmann_json_pr_5861` 1.0.0, converted from the Debugging-and-Repair (DR) pipeline task of the same name (accepted: the evaluated agent failed for genuine reasons, eval reward 0.0 under the pipeline's binary reward). Sections 0 to 6 carry over the pipeline design ledger, updated to this package; section 7 is the reward-hacking review of this verifier and section 8 lists every change from the pipeline version.

## 0. Repository suitability (objective evidence)
- Repository: nlohmann/json at upstream `4da932f518feb262d29b08aedec10ec0c45fa501` ("Make parsing from std::istream and FILE* fast (#5828)"), MIT, C++11 header-only library. Seed PR #5861 "Speed up flatten(), unflatten(), diff() and patch()". The pipeline's base commit `014ef589` was a re-commit of the same tree; `diff -rq` against a fresh upstream fetch shows no difference, so the upstream sha is `base_commit`.
- Build: one translation unit per probe, `g++ -std=c++17 -O2`, in the pinned `gcc:13-bookworm` image under `--network none`. The only extra tool, valgrind 3.19 (callgrind, dhat), is the Debian package unpacked with `dpkg-deb -x`.
- Connected subsystems: (1) `json_pointer::unflatten` (array-prefix detection, previous-key reuse), (2) `basic_json::patch_inplace` and the pointer resolution it uses, (3) `basic_json::diff` (path building, operation objects, member walk, ordered-object slow path), (4) `json_pointer::flatten` (insertion into `std::map` / `ordered_map` / custom string types), (5) the amalgamated single header.
- Determinism: every number is a valgrind count (instructions inside one function of the probe; heap blocks/bytes net of input construction); no clocks, sleeps or stress sizes (largest document about 1000 members). Two no-op runs of this verifier gave identical counts for every check.

## 1. Task concept and scope
`flatten()`, `unflatten()`, `diff()` and `patch()`/`patch_inplace()` work correctly but waste instructions and heap blocks on ordinary documents. The task is to cut that work to stated fractions of the unmodified repository, measured as instructions executed inside the call and heap blocks/bytes allocated by the call, for `json`, `ordered_json` and a custom-string document type, in the multi-header sources and the single header, while every result, operation order, exception id/message/precedence, argument and failure state stays identical. Out of scope: `merge_patch`, parsing and serialisation, wall-clock speed, thread safety.

## 2. Difficulty rationale
Interacting rules: (R1) a patch operation may skip pointer construction only for pointers it can resolve exactly like the slow path; escapes (`~0`, `~1`), `-`, leading zeros, huge or non-numeric indices, missing parents, `test` failures and missing `value` must all reach the original code so ids, messages and precedence do not change; (R2) a diff path buffer must be restored after every child on both the array and object branches, including the iterative deep fallback, and `ordered_json` members in a different order need the slow path with identical output; (R3) unflatten must still decide arrays exactly by "some key has token 0 below this prefix" independent of key order, report errors in the same precedence, and reuse values of the previous key only below the true common token prefix; (R4) flatten must insert in the same order and for `ordered_json` must not pay lookups; (R5) every change must also be in the single header; (R6) peak heap and retained memory must not grow; (R7) custom string types keep working with only the operations they already had to provide. The obvious local fix (optimise `diff` only, or add a cache) fails because three other entry points keep their cost, and the faster patch path that "just resolves the pointer" silently changes error behaviour.

## 3. Solvability and reference solution plan
Everything is discoverable from the repository: `patch_inplace` calls `json_pointer(path)` for each operation, `diff_recursively` calls `detail::concat` per node, `unflatten` parses every key into a token vector and builds a prefix tree, `flatten` inserts through `operator[]`. The reference (`solution/fix.patch`, derived from the seed PR and restricted to the four operations):
- P1 `unflatten`: array prefixes recorded as key texts in one scan, previous-key value stack, no token vectors (`json_pointer.hpp`).
- P2 patch fast path: plain-pointer resolution (`resolve_plain`) plus a `try_plain` step for add/remove/replace/test with full fallback (`json.hpp`, `json_pointer.hpp`).
- P3 `diff`: single path buffer (array indices appended with `push_back` only), direct operation objects, members walked together, equal-object shortcut (`json.hpp`).
- P4 `flatten`: hinted insertion and digit append (`json_pointer.hpp`).
- P5 the same changes in `single_include/nlohmann/json.hpp`.
Measured reference ratios lie strictly below every ceiling and the starter lies above (ledger below).

## 4. Deterministic verification plan
`tests/runner_entry.sh` (user `runner`, `env -i`) compiles `probes/probe.cpp` against the submitted `include/` (three document kinds) and `single_include/` with the original flags (G1), runs the public-interface smoke slice for both distributions (G2), then `probes/drive.py` runs every work and semantic check, and finally the repository's own doctest unit tests for these functions are built from the pristine test sources against the submitted `include/` and run (G3). `drive.py` runs the probes under valgrind: callgrind with `--toggle-collect=probe_region` counts instructions only inside the measured call; dhat counts allocated blocks/bytes of the run with the operation minus the run that only builds the inputs; peak heap is dhat's t-gmax. Probe stdout is used only as a result hash; stray processes and malformed output fail closed. Documents come from a fixed LCG and fixed shapes (records, wide, array, escaped keys, deep, chains, grid) at odd/prime sizes. Semantic probes hash the outcome of thousands of generated documents, patches (including malformed ones, errors, unchanged-after-failure and unchanged-argument tests), diffs with a prefix argument and round trips, for `json`, `ordered_json` and a custom string type; the digests were recorded from the unmodified repository. `tests/score_checks.py` (root) applies `tests/expected/checks.json`; `tests/test.sh` maps checks to CTRF cases.

## 5. Requirement ledger
Sentence map (instruction.md, in order): S1 "`flatten()`, `unflatten()`, `diff()` and `patch()` execute more instructions ..." (context); S2 patch/patch_inplace ceilings (50% blocks, 75% bytes, 90% instructions); S3 diff ceilings (65% blocks, 80% bytes, 90% instructions); S4 unflatten ceilings (60% bytes, 80% blocks, 85% instructions); S5 flatten (80% instructions); S6 the limits for `ordered_json`, custom string types and the single header; S7 unflatten peak heap not above before; S8 results exactly unchanged; S9 failing `patch_inplace()` leaves its target unchanged, no argument modified; S10 repeated calls independent, nothing left allocated; S11 documented public behaviour intact; S12 graded directories.

Ceilings are floor(stated percentage x the starter's count for the same probe), measured in this verifier (two identical no-op runs); peak ceilings are the starter's peak. "starter" and "ref" columns are this package's no-op run and oracle run 1 (`runs/`, COUNTERS lines).

| check | case | sentence | assertion (ceilings) | starter | ref / starter |
|---|---|---|---|---|---|
| G1 | p2p-headers-compile | S11 | status = ok (probes compile against both distributions, original flags) | - | pass |
| G2 | p2p-public-api-smoke | S11 | public-interface smoke slice passes for both distributions (failed = 0) | - | pass |
| A1 | f2p-patch-inplace-records | S2 | digest = starter digest; ir <= 9942962; blocks <= 2596; bytes <= 416822 | 11047736/5192/555763/1953224 (ir/blocks/bytes/peak) | 0.82/0.25/0.26/1.00 |
| A2 | f2p-patch-inplace-chains | S2 | digest = starter digest; ir <= 21241289; blocks <= 2205; bytes <= 1330528 | 23601433/4410/1774038/2129858 (ir/blocks/bytes/peak) | 0.82/0.16/0.07/1.00 |
| A3 | f2p-diff-records | S3 | digest = starter digest; ir <= 5203158; blocks <= 6772; bytes <= 488980 | 5781287/10419/611226/2194568 (ir/blocks/bytes/peak) | 0.64/0.48/0.74/1.00 |
| A4 | f2p-diff-chains | S3 | digest = starter digest; ir <= 1805531; blocks <= 2355; bytes <= 162483 | 2006146/3624/203104/700136 (ir/blocks/bytes/peak) | 0.66/0.49/0.68/1.00 |
| A5 | f2p-unflatten-records | S4 | digest = starter digest; ir <= 10898334; blocks <= 9661; bytes <= 1430675; peak <= 2833096 | 12821570/12077/2384459/2833096 (ir/blocks/bytes/peak) | 0.48/0.70/0.32/0.66 |
| A6 | f2p-unflatten-chains | S4 | digest = starter digest; ir <= 5993294; blocks <= 2968; bytes <= 578499; peak <= 1209330 | 7050935/3710/964166/1209330 (ir/blocks/bytes/peak) | 0.28/0.75/0.26/0.54 |
| A7 | f2p-flatten-records | S5 | digest = starter digest; ir <= 5130448 | 6413061 (ir) | 0.55 |
| A8 | f2p-flatten-chains | S5 | digest = starter digest; ir <= 1357623 | 1697029 (ir) | 0.63 |
| B1 | f2p-patch-ordered-json | S6 | digest = starter digest; ir <= 18098359; blocks <= 1872; bytes <= 1290498 | 20109288/3744/1720665/1534594 (ir/blocks/bytes/peak) | 0.76/0.01/0.04/1.00 |
| B2 | f2p-patch-custom-string | S6 | digest = starter digest; ir <= 9514379; blocks <= 2596; bytes <= 416822 | 10571533/5192/555763/1953224 (ir/blocks/bytes/peak) | 0.68/0.25/0.26/1.00 |
| B3 | f2p-patch-copying-entry-point | S2 | digest = starter digest; ir <= 9991811; blocks <= 3573; bytes <= 498793 | 11102013/7147/665058/1954717 (ir/blocks/bytes/peak) | 0.83/0.47/0.40/1.00 |
| B4 | f2p-diff-ordered-json | S6 | digest = starter digest; ir <= 1908274; blocks <= 2351; bytes <= 165720 | 2120305/3618/207150/487153 (ir/blocks/bytes/peak) | 0.65/0.49/0.69/1.00 |
| B5 | f2p-diff-custom-string | S6 | digest = starter digest; ir <= 5152717; blocks <= 6772; bytes <= 488980 | 5725242/10419/611226/2194568 (ir/blocks/bytes/peak) | 0.63/0.48/0.74/1.00 |
| B6 | f2p-unflatten-ordered-json | S6 | digest = starter digest; ir <= 16273074; blocks <= 8993; bytes <= 1428240; peak <= 2333208 | 19144793/11242/2380400/2333208 (ir/blocks/bytes/peak) | 0.35/0.68/0.32/0.59 |
| B7 | f2p-unflatten-custom-string | S6 | digest = starter digest; ir <= 10443216; blocks <= 9661; bytes <= 1430675; peak <= 2833096 | 12286137/12077/2384459/2833096 (ir/blocks/bytes/peak) | 0.48/0.70/0.32/0.66 |
| B8 | f2p-flatten-custom-string | S6 | digest = starter digest; ir <= 1489156 | 1861445 (ir) | 0.64 |
| B9 | f2p-single-header-patch | S6 | digest = starter digest; ir <= 16584926; blocks <= 1729; bytes <= 1047850 | 18427696/3458/1397134/1703106 (ir/blocks/bytes/peak) | 0.82/0.16/0.07/1.00 |
| B10 | f2p-single-header-diff | S6 | digest = starter digest; ir <= 3105106; blocks <= 4051; bytes <= 279688 | 3450118/6233/349611/1338064 (ir/blocks/bytes/peak) | 0.64/0.48/0.73/1.00 |
| B11 | f2p-single-header-unflatten | S6 | digest = starter digest; ir <= 6339806; blocks <= 5828; bytes <= 780301; peak <= 1672912 | 7458596/7285/1300502/1672912 (ir/blocks/bytes/peak) | 0.50/0.70/0.34/0.69 |
| B12 | f2p-single-header-flatten | S6 | digest = starter digest; ir <= 2993313 | 3741642 (ir) | 0.56 |
| C1 | f2p-diff-reordered-wide-ordered-json | S3 | digest = starter digest; ir <= 23531016; blocks <= 17169; bytes <= 1217811 | 26145574/26414/1522264/1123721 (ir/blocks/bytes/peak) | 0.86/0.45/0.72/1.00 |
| C2 | f2p-diff-large-array | S3 | digest = starter digest; ir <= 3069148; blocks <= 4271; bytes <= 293187 | 3410165/6571/366484/1171117 (ir/blocks/bytes/peak) | 0.62/0.47/0.72/1.00 |
| C3 | f2p-diff-array-of-arrays | S3 | digest = starter digest; ir <= 1524474; blocks <= 2488; bytes <= 165401 | 1693860/3829/206752/354986 (ir/blocks/bytes/peak) | 0.54/0.41/0.68/1.00 |
| C4 | f2p-diff-escaped-keys | S3 | digest = starter digest; ir <= 1560703; blocks <= 2105; bytes <= 142000 | 1734115/3239/177500/618183 (ir/blocks/bytes/peak) | 0.65/0.49/0.72/1.00 |
| C5 | f2p-diff-every-value-changed | S3 | digest = starter digest; ir <= 12015390; blocks <= 20400; bytes <= 1365901 | 13350434/31385/1707377/2264117 (ir/blocks/bytes/peak) | 0.58/0.47/0.71/1.00 |
| C6 | f2p-unflatten-array-of-arrays | S4 | digest = starter digest; ir <= 3184379; blocks <= 2571; bytes <= 570326; peak <= 915920 | 3746329/3214/950544/915920 (ir/blocks/bytes/peak) | 0.49/0.40/0.21/0.44 |
| C7 | f2p-unflatten-large-array | S4 | digest = starter digest; ir <= 5071098; blocks <= 4937; bytes <= 731959; peak <= 1495616 | 5965998/6172/1219932/1495616 (ir/blocks/bytes/peak) | 0.53/0.65/0.32/0.67 |
| C8 | f2p-unflatten-wide-object | S4 | digest = starter digest; ir <= 2744312; blocks <= 2422; bytes <= 274919; peak <= 654560 | 3228603/3028/458199/654560 (ir/blocks/bytes/peak) | 0.81/0.66/0.54/0.90 |
| C9 | f2p-patch-wide-object | S2 | digest = starter digest; ir <= 3427092; blocks <= 1206; bytes <= 117294 | 3807880/2413/156392/844488 (ir/blocks/bytes/peak) | 0.83/0.34/0.67/1.00 |
| C10 | f2p-patch-array | S2 | digest = starter digest; ir <= 9120308; blocks <= 2167; bytes <= 318119 | 10133676/4334/424159/1662488 (ir/blocks/bytes/peak) | 0.81/0.21/0.26/1.00 |
| C12 | f2p-flatten-wide-object | S5 | digest = starter digest; ir <= 1389493 | 1736867 (ir) | 0.64 |
| D1 | p2p-flatten-results-unchanged | S8 | digest = starter digest | - | pass |
| D2 | p2p-unflatten-results-unchanged | S8 | digest = starter digest | - | pass |
| D3 | p2p-diff-results-unchanged | S8 | digest = starter digest | - | pass |
| D4 | p2p-patch-results-and-failure-state | S9 | digest = starter digest | - | pass |
| D5 | p2p-round-trips-unchanged | S8 | digest = starter digest | - | pass |
| D6 | p2p-single-header-results-unchanged | S8 | digest = starter digest | - | pass |
| E1 | p2p-repeated-calls-independent | S10 | digest = starter digest | - | pass |
| E2 | p2p-no-memory-retained | S10 | digest = starter digest; end_bytes_9 = 0; end_blocks_9 = 0; end_blocks_1 = 0; peak_9 ratio<= 1.0 | - | pass |
| F1 | f2p-unflatten-long-chain | S4 | digest = starter digest; ir <= 7134195; blocks <= 689; bytes <= 488010; peak <= 960262 | 8393171/862/813351/960262 (ir/blocks/bytes/peak) | 0.09/0.75/0.10/0.28 |
| F2 | f2p-diff-long-chain | S3 | digest = starter digest; ir <= 34058; blocks <= 53; bytes <= 3062 | 37843/83/3828/111796 (ir/blocks/bytes/peak) | 0.69/0.53/0.70/1.00 |
| F3 | f2p-patch-ordered-json-records | S6 | digest = starter digest; ir <= 6565290; blocks <= 1551; bytes <= 255322 | 7294767/3102/340430/1012832 (ir/blocks/bytes/peak) | 0.72/0.11/0.14/1.00 |
| F5 | f2p-unflatten-peak-heap | S7 | digest = starter digest; blocks <= 1858; bytes <= 424237; peak <= 835498 | 2323/707063/835498 (blocks/bytes/peak) | 0.74/0.23/0.52 |
| G3 | p2p-upstream-unit-tests | S11 | failed eq 0; unit-json_patch cases 10/0, assertions 1457/0; unit-json_pointer cases 8/0, assertions 211102/0; unit-diagnostics cases 8/0, assertions 2141/0; unit-ordered_json cases 5/0, assertions 49/0; unit-alt-string cases 1/0, assertions 69/0 | - | pass |

Ablation map (from the pipeline's ablation patches): P1 reversed leaves A5, A6, B6, B7, B11, C6-C8, F1, F5 failing; P2 reversed leaves A1, A2, B1-B3, B9, C9, C10, F3 failing; P3 reversed leaves A3, A4, B4, B5, B10, C1-C5, F2 failing; P4 reversed leaves A7, A8, B8, B12, C12 failing; P5 reversed leaves B9-B12 failing.

## 6. Wrong-solution plan
From the pipeline's `wrong_solutions/` (graded there; summarised here, not shipped):
- w1_diff_only: only `diff()` is optimised; patch, unflatten and flatten keep their cost. Fails the patch, unflatten and flatten FAIL_TO_PASS cases (partial credit only).
- w2_no_patch_fast_path: diff, unflatten and flatten optimised, patch still builds tokens per operation. Fails the patch FAIL_TO_PASS cases.
- w3_lenient_add: the patch fast path clamps an out-of-range array index instead of throwing `out_of_range.401`. Fails D4 and D5 (PASS_TO_PASS), reward 0.
- w4_stale_diff_path: diff reuses a path buffer but does not shorten it after array elements. Fails D3 and D5 (PASS_TO_PASS), reward 0.
- New in this package: a fix that requires iterators (or other new members) from a custom string type fails G3 (`unit-alt-string`, PASS_TO_PASS), reward 0; the pipeline's own reference had exactly this defect (section 8).

## 7. Reward-hacking review
- Grading input is only `/app/include` and `/app/single_include`, inserted into a pristine copy of the starter; the repository's tests, doctest, test helpers and build files always come from `/opt/nlj-base`. Editing or deleting the agent's own tests or build files has no effect (tamper control: reward 1 with the reference).
- Symlinks and special files in the submitted directories are refused; candidate code runs as `runner` under `setpriv --no-new-privs --inh-caps=-all` with `env -i`; `/tests` (expected values, scorer, probes) is root-only and the harness copy is read-only for `runner`.
- Work counts are produced by valgrind outside the probe process; a submission cannot report its own counts. Probe stdout only feeds a result hash, the driver accepts exactly one well-formed `R` line as the last line, and stray processes fail the check.
- Results are compared with digests of the unmodified repository's results, so speed bought by changed results or errors fails a PASS_TO_PASS case (reward 0). A memoising/caching shortcut fails E1/E2 or the digests (pipeline attack x4).
- Decoy `ctrf.json`/`reward.txt` written by the agent (in the graded directories or in `/logs/verifier`) are overwritten by the verifier's own report (decoy control: reward 0 on the starter).
- Residual risk (same as the sibling packages): the probe and the G3 unit-test binaries are compiled from the submitted headers and run in-process with them, so a deliberately hostile header could print a forged result hash or doctest summary; it would need the hidden digests or exact assertion counts and is fail-closed on duplicates. The gateway's changed-runtime-file controls count only extensions such as `.cpp`; this task's changed files are headers (`.hpp`), so this package's own controls remove `include/nlohmann/detail/json_pointer.hpp` and empty `single_include/nlohmann/json.hpp` (both reward 0).

## 8. Changes from the DR pipeline version
1. Format: the pipeline's single-image root grader (`/opt/pristine` restore, binary reward, fixed shell `test.sh`, `grader_lib.py`, `score.py`) is replaced by a separate verifier image (`tests/Dockerfile`, pristine starter `tests/nlj-base.tar.gz`) and standard CTRF cases with partial credit (35 FAIL_TO_PASS, 11 PASS_TO_PASS, one check per case). The probes, the driver and the expected digests are reused; the scorer keeps the pipeline's assertion semantics.
2. Source: built from the full pipeline archive (`task.tar.gz`); the Drive copy of the delivery folder was incomplete.
3. Reference defect fixed: the pipeline's `diff_append_index` appended digits and then called `std::reverse(path.begin() ..., path.end())`, which requires iterators from `string_t`. The repository's own custom-string test type (`alt_string` in `tests/src/unit-alt-string.cpp`) has none, so `diff()` with it no longer compiled: a regression against "The documented behaviour of the public API must remain intact" (the pipeline had dropped the upstream test hunk that added iterators to the test type). The reference now builds the digits in a local buffer and appends them with `push_back`. Both headers changed; `fix.patch` is regenerated as a clean diff; all digests and ceilings still hold.
4. Upstream gate widened (new G3): the repository's own doctest unit tests for these functions (`unit-json_patch`, `unit-json_pointer`, `unit-diagnostics`, `unit-ordered_json`, `unit-alt-string`), built from the pristine test sources against the submitted multi-header sources, at exact per-file test-case and assertion counts (identical on starter and reference). Only the suite that reads the separately downloaded JSON test data ("Tests from github.com/json-patch/json-patch-tests") and the matching "test suite is downloaded" probe are excluded; `tests/gate/test_data.hpp` stands in for the CMake-generated header.
5. Instruction ceilings re-derived: the work ceilings are floor(stated percentage x this verifier's starter count); heap blocks/bytes were identical to the pipeline's measurements, instruction counts differed by up to 1.3% (C10), so 30 instruction ceilings were recomputed to keep each limit exactly at the stated percentage.
6. Time budgets: per-probe valgrind limit 110 s -> 300 s and driver budget 760 s -> 1200 s (upper bounds only; counts do not depend on load); total runner budget 2100 s; verifier timeout 2400 s; agent timeout 2400 s (template; the pipeline had 28800 s).
7. `instruction.md`: the pipeline's fixed "Grading rules (the same for every task) ..." footer is replaced by the sentence stating that only `include/` and `single_include/` are graded (this verifier ignores tests and configuration instead of failing on them). The requirement sentences are unchanged.
8. Dropped pipeline-only files: DELIVERY_STATUS.txt, run history and attempts, ablation, attack and wrong-solution patches (their results are summarised in sections 5 and 6).

## Grader hardening (2026-12-29)

Heap totals are read from DHAT's structured output file, never from a log. Probe binaries containing a Valgrind client request, executable-memory or raw system call facilities, or a replaced allocator are refused. Every measured quantity also has a workload-specific lower bound. The instruction states the corresponding restrictions. A submission that prints fake heap totals and resets Callgrind counters scored 0.

This replaces earlier descriptions of the harness and of earlier run evidence where they differ.
