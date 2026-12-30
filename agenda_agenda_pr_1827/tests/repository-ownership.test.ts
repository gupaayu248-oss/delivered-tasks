import { afterAll, beforeAll, beforeEach, describe, expect, it, run, stored } from './harness.mjs';
import { MongoMemoryServer } from 'mongodb-memory-server';
import { MongoClient } from 'mongodb';
import { MongoBackend } from '../dist/index.js';

let server: MongoMemoryServer;
let client: MongoClient;
let backend: MongoBackend;
let repo: any;
let serial = 0;

beforeAll(async () => {
	server = await MongoMemoryServer.create({ binary: { version: process.env.MONGOMS_VERSION }, instance: { launchTimeout: 60000 } });
	client = new MongoClient(server.getUri());
	await client.connect();
	backend = new MongoBackend({ mongo: client.db('hidden_lock_ownership') });
	await backend.connect();
	repo = backend.repository;
}, 90000);

afterAll(async () => {
	await backend.disconnect();
	await client.close();
	await server.stop();
}, 30000);

beforeEach(async () => {
	await repo.purgeAllJobs();
});

const raw = (id: unknown) => stored.mongo(server.getUri(), 'hidden_lock_ownership', id);

async function locked() {
	const name = `owned-${++serial}`;
	const saved = await repo.saveJob({ name, type: 'normal', priority: 0, nextRunAt: new Date(1), data: {} });
	const value = await repo.lockJob(saved);
	// an owned generation must really be written before anything is asked about other generations
	const lockedAt = new Date(value.lockedAt.getTime() + 1);
	await repo.saveJobState({ ...value, lockedAt }, { expectedLockedAt: value.lockedAt });
	expect(raw(value._id).lockedAtMs).toBe(lockedAt.getTime());
	return { ...value, lockedAt };
}

describe('G1 repository ownership contract', () => {
	it('01 matching renewal returns true', async () => {
		const job = await locked();
		expect(await repo.saveJobState({ ...job, lockedAt: new Date(job.lockedAt.getTime() + 5) }, { expectedLockedAt: job.lockedAt })).toBe(true);
		expect(raw(job._id).lockedAtMs).toBe(job.lockedAt.getTime() + 5);
	});

	it('02 matching release returns true', async () => {
		const job = await locked();
		expect(await repo.saveJobState({ ...job, lockedAt: undefined }, { expectedLockedAt: job.lockedAt })).toBe(true);
		expect(raw(job._id).lockedAtMs).toBe(null);
	});

	it('03 mismatch returns false', async () => {
		const job = await locked();
		expect(await repo.saveJobState({ ...job, progress: 9 }, { expectedLockedAt: new Date(job.lockedAt.getTime() - 1) })).toBe(false);
	});

	it('04 mismatch preserves lock', async () => {
		const job = await locked();
		await repo.saveJobState({ ...job, lockedAt: undefined }, { expectedLockedAt: new Date(2) });
		expect(raw(job._id).lockedAtMs).toBe(job.lockedAt.getTime());
	});

	it('05 mismatch preserves progress', async () => {
		const job = await locked();
		await repo.saveJobState({ ...job, progress: 88 }, { expectedLockedAt: new Date(2) });
		expect(raw(job._id).progress).toBe(null);
	});

	it('06 mismatch preserves finish fields', async () => {
		const job = await locked();
		await repo.saveJobState({ ...job, lastFinishedAt: new Date(9) }, { expectedLockedAt: new Date(2) });
		expect((await repo.getJobById(String(job._id))).lastFinishedAt ?? null).toBeNull();
	});

	it('07 mismatch preserves retry fields', async () => {
		const job = await locked();
		await repo.saveJobState({ ...job, nextRunAt: new Date(9), failCount: 7 }, { expectedLockedAt: new Date(2) });
		const stored = await repo.getJobById(String(job._id));
		expect([stored.nextRunAt.getTime(), stored.failCount ?? null]).toEqual([1, null]);
	});

	it('08 unlocked row returns false', async () => {
		const job = await locked();
		await repo.unlockJob(job);
		expect(await repo.saveJobState(job, { expectedLockedAt: job.lockedAt })).toBe(false);
	});

	it('09 removed row returns false', async () => {
		const job = await locked();
		await repo.removeJobs({ id: job._id });
		expect(await repo.saveJobState(job, { expectedLockedAt: job.lockedAt })).toBe(false);
	});

	it('10 conditional state without id returns the existing no-id error', async () => {
		await expect(repo.saveJobState({ name: 'x' }, { expectedLockedAt: new Date(1) })).rejects.toThrow('without job ID');
	});

	it('11 unconditional missing row retains its error', async () => {
		await expect(repo.saveJobState({ _id: '000000000000000000000001', name: 'x' })).rejects.toThrow(/cannot be updated/i);
	});

	it('12 a one millisecond difference does not match', async () => {
		const job = await locked();
		expect(await repo.saveJobState(job, { expectedLockedAt: new Date(job.lockedAt.getTime() + 1) })).toBe(false);
	});

	it('13 a distinct Date with the same millisecond matches', async () => {
		const job = await locked();
		expect(await repo.saveJobState({ ...job, progress: 3 }, { expectedLockedAt: new Date(job.lockedAt.getTime()) })).toBe(true);
		expect(raw(job._id).progress).toBe(3);
	});

	it('14 unconditional state save still writes', async () => {
		const job = await locked();
		await repo.saveJobState({ ...job, progress: 17 });
		expect(raw(job._id).progress).toBe(17);
	});

	it('52 a conditional miss does not change the existing unconditional missing-row error', async () => {
		const missing = { _id: '000000000000000000000052', name: 'missing' };
		expect(await repo.saveJobState(missing, { expectedLockedAt: new Date(52) })).toBe(false);
		await expect(repo.saveJobState(missing)).rejects.toThrow(/cannot be updated/i);
	});
});
await run();
