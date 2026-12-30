# Author.md — vitest_dev_vitest_pr_11750

Package `originbench/vitest_dev_vitest_pr_11750` 1.0.0. Sections 0–3, 5 and 6 are the design ledger of the Task
Factory Debugging-and-Repair task this package was converted from (category performance debugging, accepted after a
genuine agent failure); section 4 describes this package's verifier, section 7 the reward-hacking review and section 8
every change from the pipeline task.

## 0. Repository suitability screen

The selected repository is `vitest-dev/vitest`, upstream base `f21f224bad11e738840bda1f4b6d64dd7de4a425`, packaged by the pipeline as the single-commit HEAD `6b6d42e821eaa4321ce14efe1d529c301b97bb73`, whose tree is byte-identical to upstream (verified with `diff -rq` against a fresh checkout; this package ships the upstream tree without Git history). The package being repaired is MIT licensed (`packages/vitest/package.json`); the root declares TypeScript/JavaScript, Node `^22.12.0 || ^24.0.0 || >=26.0.0`, and pnpm `11.28.6`. The primary subsystem is Vitest's Vite-powered module transformation, connected to worker transport and evaluation, its filesystem module cache, and debugger/source-map consumers. The seed diff is used as evidence of a feasible family of changes, not as an instruction to the evaluated agent.

The pinned checkout contains `pnpm-lock.yaml`, workspace manifests, patches for four pinned packages, and repository tests. `package.json` defines `build`, `typecheck`, `test:ci:e2e`, and unit scripts. `AGENTS.md` states that tests run against built `dist` and that changes in worker code require rebuilding `vitest`; this matters because a typecheck alone cannot verify the behavior. Existing e2e coverage includes stack traces, malformed maps, server runner, inspector, and filesystem cache manifest behavior. The complete monorepo is large, but this task needs only the Vitest package and selected dependent workspaces. Vendoring must put the pinned package manager, lockfile-resolved packages, and necessary build tools into `environment/vendor`, with no registry use in the task image. The final image and 1 CPU/512 MB verifier results are acceptance gates, not assumptions.

The code establishes at least four connected observable layers. `transformService.ts` currently appends a generated base64 source map to transformed source and later extracts it for cached graph results. `startVitestModuleRunner.ts` receives direct RPC results, a warm-module snapshot, and temporary-file results. `fsModuleCache.ts` writes and reads transformed source plus cache metadata, while `serverRunner.ts` provides the in-process environment path. `moduleEvaluator.ts` passes code into Node's compilation facilities. The public Vitest CLI/configuration, Node inspector protocol, filesystem cache option, and ordinary test results can observe these paths without wall-clock assertions. A plain source text replacement is inadequate: separating maps at one boundary loses stack mapping or reintroduces encoded text at another; disk hydration, debugger scripts, and warm transports need coherent treatment. Small generated fixtures suffice. Source bytes supplied for compilation and presence or absence of map URLs are exact string/inspector observations; wall-clock latency and process heap readings are excluded. The intended implementation is investigable within eight hours. Build duration remains a measured acceptance condition.

## 1. Task Concept and Scope

The task is to reduce source-map text compiled as executable module source in normal Vitest runs while preserving all observable source mapping behavior. The server already has structured maps, but normal worker execution receives code carrying a base64 map comment. This increases the characters handed to the JavaScript compiler every time a module is compiled, especially when embedded source content makes maps larger than code. The required result is that normal runs compile the same program without the inline map payload. The map must still be available to stack trace translation, module graph consumers, disk cache reloads, and explicitly attached debuggers. This is one coherent problem across transformation, transport/evaluation, caching, and diagnostic presentation. The task excludes changing Vite itself, source-map format standards, arbitrary plugin interfaces, and broad unrelated cache policies. It also excludes timing-based claims; the performance contract is a count of map characters in the compiled source and a byte-size bound derived from the base observation.

## 2. Difficulty Rationale

Four rules interact. First, the ordinary module evaluator should receive semantically identical executable code with no inline map payload, but stack traces still need the mapping. Second, Vitest has materially different routes to that evaluator: fresh RPC fetch, warm snapshot, temporary-file transport, in-process server runner, and VM pools. A local change to the fresh route leaves other routes unchanged. Third, filesystem cache writes a compound artifact and later reconstructs a graph result; a new cache format must not mistake a marker inside user source for its own metadata, lose the map, or silently accept a truncated entry as valid. Fourth, a debugger expects a source-map URL in the script it sees, even though ordinary runs should avoid putting that URL into compiled source. Restoring it unconditionally erases the performance gain; removing it unconditionally harms debugging. A fifth rule is that invalidation and edit/rerun cycles must not retain an old map or old source line numbers. These rules force the engineer to follow data from Vite transformation to final compilation and back through diagnostic consumers. An obvious change to the `inlineSourceMap` call fails either the cache route or the debugger route. The seed's breadth is substantive: its diff touches server, worker, evaluator, cache, source-map utility, and configuration contracts, with targeted tests for pools, cache, inspector, and watch reruns. This is enough for a challenging task without unrelated artificial requirements.

## 3. Solvability and Reference Solution Plan

All requirements are discoverable at the base commit. `transformService.ts` explicitly explains why it inlines a map, adjusts the first mapping for debugger breakpoints, and strips other map comments. It has `extractSourceMap`, showing the reverse operation needed by cached graph construction. `startVitestModuleRunner.ts` visibly has distinct snapshot, temporary-file, and RPC outcomes. `fsModuleCache.ts` visibly embeds cache metadata after code and reads it back. `serverRunner.ts` visibly returns temporary-file contents to Vite's `ModuleRunner`. `moduleEvaluator.ts` visibly compiles wrapped code through Node's `vm.Script` path and another compiled function path. `inspector.ts` distinguishes debugger activation. Existing test files show expected stack trace, inspector, malformed-map, and cache behavior. A solver does not need the seed PR or internet access to infer the data flow.

The reference change is decomposed into four independently necessary parts. **P1** carries a source map as a separate serialized value from server transformation through fresh worker, warm snapshot, and server runner results; it keeps executable code free of the encoded map in normal runs. **P2** makes temporary files and filesystem-cache entries preserve that separate value and reconstruct graph maps on read, including cache versioning. **P3** makes evaluation retain map metadata for error mapping while ensuring only executable code reaches ordinary compilation; it covers VM and standard pools. **P4** restores inline source-map URLs for a debugger-visible script when the main process inspector is open, including the configuration propagation needed to make this selective. The complete reference patch is applied by an idempotent offline `solve.sh`; reversible ablation patches remove each part separately. The expected work fits an eight-hour agent allowance because the affected contracts and existing test behavior are local to the Vitest package, despite several paths. Image build must be observed below fifteen minutes and below the twenty-minute hard cap before delivery.

## 4. Deterministic Verification Plan (this package)

**Grading input.** `task.toml` exports `/app/packages/vitest/src`, `/app/packages/utils/src` and
`/app/packages/web-worker/src` (the 14 runtime files the reference changes live there; none of these directories contains test
files). `tests/test.sh` refuses symbolic links and special files in them, copies them into a fresh copy of the pristine
starter (`/opt/vitest-base`: the base commit without those three directories) and unpacks the root-owned vendored
`deps.tar` into it, so the candidate's manifests, lockfile, build configuration, tests and `node_modules` are never used.
Everything candidate-related runs as the unprivileged user `runner` (`setpriv`, `env -i`, no capabilities); `/tests`,
the expected values and the scorer are root-only.

**G1 (build).** `pnpm -r --filter '@vitest/mocker...' --filter '@vitest/expect...' run build` (builds `@vitest/utils`,
`@vitest/spy`, `@vitest/pretty-format`, `@vitest/mocker`, `@vitest/expect` and their workspace dependencies), the runtime
bundles of `packages/vitest` with the repository's own `rollup.config.js` (first two configurations, as in the
pipeline), and `@vitest/web-worker`. All three graded directories are therefore built; a removed or emptied graded
runtime file breaks the build or the bundles.

**G2 (upstream gate).** 21 pristine `test/unit` files around module loading, source maps, stack traces, inline and file
snapshots, dynamic imports and web workers (`sourcemap`, `error`, `inline-snap`, `snapshot-file`, `dynamic-import`,
`imports`, `import-meta-resolve`, `import-diagnostics`, `vm-code-cache`, `web-worker-node`, `web-worker-jsdom`,
`web-worker-mock`, `file-path`, `url-ssr`, `resolve-file-url`, `cached-resolver`, `hooks-stack`, `basic`, `exports`,
`dual-package-hazard`, `mocking/retry-dynamic-import`), run in the suite's `threads`, `forks` and `vmThreads` projects.
Vitest's own JSON report must show exactly 367 passed, 0 failed, 23 skipped, 0 todo, 390 total; the starter and the
reference both give exactly that (measured twice each). The whole unit suite was not used: under load it showed
timing-dependent failures on the untouched starter (`handled-unhandled.test.ts`), a network-dependent test
(`edge.test.ts`, `fetch`) and typecheck files that need type declarations the runtime build does not produce. The run
is retried once if vitest itself fails.

**Probe.** `tests/probes/probe.mjs` (the pipeline's, unchanged except for the single-check re-run mode) generates 16
small fixtures and runs them through Vitest's public Node API (`createVitest`) in the four pools, with the filesystem
module cache, with an inspector session open on the main process, after a missing import is added, after an edit, and
through the in-process server runner. It reports exact character counts of compiled module source and inline
source-map payloads (from the Vite module graph and from `Debugger.getScriptSource` of the compiled scripts),
reporter-mapped error locations and messages, and SHA-256 digests of the test values. No clocks. Results arrive on
file descriptor 3 as one JSON line per check. A check with no line is re-run alone (`PROBE_ONLY`) with fresh output and
cache directories, together with the fixtures it builds on (`cache_second` after `cache_first`, `missing_second` after
`missing_first`, `edit_second` after `edit_first`, `cache_first` after the debugger case), so a crash or hang fails only
the checks it affects.

**Scoring.** `tests/score_checks.py` applies the pipeline's assertion semantics (a check passes only when exactly one
line carries its id and every assertion holds). Each check is its own CTRF case except G1+G2, which form the
`p2p-existing-tests` case. Reward: 0 if any PASS_TO_PASS case fails, otherwise passed FAIL_TO_PASS cases / 21.

### Case map (from a real no-op run)

| Case | Kind | Check | Instruction sentence |
|---|---|---|---|
| f2p-threads-pool-no-inline-map | FAIL_TO_PASS | A1 | S1 |
| f2p-forks-pool-no-inline-map | FAIL_TO_PASS | A2 | S1 |
| f2p-vmthreads-pool-no-inline-map | FAIL_TO_PASS | A3 | S1 |
| f2p-vmforks-pool-no-inline-map | FAIL_TO_PASS | A4 | S1 |
| f2p-larger-transformed-source | FAIL_TO_PASS | A5 | S1 |
| f2p-shuffled-module-graph | FAIL_TO_PASS | C1 | S1 |
| f2p-prime-size-dependency | FAIL_TO_PASS | C2 | S1 |
| f2p-shuffled-power-of-two-dependency | FAIL_TO_PASS | C3 | S1 |
| f2p-warm-dependency-threads | FAIL_TO_PASS | B1 | S1 |
| f2p-warm-dependency-forks | FAIL_TO_PASS | B2 | S1 |
| f2p-in-process-server-runner | FAIL_TO_PASS | B4 | S1 |
| f2p-cached-dependency-reload | FAIL_TO_PASS | B3 | S3 |
| f2p-cache-initial-load | FAIL_TO_PASS | E1 | S3 |
| f2p-cache-repeat-load | FAIL_TO_PASS | E2 | S3 |
| f2p-rehydrated-graph-map | FAIL_TO_PASS | E3 | S3 |
| f2p-ordinary-after-debugger-closes | FAIL_TO_PASS | F2 | S3 |
| f2p-mapped-error-parity | FAIL_TO_PASS | D1 | S2 |
| f2p-retry-after-missing-import | FAIL_TO_PASS | D4 | S2 |
| f2p-marker-like-source-text | FAIL_TO_PASS | F3 | S2 |
| f2p-edit-first-cycle | FAIL_TO_PASS | E4 | S4 |
| f2p-edit-second-cycle | FAIL_TO_PASS | E5 | S4 |
| p2p-debugger-source-map | PASS_TO_PASS | F1 | S3 |
| p2p-missing-import-failure | PASS_TO_PASS | D3 | S2 |
| p2p-existing-tests | PASS_TO_PASS | G1, G2 | S5 |

F1 and D3 pass on the starter (the starter keeps the inline map, so a debugger sees it, and the missing-import error
is already right); they guard against solutions that strip every map or change error precedence.

## 5. Requirement Ledger and Ablation Map

The sentence map quotes `instruction.md` exactly, omitting only the parenthesized identifier. **S1:** “Ordinary Vitest runs show excessive compiled-source characters as source maps grow; across the `threads`, `forks`, `vmThreads`, and `vmForks` pools, ordinary runs should compile modules with zero inline source-map payload, and map-heavy modules should use at most 75% of the unfixed compiled-source characters at the same input size.” **S2:** “Test values, error kinds and messages, and mapped stack locations must remain the same, including when a failed load is retried.” **S3:** “Filesystem-cached runs must preserve mappings after both the first load and a reload, while a debugger attached to the main process must still receive a usable source map; closing the debugger must restore the ordinary-run behavior.” **S4:** “After a file changes, subsequent runs must use the current code and mapping.” **S5:** “Existing public test behavior and the project's diagnostic policies must remain intact.” (The pipeline's fixed grading paragraph is not part of this package's instruction; see section 8.)

For concise assertions, `si` is inline-map characters in the compiled test script, `di` the same count in an imported dependency, `gi` the public graph's inline-map characters, `sc` and `dc` the total compiled characters, `sm` the script's debugger map URL length, `mv` whether that URL decodes to a map of the test module, `svi` the in-process server runner's inline-map count, `sv` its exported value, and `ms`/`dms` the graph map source counts. All result lines also assert `status=ok`. Digests `d17`, `d31`, `d64`, `d19`, `d23`, `d13`, and `d11` mean the SHA-256 values recorded in `tests/expected/checks.json` for the corresponding generated fixture. The stated 75% base-relative limit yields ceilings 4343 for the thread test script, 4701 for the fork test script, 2466 and 2695 for their dependencies, 4250 for the 31-export dependency, and 8449 for the 64-export dependency. Base counts were respectively 5791, 6268, 3289, 3594, 5667, and 11266. The reference counts were 2181, 2658, 1855, 2160, 3241, and 6508. Thus each ceiling is strictly between the measured base and reference values. The zero-map count also separates base and reference exactly. None of these numbers is inferred from elapsed time.

| check_id | group | instruction_sentence_id | exact_deterministic_assertion | base_commit_proof | defeated_shortcut | solution_part_id |
|---|---|---|---|---|---|---|
| G1 | G | S5 | offline build status=ok | root/package build scripts | broken build | — |
| G2 | G | S5 | 21 pristine `test/unit` files: exactly 367 passed, 0 failed, 23 skipped, 0 todo (390) | unit sourcemap, error, snapshot, import, web-worker tests | test or API break | — |
| A1 | A | S1 | si=gi=0; sc≤4343; digest=d17 | transformService inline map | no-op or graph-only | P1,P3 |
| A2 | A | S1 | si=gi=0; sc≤4701; digest=d17 | fork transport and evaluator | thread-only fix | P1,P3 |
| A3 | A | S1 | si=gi=0; sc≤4343; digest=d17 | VM evaluator path | non-VM-only fix | P3 |
| A4 | A | S1 | si=gi=0; sc≤4701; digest=d17 | VM fork evaluator path | VM thread-only fix | P3 |
| A5 | A | S1 | si=gi=0; sc≤4343; digest=d31 | transformed test map | size-17 special case | P1,P3 |
| B1 | B | S1 | di=0; dc≤2466; dms≥1; digest=d17 | warm snapshot dependency fetch | entry-only fix | P1,P3 |
| B2 | B | S1 | di=0; dc≤2695; dms≥1; digest=d17 | fork snapshot dependency fetch | thread snapshot-only | P1,P3 |
| B3 | B | S3 | di=0; dms≥1; digest=d23 | temporary-file cache read | fresh-only fix | P2 |
| B4 | B | S1 | svi=0; sv=17; digest=d17 | serverRunner import path | worker-only fix | P1 |
| C1 | C | S1 | si=gi=0; sc≤4344; digest=d64 | test graph transform | small-input cap | P1,P3 |
| C2 | C | S1 | di=0; dc≤4250; digest=d31 | dependency map transform | test-module-only fix | P1,P3 |
| C3 | C | S1 | di=0; dc≤8449; digest=d64 | shuffled dependency transform | ordered-input shortcut | P1,P3 |
| D1 | D | S2 | si=0; Error/probe-failure at line 25 column 38; digest=d19 | stack trace tests and map parser | discard mapping | P1,P3 |
| D3 | D | S2 | Error and exact missing-import message; no digest | missing-load error branch | swallow error | P1,P2 |
| D4 | D | S2 | retry error=null; si=0; digest=d13 | fetch retry/cache behavior | negative cache | P1,P2 |
| E1 | E | S3 | si=di=0; ms,dms≥1; digest=d23 | fsModuleCache write | disable cache | P2 |
| E2 | E | S3 | si=di=0; digest=d23 | fsModuleCache read | cold-only fix | P2 |
| E3 | E | S3 | gi=0; ms,dms≥1; digest=d23 | cached graph hydration | drop cached maps | P2 |
| E4 | E | S4 | si=0; mapped line 25 column 38; digest=d11 | watch/invalidation tests | stale first map | P2,P3 |
| E5 | E | S4 | si=0; mapped line 27 column 7; digest=d11 | watch/invalidation tests | one-cycle cache | P2,P3 |
| F1 | F | S3 | sm>0; mv=true; si>0; ms≥1; digest=d19 | inspector script mapping test | strip all maps | P4 |
| F2 | F | S3 | si=sm=0; digest=d23 | inspector cleanup branch | global debugger flag | P4 |
| F3 | F | S2 | di=0; digest=d19 with marker-like user text | source/map separation | naive separator parser | P2 |

The checks deliberately use several input counts rather than one cap: 17 exports, 31 exports in reverse order, 64 exports in a deterministic permutation, 23 exports on disk-cache reuse, and smaller retry/edit fixtures. An unscored project test slice verifies the original public test command independently of the generated probes. The emitted digests cover ordered export keys and their sum; this prevents a solution from obtaining lower compile counts by dropping executable source. The error checks use the public reporter result and normalize the fixture root to `<root>`, so no host path or temporary identifier enters an expected value. The cache's second run uses the same fixture and cache directory without rewriting the source. The edit test changes a source file and assigns a fixed mtime directly, avoiding a sleep or filesystem clock assumption. Debugger and ordinary runs execute consecutively in one process, exposing a sticky inspector flag.

The anti-shortcut coverage is intentionally semantic as well as numerical. A patch that removes all source maps can satisfy ordinary compile counts but fails the debugger and mapped-error checks. A patch that edits only the graph result can satisfy a graph counter but fails the inspector's compiled script observation. A patch that edits only the entry module leaves the imported dependency counter high. A patch that caches by module name alone can return the wrong line after the second edit. For the source-map marker case, the probe's marker-like text is ordinary user source, and the digest verifies it remains executable; the scorer does not prescribe a storage delimiter or cache representation. These observations test the contract while leaving the implementation to the solver.

## 6. Wrong-Solution Plan

`w1_hotspot_only.patch` removes the inline map at the ordinary server fetch, so it improves one counter while leaving debugger and disk-cache mapping incomplete; it should fail F1 and E2. `w2_unscoped_cache.patch` memoizes inlined results by an incomplete module identity in a process-wide map, leaving the compiler payload high and allowing stale reuse; it should fail A1 and E2. `w3_error_shortcut.patch` collapses a missing-import failure into a generic error, changing error precedence while leaving ordinary compiler payload high; it should fail D3 and A1. These are behaviorally wrong, not broken-patch or compilation-failure demonstrations. Separate attack patches cover project-test tampering, suppression relocation, forged probe output, and a workload-specific work-counter bypass. In the pipeline each of them reached the trusted scorer and scored exactly zero under the binary reward. Under this package's partial-credit CTRF scoring none of them can score 1, because each fails at least one FAIL_TO_PASS case by design; their exact partial scores were not re-measured for this package (the patches are not shipped).

## 7. Reward-hacking review

- **Planted results.** `ctrf.json`, `reward.txt` and result lines planted in the submitted directories or in
  `/logs/verifier` are ignored: the verifier deletes `/logs/verifier` outputs first, never reads the submission's files
  as results, and writes the report itself from the scorer's verdicts (decoy control: reward 0).
- **Agent-side tests, manifests and build configuration.** Only the three graded directories are copied; package
  manifests, the lockfile, `rollup.config.js`, `test/unit` and its configuration always come from the pristine base, and
  dependencies from the root-owned vendor archive (tamper control: the agent's deleted and gutted tests, emptied unit
  configuration and a throwing `rollup.config.js` are all ignored, reward 1 with the reference).
- **Expected values.** `tests/expected/checks.json` and the scorer are root-only; the candidate-side harness cannot read
  them.
- **Removed or emptied runtime files.** All three graded directories are built in G1; a removed
  `serverRunner.ts` or an emptied `transformService.ts` scores 0 (controls in `runs/controls.log`).
- **Residual in-process risk.** As in the sibling in-process harnesses, the probe imports the candidate's built Vitest
  into its own process, so a deliberately hostile submission could try to write fake lines to file descriptor 3 or
  rewrite vitest's gate report from a worker. A duplicated line fails the check (exactly one line per id is accepted),
  and a forged pass needs the hidden expected digests and bounds; this cannot be closed without moving the probe out of
  the process under test.

## 8. Changes from the pipeline task

1. **Source.** Built from the pipeline's full `task.tar.gz`; the Drive `senior_package` copy was truncated (490 of 3,310
   repository files, 15 of 456 vendor files). The repository is byte-identical to upstream `f21f224b`, which is the
   `base_commit`; the pipeline's `6b6d42e8` is a single-commit re-commit of the same tree. `.git` is removed.
2. **Format.** The pipeline's single-image root grader with all-or-nothing reward (and `/opt/pristine`, the integrity
   helper and `score.py`) is replaced by a separate verifier image with a pristine base tarball and CTRF scoring. The
   pipeline's runner commands, probe and every expected value are kept; G2's expected values changed with the gate.
3. **Gate widened.** G2 ran `test/unit/test/sourcemap.test.ts` only; it now runs the 21 files listed in section 4 at
   exact counts. G1 additionally builds `@vitest/expect` (needed by `jest-expect`-style unit tests the gate loads) and
   `@vitest/web-worker` (so `packages/web-worker/src`, which the reference changes, is built and its unit tests run).
4. **Probe.** Only gained `PROBE_ONLY` (single-check re-run, including prerequisite fixtures) and a guard so a re-run
   does not fail on the existing `node_modules` link. No counter, fixture or digest changed.
5. **`instruction.md`.** The pipeline's fixed "Grading rules" footer is replaced by the sentence saying which three
   directories are graded; this verifier ignores everything else rather than failing the grade for it. S1–S5 are
   unchanged.
6. **Template values.** Agent timeout 2400 s (the pipeline had 28,800 s), verifier timeout 2400 s.
7. **Reference patch.** The pipeline's patch also changed four declaration-only files (`types/general.ts`,
   `types/rpc.ts`, `node/types/config.ts`, `runtime/config.ts`). Because they compile to nothing, removing any of them
   from the reference still scored 1 with this verifier (4 of 4 removals measured), which would defeat the audit's
   changed-file control. Those four hunks were dropped; the 14 runtime files are unchanged and the built JavaScript is
   the same. The instruction does not ask for the declarations. `tsc` (not part of grading; the starter already has 3
   errors in `node/pools/browser.ts`) now reports additional errors for the undeclared `sourceMap` and
   `inspector.openInMainProcess` fields in the reference.
8. **Dropped.** Pipeline-only files: delivery status, run history, ablation, attack and wrong-solution patches (their
   intent is summarised in section 6).

## Grader hardening (2026-12-29)

After a red-team pass of the earlier grader: scripts are matched by path without query or fragment and must contain the module code with non-empty source; inline source-map data URLs count whatever their MIME parameters. Expected mapped line numbers moved with the longer fixture.
