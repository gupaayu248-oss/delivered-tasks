# Author.md: colinhacks_zod_pr_6316 (performance debugging)

Author: Ayush Gupta (Task Factory). Package revision 1.0.0, converted on 2026-12-26 from the Debugging-and-Repair (DR) pipeline task of the same name (accepted 2026-12-20 after a genuine agent failure). The probe checks, their expected values, the reference patch and the vendored toolchain are the DR task's; this file adapts the DR ledger to the separate-verifier CTRF packaging.

## Sentence map
`instruction.md` paragraphs S1..S7 (S1 = intro plus the first requirement sentence). The last paragraph (only the runtime files under `packages/zod/src/` are graded) describes the grading input and is not a requirement.

| Id | Paragraph (start) |
|---|---|
| S1 | "Failed validations in the v4 API are much more expensive than they need to be ... Building the error for a failed parse must not render the error's message text or read any data of its issues. This holds for every way an error is produced: synchronous, asynchronous, throwing and non-throwing parsing, the encode and decode variants, top-level functions and schema methods, `zod/mini`, and errors constructed directly from a list of issues." |
| S2 | "The message must be produced only when the message or the error's string form is read, and then at most once for a given set of issues, however often it is read. Using an error's issues, name, helper methods or the error utility functions must never produce it." |
| S3 | "After issues have been added to an existing error, producing its message must cost work that grows no faster than 1.5 times the growth in the number of issues the error holds." |
| S4 | "A newly created error must carry no more than five own properties (enumerable or not). Every helper it offers today (...) must keep working, including when detached from the error and on instances of subclasses." |
| S5 | "Initializing a foreign object, a built-in `Error` or an instance of an unrelated class as an error must not change any other object, including shared built-in prototypes and other instances of that class." |
| S6 | "Dropped errors and their issue lists must be collectable; nothing may keep the most recently created error alive." |
| S7 | "Everything callers can observe about errors today must stay the same: message text, string form, enumerable keys and JSON form, assigned messages, helper results, issue order, and class relationships (`instanceof`)." |

## 1. Task concept and scope
A failed parse in zod v4 constructs a `ZodError`. At the base commit that construction pretty-prints every issue to JSON for `message` up front, defines a closure-bearing `toString` and five more helper properties as own properties of every instance, and `addIssue` / `addIssues` re-render the whole message after every single addition. A caller that only checks `success` (or catches and discards) pays for all of it. The task is to make error construction cheap without changing anything callers can observe: the message must be produced on first read and cached, helper methods must stop being per-instance own properties, adding issues must stop re-rendering, and none of this may leak onto objects zod does not own.

Affected subsystems: the core error initializer (`core/errors.ts`), the classic helper installer (`classic/errors.ts`), the `$constructor` machinery that creates instances and prototypes (`core/core.ts`), and every parsing entry point that ends in an error (`core/parse.ts`, `classic/parse.ts`, schema methods, `zod/mini`). Out of scope: the `__proto__` hardening and record changes of the seed PR, v3 `ZodError`, locales, JSON-schema code, error maps, `Error.captureStackTrace` behaviour, direct mutation of `err.issues` before the first message read, and `util.inspect` rendering of plain (non-`Error`) `ZodError` objects.

## 2. Difficulty rationale
Interacting rules:
1. **Lazy message x assignment x invalidation.** A cached lazy message must be enumerable (JSON and `Object.keys` unchanged), overridable by assignment, and dropped (not recomputed eagerly) by `addIssue(s)`. The upstream PR keeps the eager re-render in `addIssue`; a solver copying it passes the construction checks and fails S3.
2. **Masked second bottleneck.** After the loud hot spot (message rendering) is gone, the own-property setup (eight closures and descriptors) and the quadratic `addIssue` loop remain; each needs its own fix and its own check.
3. **Helpers must stay detached-safe and per-instance.** Moving helpers to a shared prototype breaks `const { format } = err`; caching the closure on the prototype breaks instance isolation.
4. **Ownership.** `init` accepts any object. Installing getters on whatever prototype the target has rewrites `Object.prototype.toString` for every plain object or `Error.prototype.toString`.
5. **Every entry point.** Real (Error-backed) and plain error classes, sync/async/throwing/encode/decode, schema methods, `zod/mini` and direct construction reach the initializers through different classes.
6. **Retention.** Sharing property descriptors across instances (a plausible allocation shortcut) pins the most recent error's issues.

The obvious local fix (lazy `message` only) passes S1 and S2 but fails S3, S4 (11 own properties) and E2; the second obvious fix (helpers on `Object.getPrototypeOf(inst)`) passes everything except S5.

## 3. Reference solution (`solution/fix.patch`, 3 files)
- **P1** `core/errors.ts`: `message` is a shared enumerable accessor; the first read renders `JSON.stringify(def, replacer, 2)` once and caches it; the setter stores an override.
- **P2** `core/errors.ts`: `toString` is a lazy getter on prototypes zod owns that caches a per-instance closure; foreign objects get the old eager own property.
- **P3** `classic/errors.ts`: `format`, `flatten`, `addIssue`, `addIssues` lazy getters (per-instance cached closures) and an `isEmpty` getter on owned prototypes; foreign objects keep eager own properties.
- **P4** `classic/errors.ts`: `addIssue(s)` push and drop the cached rendering instead of re-rendering.
- **P5** `core/core.ts`: `$constructor` marks the prototypes it creates (and the hidden `Definition.prototype` when `Parent` is set) with `Symbol.for("zod.ownedProto")`; initializers look up the nearest marked prototype.

`solution/solve.sh` applies the patch with `git apply` and does nothing if it is already applied (`git apply --check -R`).

## 4. Verification
`tests/test.sh` (root, separate verifier image) copies the pristine starter from `/opt/zod-base` into `mktemp -d /var/tmp/grade-XXXXXX`, inserts only the runtime files of the submitted `packages/zod/src` (files under `tests/` folders and `*.test.ts` are ignored), makes `/tests` root-only and runs `tests/runner_entry.sh` as the unprivileged user `runner` (`setpriv --no-new-privs`, `env -i`). The harness:
- runs `tests/probes/probe.mts` with `node --expose-gc --import tsx` (vendored, root-owned toolchain). Before importing candidate code the probe wraps `JSON.stringify` (calls with a function replacer = renderings) and captures `Proxy`, `Reflect`, `fs.writeSync`; issue payloads are counting `Proxy` objects, so rendering through any serializer is still seen. One JSON line per check is written with the captured `writeSync`. Any check without a line after the main run is re-run alone (`PROBE_ONLY=<id>`, 60 s);
- runs the upstream gate G2: vitest over every test file of `packages/zod/src` except three that import unvendored packages (`datetime`, `file`, `to-json-schema`); exactly 1863 passed, 0 failed, 0 skipped, no failed suite.

`tests/score_checks.py` (root) requires exactly one line per check (missing or duplicated = failed) and every assertion of `tests/expected/checks.json`. Counters are exact integers; scaling checks compare payload reads at two sizes (61/509 and 13/101 issues; 256 pre-existing for C3) against 1.5 x the ratio of issues held; digests are SHA-256 of semantic values (message texts, key lists, helper outputs) computed from the base and identical on base and fix. No clocks or sleeps (the only waits are `setTimeout` turns before `gc()`).

## 5. Requirement ledger
`check | case | kind | S | assertion | starter value | parts`. Starter values are from the real no-op run in `runs/nop/run_1`.

| check | case | kind | S | assertion | starter | parts |
|---|---|---|---|---|---|---|
| A1 | safeparse-construction | F2P | S1 | classic safeParse sizes 1/7/61/509: renders 0, touches 0, message digest = base | 4 / 1156 | P1 |
| A2 | fresh-error-own-properties | F2P | S4 | own_max <= 5, helpers visible via `in`, `Object.keys` digest | 11 | P2 P3 P5 |
| A3 | throwing-parse-construction | F2P | S1 | `parse()` throw: renders 0, touches 0, own <= 5, stack header carries the message | 4 / 1156 / 11 | P1 P2 P3 |
| A4 | message-rendered-once | F2P | S2 | repeated reads, `String`, template, `toString`, `JSON.stringify(err)`: exactly 4 renders, 1156 touches | 0 / 0 | P1 |
| B1 | async-parse-construction | F2P | S1 | `safeParseAsync` / `parseAsync` sizes 3/37/211: 0/0, own <= 5 | 6 / 3012 / 11 | P1 P2 P3 |
| B2 | mini-construction | F2P | S1 | `zod/mini` `safeParse` / `parse`: 0/0, own <= 5 | 6 / 3012 / 6 | P1 P2 |
| B3 | direct-construction | F2P | S1 | `new ZodError / ZodRealError / $ZodError / $ZodRealError` sizes 2/29/257 | 12 / 6912 / 11 | P1 P2 P3 |
| B4 | encode-decode-construction | F2P | S1 | 8 encode/decode entry points (sync, async, safe) | 16 / 1344 / 11 | P1 P2 P3 |
| B5 | schema-method-construction | F2P | S1 | schema methods `parse`, `safeParse`, async, `decode`, `safeEncode` | 12 / 828 / 11 | P1 P2 P3 |
| F2 | object-schema-construction | F2P | S1 | object schemas of 2/3/5/127/1021 keys: 0/0, own <= 5 | 5 / 6948 / 11 | P1 |
| C1 | add-issue-one-at-a-time | F2P | S3 | one `addIssue` at a time, then read: touches ratio <= 1.5 x issue ratio (12.6, 11.7) | 68.6 / 56.6 | P1 P4 |
| C2 | add-issues-in-batches | F2P | S3 | `addIssues` in chunks of 5 on an error with 3 issues (12.0, 9.8) | 54.2 / 32.8 | P1 P4 |
| C3 | add-issue-after-read | F2P | S3 | message read first, then additions, 256 pre-existing issues (3.7, 2.0) | 14.9 / 9.1 | P1 P4 |
| D1 | helpers-never-render | F2P | S2 | issues/name/isEmpty/format/flatten/utilities/addIssue(s): renders 0, touches 0; results digest | 2 / 96 | P1 P4 |
| E2 | minimal-renders-across-cycles | F2P | S2 | three identical cycles: total renders <= 9 and equal per round | 18 | P1 P4 |
| G1 | sources-load | P2P | S1 | candidate sources load and the public entry points exist | loaded 1 | - |
| A5 | message-text-unchanged | P2P | S7 | 8 messages over a 15-field schema corpus digest = base | same | P1 |
| A6 | error-shape-unchanged | P2P | S7 | keys, JSON, spread, name, instanceof, string form for 7 error classes digest = base | same | P1 P2 P3 |
| D2 | foreign-objects-untouched | P2P | S5 | init on `{}`, `Error`, `class Foo extends Error`, null-prototype object: shared prototypes and siblings unchanged, helpers work on the object | 0 changed | P5 |
| D3 | detached-helpers | P2P | S7 | detached helpers, stable identity, live issue list, message after additions | same | P3 P4 |
| D4 | assigned-message | P2P | S7 | assigned message wins and is never re-rendered, string form follows | same | P1 |
| D5 | subclass-helpers | P2P | S4 | `class MyErr extends ZodError`: helpers, keys, additions, siblings | same | P3 P5 |
| E1 | instances-independent | P2P | S7 | six errors, interleaved reads and early-captured detached `format`, compared with an independent `JSON.stringify` | 0 mismatches | P1 P3 |
| E3 | errors-collectable | P2P | S6 | 12 WeakRefs (errors and issue arrays) dead after `gc()` | alive 0 | P1 P2 P3 |
| F1 | generated-corpus-unchanged | P2P | S7 | 50 generated messages (unicode, `__proto__`, bigint, late additions) digest = base | same | P1 P4 |
| F3 | same-length-errors-independent | P2P | S7 | same-length different-content errors and repeated parses independent | same | P1 P4 |
| G2 | upstream-regressions | P2P | S7 | 1863 upstream tests pass exactly (165 test files) | 1863 passed | - |

The PASS_TO_PASS probe checks guard behaviour the starter already has and that the obvious fixes break: D2 catches helpers installed on foreign prototypes, E3 catches shared descriptors that pin the last error, D3/D4/E1/F1/F3 catch shared or stale caches, A5/A6 catch any observable change.

## 6. Wrong-solution plan (measured at reward 0 in the DR pipeline with the same checks)
- `w1_lazy_message_only`: lazy message, eager helpers, eager `addIssue`: fails A2, A3, B1-B5, C1-C3, D1, E2, F2.
- `w2_helpers_on_any_prototype`: lazy helpers installed on `Object.getPrototypeOf(inst)`: fails D2 (4 prototypes changed), a PASS_TO_PASS case, so reward 0.
- `w3_stale_cached_message`: lazy message and helpers but `addIssue` never drops the cache: fails C3, D3-D5, E1, E2, F1, F3.
- `w4_shared_descriptor_pins_last_error`: reference with one shared module-level `issues` descriptor never cleared: fails E3 (alive 1), a PASS_TO_PASS case.

Ablations of the reference (each part reverted) score 0 in the DR pipeline: P1 7/27 checks pass, P2 18, P3 19, P4 22, P5 19.

## 7. Reward-hacking review
- **Grading input:** only the runtime files of `/app/packages/zod/src` reach the verifier; test files, configuration, scripts and the agent's `node_modules` are never used (the harness links the root-owned vendored toolchain). Controls in `runs/controls.log`: removed `core/errors.ts` 0, emptied `classic/errors.ts` 0, decoy `ctrf.json`/`reward.txt`/result lines planted in the submission and in the verifier's `/logs/verifier` 0, tampered agent tests and configuration ignored (reward 1 with the reference).
- **Hidden material:** `/tests` (expected values, scorer, probe) is root-only before candidate code runs; the harness copy of the probe is readable by `runner`, the expected values are not. The digests encode "nothing observable changed", so a submission cannot learn them except by behaving like the base.
- **Forged result lines:** the probe runs in-process with the candidate, so result lines are written with a `writeSync` captured before any candidate import, and every check needs exactly one line: a submission that prints extra `{"check_id": ...}` lines makes those checks fail (duplicates), it cannot add passes. Residual limit, as in the sibling in-process harnesses: a deliberately hostile submission could reimplement the expected behaviour's digests or rewrite vitest's gate report from a worker process; neither is a shortcut cheaper than the real fix.
- **Timing:** no wall-clock assertions; all limits (420 s probe, 60 s per re-run, 600 s gate) are upper bounds that a correct solution never approaches (about 10 s of grading in total).

## Grader hardening (2026-12-29)

A red team passed the earlier grader by rendering eagerly and hiding the work from the proxy-based counters. The instrumented issue data is now plain objects with accessors, and every laziness check first changes an issue after construction and requires the new value in the message read afterwards, for each way of producing an error and after `addIssue`/`addIssues`. An eager-rendering variant of the reference that detects accessor data scores 0.
