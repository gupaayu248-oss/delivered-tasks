import { afterAll, beforeAll, describe, expect, it, run, stored } from './harness.mjs';
import { RedisBackend } from '../dist/index.js';

const backend = new RedisBackend({ connectionString: process.env.REDIS_TEST_URL!, keyPrefix: 'agenda-hidden-owner:' });
const repo: any = backend.repository;

beforeAll(async () => { await backend.connect(); await repo.purgeAllJobs(); });
afterAll(async () => { await repo.purgeAllJobs(); await backend.disconnect(); });

async function locked(name: string) {
	const saved = await repo.saveJob({ name, type: 'normal', priority: 0, nextRunAt: new Date(1), data: {} });
	const value = await repo.lockJob(saved);
	// an owned generation must really be written before anything is asked about other generations
	const lockedAt = new Date(value.lockedAt.getTime() + 1);
	await repo.saveJobState({ ...value, lockedAt }, { expectedLockedAt: value.lockedAt });
	expect(stored.redis('agenda-hidden-owner:', value._id).lockedAtMs).toBe(lockedAt.getTime());
	return { ...value, lockedAt };
}

describe('Redis conditional ownership', () => {
	it('atomically accepts a matching generation', async () => { const job = await locked('redis-match'); expect(await repo.saveJobState({ ...job, progress: 4 }, { expectedLockedAt: job.lockedAt })).toBe(true); expect(stored.redis('agenda-hidden-owner:', job._id).progress).toBe(4); });
	it('rejects a stale generation without mutation', async () => { const job = await locked('redis-stale'); expect(await repo.saveJobState({ ...job, lockedAt: undefined, progress: 8 }, { expectedLockedAt: new Date(2) })).toBe(false); const row = stored.redis('agenda-hidden-owner:', job._id); expect([row.lockedAtMs, row.progress]).toEqual([job.lockedAt.getTime(), null]); });
	it('returns false for a removed owned row', async () => { const job = await locked('redis-removed'); await repo.removeJobs({ id: job._id }); expect(await repo.saveJobState(job, { expectedLockedAt: job.lockedAt })).toBe(false); });
});
await run();
