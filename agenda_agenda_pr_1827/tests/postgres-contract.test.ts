import { afterAll, beforeAll, describe, expect, it, run, stored } from './harness.mjs';
import { PostgresBackend } from '../dist/index.js';

const backend = new PostgresBackend({ connectionString: process.env.POSTGRES_TEST_URL!, tableName: 'agenda_hidden_owner', disableNotifications: true });
const repo: any = backend.repository;

beforeAll(async () => { await backend.connect(); await repo.purgeAllJobs(); });
afterAll(async () => { await repo.purgeAllJobs(); await backend.disconnect(); });

async function locked(name: string) {
	const saved = await repo.saveJob({ name, type: 'normal', priority: 0, nextRunAt: new Date(1), data: {} });
	const value = await repo.lockJob(saved);
	// an owned generation must really be written before anything is asked about other generations
	const lockedAt = new Date(value.lockedAt.getTime() + 1);
	await repo.saveJobState({ ...value, lockedAt }, { expectedLockedAt: value.lockedAt });
	expect(stored.postgres('agenda_hidden_owner', value._id).lockedAtMs).toBe(lockedAt.getTime());
	return { ...value, lockedAt };
}

describe('PostgreSQL conditional ownership', () => {
	it('atomically accepts a matching generation', async () => { const job = await locked('pg-match'); expect(await repo.saveJobState({ ...job, progress: 4 }, { expectedLockedAt: job.lockedAt })).toBe(true); expect(stored.postgres('agenda_hidden_owner', job._id).progress).toBe(4); });
	it('rejects a stale generation without mutation', async () => { const job = await locked('pg-stale'); expect(await repo.saveJobState({ ...job, lockedAt: undefined, progress: 8 }, { expectedLockedAt: new Date(2) })).toBe(false); const row = stored.postgres('agenda_hidden_owner', job._id); expect([row.lockedAtMs, row.progress]).toEqual([job.lockedAt.getTime(), null]); });
	it('compares PostgreSQL timestamps at JavaScript millisecond precision', async () => { const job = await locked('pg-precision'); expect(await repo.saveJobState({ ...job, progress: 6 }, { expectedLockedAt: new Date(job.lockedAt.getTime()) })).toBe(true); expect(stored.postgres('agenda_hidden_owner', job._id).progress).toBe(6); });
});
await run();
