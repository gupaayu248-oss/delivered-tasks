import { describe, expect, it, run, vi } from './harness.mjs';
import * as api from '../dist/index.js';

type Params = any;

function deferred<T = void>() {
	let resolve!: (value: T | PromiseLike<T>) => void;
	let reject!: (reason?: unknown) => void;
	const promise = new Promise<T>((res, rej) => { resolve = res; reject = rej; });
	return { promise, resolve, reject };
}

class Repo {
	store = new Map<string, Params>();
	saves: Array<{ state: Params; options: any }> = [];
	conditional = true;
	falseNext = false;
	rejectNext?: Error;
	saveGate?: ReturnType<typeof deferred>;
	saveEntered = deferred<void>();
	acquireGate?: ReturnType<typeof deferred>;
	returnGate?: ReturnType<typeof deferred>;
	acquireEntered = deferred<void>();
	acquired = deferred<Params>();
	releases = 0;
	next = 1;
	async connect() {}
	async queryJobs() { return { jobs: [...this.store.values()].map(v => ({ ...v })), total: this.store.size }; }
	async getJobsOverview() { return []; }
	async getDistinctJobNames() { return [...new Set([...this.store.values()].map(v => v.name))]; }
	async getJobById(id: string) { const value = this.store.get(id); return value ? { ...value } : null; }
	async getQueueSize() { return this.store.size; }
	async removeJobs(options: any) { let count = 0; for (const [id, value] of this.store) if (String(options.id) === id || options.name === value.name) { this.store.delete(id); count++; } return count; }
	async saveJob(job: Params) { const value = { ...job, _id: job._id ?? String(this.next++) }; this.store.set(String(value._id), { ...value }); return { ...value }; }
	async saveJobState(job: Params, options?: any) {
		this.saves.push({ state: { ...job }, options });
		this.saveEntered.resolve();
		if (this.saveGate) await this.saveGate.promise;
		if (this.rejectNext) { const error = this.rejectNext; this.rejectNext = undefined; throw error; }
		const current = this.store.get(String(job._id));
		const isConditional = this.conditional && options?.expectedLockedAt !== undefined;
		if (this.falseNext) { this.falseNext = false; return false; }
		if (isConditional && (!current?.lockedAt || current.lockedAt.getTime() !== options.expectedLockedAt.getTime())) return false;
		if (!current) { if (isConditional) return false; throw new Error('missing job'); }
		this.store.set(String(job._id), { ...current, ...job });
		return isConditional ? true : undefined;
	}
	async lockJob(job: Params) { const value = this.store.get(String(job._id)); if (!value || value.lockedAt) return undefined; value.lockedAt = new Date(Date.now() - 10); return { ...value }; }
	async unlockJob(job: Params) { const value = this.store.get(String(job._id)); if (value) value.lockedAt = undefined; this.releases++; }
	async unlockJobs(ids: any[]) { for (const id of ids) await this.unlockJob({ _id: id }); }
	async getNextJobToRun(name: string, nextScanAt: Date, lockDeadline: Date) {
		this.acquireEntered.resolve();
		if (this.acquireGate) await this.acquireGate.promise;
		const candidate = [...this.store.values()].find(v => v.name === name && ((v.lockedAt == null && v.nextRunAt <= nextScanAt) || (v.lockedAt && v.lockedAt <= lockDeadline)));
		if (!candidate) return undefined;
		candidate.lockedAt = new Date(Math.max(Date.now(), (candidate.lockedAt?.getTime() ?? 0) + 1));
		const result = { ...candidate };
		this.acquired.resolve(result);
		if (this.returnGate) await this.returnGate.promise;
		return result;
	}
	async disableJobs() { return 0; }
	async enableJobs() { return 0; }
	async purgeAllJobs() { const n = this.store.size; this.store.clear(); return n; }
	seed(value: Params) { this.store.set(String(value._id), { ...value }); }
	takeover(id: string, lock = new Date(Date.now() + 100000)) { const value = this.store.get(id)!; Object.assign(value, { lockedAt: lock, progress: 91, lastFinishedAt: new Date(777) }); return lock; }
}

class Backend {
	name = 'controlled';
	ownsConnection = false;
	disconnects = 0;
	repository: Repo;
	constructor(repository = new Repo()) { this.repository = repository; }
	async connect() {}
	async disconnect() { this.disconnects++; }
}

function direct(options: { handler?: (job: any) => any; legacy?: boolean; progress?: number } = {}) {
	const backend = new Backend();
	backend.repository.conditional = !options.legacy;
	const agenda = new api.Agenda({ backend: backend as any, processEvery: 100000, name: 'worker-a' });
	agenda.on('error', () => {});
	agenda.define('task', options.handler ?? (async () => {}));
	const lock = new Date(Date.now() - 50);
	const attrs = { _id: 'j1', name: 'task', type: 'normal' as const, priority: 0, data: {}, nextRunAt: new Date(0), lockedAt: lock, progress: options.progress };
	backend.repository.seed(attrs);
	const job = new api.Job(agenda, attrs as any, true);
	return { agenda, backend, repo: backend.repository, job, lock };
}

async function lostStart() {
	const x = direct();
	const winnerLock = x.repo.takeover('j1');
	const events: string[] = [];
	for (const event of ['start', 'success', 'fail', 'complete', 'progress', 'retry']) x.agenda.on(event as any, () => events.push(event));
	let error: any;
	try { await x.job.run(); } catch (value) { error = value; }
	return { ...x, events, error, winnerLock };
}

describe('G2 start and takeover', () => {
	it('15 does not invoke a handler after pre-start ownership loss', async () => { let calls = 0; const x = direct({ handler: async () => { calls++; } }); x.repo.takeover('j1'); await expect(x.job.run()).rejects.toBeTruthy(); expect(calls).toBe(0); });
	it('16 preserves the replacement lock', async () => { const x = await lostStart(); expect(x.repo.store.get('j1').lockedAt.getTime()).toBe(x.winnerLock.getTime()); });
	it('17 leaves persisted scheduling state unchanged', async () => { const x = await lostStart(); expect(x.repo.store.get('j1').lastRunAt).toBeUndefined(); });
	it('18 emits no lifecycle events', async () => { const x = await lostStart(); expect(x.events).toEqual([]); });
	it('19 exposes the public lock-loss error', async () => { const x = await lostStart(); expect(x.error).toBeInstanceOf((api as any).JobLockLostError); });
	it('20 restores local pre-start fields', async () => { const x = await lostStart(); expect([x.job.attrs.lockedAt?.getTime(), x.job.attrs.lastRunAt, x.job.attrs.nextRunAt?.getTime()]).toEqual([x.lock.getTime(), undefined, 0]); });
	it('21 renews to a later generation before a successful handler', async () => { const x = direct(); await x.job.run(); expect(x.repo.saves[0].state.lockedAt.getTime()).toBeGreaterThan(x.lock.getTime()); });
	it('22 makes the first touch expect the start generation', async () => { const seen: number[] = []; const x = direct({ handler: async job => { await job.touch(); seen.push(x.repo.saves[1].options.expectedLockedAt.getTime()); } }); await x.job.run(); expect(seen[0]).toBe(x.repo.saves[0].state.lockedAt.getTime()); });
});

async function orderedTouches() {
	const x = direct({ progress: 4 });
	const now = vi.spyOn(Date, 'now').mockReturnValue(123456789);
	try {
		const promises = [10, undefined, 0, 30, 50].map(value => x.job.touch(value as any));
		await Promise.all(promises);
	} finally {
		now.mockRestore();
	}
	return x;
}

describe('G3 touch ordering and precedence', () => {
	it('23 applies unawaited touches in invocation order', async () => { const x = await orderedTouches(); expect(x.repo.saves.map(v => v.state.progress)).toEqual([10, 10, 0, 30, 50]); });
	it('24 chains each expected generation from the preceding write', async () => { const x = await orderedTouches(); expect(x.repo.saves.slice(1).every((v, i) => v.options.expectedLockedAt.getTime() === x.repo.saves[i].state.lockedAt.getTime())).toBe(true); });
	it('25 advances every generation in the same clock millisecond', async () => { const x = await orderedTouches(); const times = x.repo.saves.map(v => v.state.lockedAt.getTime()); expect(new Set(times).size).toBe(5); });
	it('26 preserves progress for a bare touch', async () => { const x = direct({ progress: 12 }); await x.job.touch(); expect(x.job.attrs.progress).toBe(12); });
	it('27 treats zero as supplied progress', async () => { const x = direct({ progress: 12 }); await x.job.touch(0); expect(x.job.attrs.progress).toBe(0); });
	it('28 emits progress only after accepted persistence', async () => { const x = direct(); x.repo.saveGate = deferred(); let events = 0; x.agenda.on('progress', () => { events++; }); const touch = x.job.touch(8); await x.repo.saveEntered.promise; expect(events).toBe(0); x.repo.saveGate.resolve(); await touch; expect(events).toBe(1); });
	it('29 emits no progress after explicit false', async () => { const x = direct(); let events = 0; x.agenda.on('progress', () => events++); x.repo.falseNext = true; await expect(x.job.touch(8)).rejects.toBeTruthy(); expect(events).toBe(0); });
	it('30 rolls local lock and progress back after explicit false', async () => { const x = direct({ progress: 6 }); x.repo.falseNext = true; await expect(x.job.touch(8)).rejects.toBeTruthy(); expect([x.job.attrs.lockedAt?.getTime(), x.job.attrs.progress]).toEqual([x.lock.getTime(), 6]); });
	it('31 cancellation wins before repository access', async () => { const x = direct(); x.job.cancel(new Error('cancel marker')); await expect(x.job.touch()).rejects.toThrow('cancel marker'); expect(x.repo.saves).toHaveLength(0); });
	it('32 propagates repository errors by identity', async () => { const x = direct(); const marker = new Error('storage marker'); x.repo.rejectNext = marker; await expect(x.job.touch()).rejects.toBe(marker); });
});

async function completion(mode: 'success' | 'throw' | 'callback' = 'success', takeover = true) {
	let x: ReturnType<typeof direct>;
	const handler = mode === 'callback'
		? ((job: any, done: any) => { if (takeover) x.repo.takeover('j1'); done(new Error('callback')); })
		: async () => { if (takeover) x.repo.takeover('j1'); if (mode === 'throw') throw new Error('boom'); };
	x = direct({ handler: handler as any });
	const events: string[] = [];
	for (const event of ['success', 'fail', 'complete']) x.agenda.on(event as any, () => events.push(event));
	await x.job.run();
	return { ...x, events };
}

describe('G4 completion and takeover', () => {
	it('33 stale successful completion preserves the winner record', async () => { const x = await completion(); expect([x.repo.store.get('j1').progress, x.repo.store.get('j1').lastFinishedAt.getTime()]).toEqual([91, 777]); });
	it('34 stale failed completion preserves the winner record', async () => { const x = await completion('throw'); expect(x.repo.store.get('j1').failReason).toBeUndefined(); });
	it('35 stale callback failure preserves the winner record', async () => { const x = await completion('callback'); expect(x.repo.store.get('j1').failCount).toBeUndefined(); });
	it('36 successful handler events remain once-only after final loss', async () => { const x = await completion(); expect(x.events).toEqual(['success', 'complete']); });
	it('37 failed handler events remain once-only after final loss', async () => { const x = await completion('throw'); expect(x.events).toEqual(['fail', 'complete']); });
	it('38 matching completion persists and unlocks', async () => { const x = await completion('success', false); expect([x.repo.store.get('j1').lockedAt, x.repo.store.get('j1').lastFinishedAt instanceof Date]).toEqual([undefined, true]); });
	it('39 pending touches settle before final release', async () => { let touch: Promise<void>; let x: ReturnType<typeof direct>; x = direct({ handler: async job => { touch = job.touch(44); } }); await x.job.run(); await touch!; const touched = x.repo.saves.findIndex(v => v.state.progress === 44 && v.state.lockedAt instanceof Date); const released = x.repo.saves.findIndex(v => v.state.progress === 44 && v.state.lockedAt == null); expect(touched).toBeGreaterThanOrEqual(0); expect(released).toBeGreaterThan(touched); });
	it('40 rejected final ownership prevents remove-on-complete', async () => { let x: ReturnType<typeof direct>; x = direct({ handler: async () => x.repo.takeover('j1') }); x.agenda.attrs.removeOnComplete = true; await x.job.run(); expect(x.repo.store.has('j1')).toBe(true); });
});

async function queuedShutdown(kind: 'stop' | 'drain', takeover = false, late = false) {
	const backend = new Backend();
	const repo = backend.repository;
	const agenda = new api.Agenda({ backend: backend as any, processEvery: 100000 });
	agenda.on('error', () => {});
	let starts = 0;
	agenda.define('queued', async () => { starts++; });
	repo.seed({ _id: 'q1', name: 'queued', type: 'normal', priority: 0, nextRunAt: new Date(Date.now() + (late ? -1 : 50000)) });
	let winner: Params | undefined;
	if (late) { repo.acquireGate = deferred(); repo.returnGate = deferred(); }
	await agenda.start();
	if (late) {
		await repo.acquireEntered.promise;
		const ending = kind === 'stop' ? agenda.stop(false) : agenda.drain({ closeConnection: false });
		repo.acquireGate!.resolve();
		const acquired = await repo.acquired.promise;
		if (takeover) { repo.takeover(String(acquired._id)); winner = { ...repo.store.get(String(acquired._id)) }; }
		repo.returnGate!.resolve();
		await ending;
	} else {
		const acquired = await repo.acquired.promise;
		if (takeover) { repo.takeover(String(acquired._id)); winner = { ...repo.store.get(String(acquired._id)) }; }
		if (kind === 'stop') await agenda.stop(false); else await agenda.drain({ closeConnection: false });
	}
	return { repo, starts, backend, winner };
}

describe('G5 shutdown and release races', () => {
	it('41 stop releases a matching prefetched lock', async () => { const x = await queuedShutdown('stop'); expect(x.repo.store.get('q1').lockedAt).toBeUndefined(); });
	it('42 drain releases a matching prefetched lock', async () => { const x = await queuedShutdown('drain'); expect(x.repo.store.get('q1').lockedAt).toBeUndefined(); });
	it('43 stop does not release a takeover lock', async () => { const x = await queuedShutdown('stop', true); expect(x.repo.store.get('q1')).toEqual(x.winner); });
	it('44 drain does not release a takeover lock', async () => { const x = await queuedShutdown('drain', true); expect(x.repo.store.get('q1')).toEqual(x.winner); });
	it('45 stop awaits and releases an acquisition returning after shutdown', async () => { const x = await queuedShutdown('stop', false, true); expect(x.repo.store.get('q1').lockedAt).toBeUndefined(); });
	it('46 drain awaits and releases an acquisition returning after shutdown', async () => { const x = await queuedShutdown('drain', false, true); expect(x.repo.store.get('q1').lockedAt).toBeUndefined(); });
	it('47 a late takeover wins over stop cleanup', async () => { const x = await queuedShutdown('stop', true, true); expect(x.repo.store.get('q1')).toEqual(x.winner); });
	it('48 no queued handler starts after shutdown begins', async () => { const x = await queuedShutdown('drain', false, true); expect(x.starts).toBe(0); });
});

describe('G6 compatibility', () => {
	it('49 legacy undefined conditional results still complete', async () => { const x = direct({ legacy: true }); await x.job.run(); expect(x.repo.store.get('j1').lastFinishedAt).toBeInstanceOf(Date); });
	it('50 direct unlocked touch remains unconditional', async () => { const x = direct(); x.job.attrs.lockedAt = undefined; x.repo.store.get('j1').lockedAt = undefined; await x.job.touch(5); expect(x.repo.saves[0].options.expectedLockedAt).toBeUndefined(); });
	it('51 lock-loss error has stable name and message components', async () => { const x = direct(); x.repo.falseNext = true; const error = await x.job.touch().catch(e => e); expect([error.name, error.message.includes('task'), error.message.includes('j1'), error.message.includes('lost its lock')]).toEqual(['JobLockLostError', true, true, true]); });
});
await run();
