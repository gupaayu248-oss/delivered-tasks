# Prevent stale workers from changing a recovered job

Agenda workers can keep prefetched jobs until their locks expire. A second worker recovers the job, but the stale worker can still run it, overwrite state, or clear the new lock. Concurrent `touch()` calls can also land out of order.

Treat a non-forked processor job's stored `lockedAt` millisecond as its ownership generation.

The public `saveJobState(job, options)` contract must accept `expectedLockedAt?: Date` and return `Promise<void | boolean>`. With an expected lock, atomically write state only on an exact JavaScript-millisecond match. Return `true` on a write; return `false` without changing fields for a missing, unlocked, or differently locked job. Omission stays unconditional. Preserve existing missing-job and `without job ID` errors. Legacy repositories may ignore the option and return `undefined`, which counts as success. MongoDB, PostgreSQL, and Redis must implement this, including PostgreSQL sub-millisecond values.

Export `JobLockLostError` from `agenda`. Its name is `JobLockLostError`; its message includes the job name, id, and `lost its lock`.

`Job.run()` must renew a processor-owned generation as its start write, advancing it even within one clock millisecond. If that write returns `false`, restore all locally changed start fields and reject with `JobLockLostError`. The processor treats this as a skip: no handler, persistent change or log, lifecycle/progress/retry publication, retry, or Agenda error.

Apply `touch()` calls in invocation order, including unawaited calls, and advance ownership after every accepted write. A bare touch preserves progress; zero is a value. Commit local state and publish progress only after success. On `false`, restore local lock/progress, publish nothing, and reject with `JobLockLostError`. A canceled job performs no write and keeps its cancellation error. Repository errors propagate unchanged. Legacy `undefined` commits the local update. Touches invoked before final persistence must settle first.

After a handler runs, conditionally persist and release all outcome state using its latest accepted generation. On mismatch, write nothing, preserve the takeover record, do not remove the job, and retain existing once-only handler lifecycle events. Matching, forked-child, retry, and remove-on-complete behavior remains compatible.

Once `stop()` or `drain()` begins, no prefetched handler may start. Every unstarted release, including late acquisition, limit rejection, and far-future dequeue, must preserve a takeover and finish before shutdown resolves or disconnects. Running jobs retain their locks through stop and drain timeout or abort. Preserve drain results, counters, ordering, limits, timers, notifications, connection ownership, direct unlocked behavior, unconditional saves, and custom-repository type compatibility.

The repository is at `/app`.

Local PostgreSQL and Redis servers for the backend test suites (at their default URLs) can be started with `start-test-services`; the MongoDB tests start the bundled mongod themselves.

Only files under `packages/agenda/src/`, `packages/mongo-backend/src/`, `packages/postgres-backend/src/` and `packages/redis-backend/src/` are graded: the grader builds and tests them with the repository's original package manifests, lockfile, TypeScript and test configuration, test helpers and tests, so changes elsewhere are not used.
