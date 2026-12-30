// Root-owned test harness: plain Node, no test runner. It is loaded before the code under test and keeps its own
// references, so that results and database observations go through functions the submission cannot swap.
import fs from 'node:fs';
import childProcess from 'node:child_process';

const writeSync = fs.writeSync.bind(fs);
const stringify = JSON.stringify;
const parse = JSON.parse;
const execFileSync = childProcess.execFileSync;
const is = Object.is;
const keysOf = Object.keys;
const exit = process.exit.bind(process);
const node = process.execPath;
const Failure = Error;
const later = setTimeout;
const clear = clearTimeout;
const nonce = fs.readFileSync(0, 'utf8').trim();

const tests = [];
const before = [];
const after = [];
const each = [];
export const describe = (_name, fn) => fn();
export const it = (title, fn) => { tests.push([title, fn]); };
export const beforeAll = (fn) => { before.push(fn); };
export const afterAll = (fn) => { after.push(fn); };
export const beforeEach = (fn) => { each.push(fn); };

function equal(a, b) {
	if (is(a, b)) return true;
	if (a instanceof Date || b instanceof Date) return a instanceof Date && b instanceof Date && a.getTime() === b.getTime();
	if (typeof a !== 'object' || typeof b !== 'object' || a === null || b === null) return false;
	if (Array.isArray(a) || Array.isArray(b)) {
		if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
		for (let i = 0; i < a.length; i++) if (!equal(a[i], b[i])) return false;
		return true;
	}
	const keys = keysOf(a).filter((k) => a[k] !== undefined);
	if (keys.length !== keysOf(b).filter((k) => b[k] !== undefined).length) return false;
	for (const k of keys) if (b[k] === undefined || !equal(a[k], b[k])) return false;
	return true;
}
function need(condition, what) {
	if (condition !== true) throw new Failure(what);
}
const thrown = (error, want) => {
	if (want === undefined) return true;
	const message = String(error && error.message);
	return typeof want === 'string' ? message.includes(want) : want.test(message);
};
export function expect(actual) {
	const rejection = async () => {
		try {
			await actual;
		} catch (error) {
			return { error };
		}
		throw new Failure('expected a rejection');
	};
	return {
		toBe: (want) => need(is(actual, want), `toBe: ${String(actual)} / ${String(want)}`),
		toEqual: (want) => need(equal(actual, want), 'toEqual'),
		toBeNull: () => need(actual === null, `toBeNull: ${String(actual)}`),
		toBeUndefined: () => need(actual === undefined, `toBeUndefined: ${String(actual)}`),
		toBeTruthy: () => need(!!actual, 'toBeTruthy'),
		toBeInstanceOf: (Type) => need(actual instanceof Type, 'toBeInstanceOf'),
		toBeGreaterThan: (want) => need(actual > want, `toBeGreaterThan: ${actual} / ${want}`),
		toBeGreaterThanOrEqual: (want) => need(actual >= want, `toBeGreaterThanOrEqual: ${actual} / ${want}`),
		toHaveLength: (want) => need(actual.length === want, `toHaveLength: ${actual.length} / ${want}`),
		rejects: {
			toBeTruthy: async () => need(!!(await rejection()).error, 'rejects.toBeTruthy'),
			toBe: async (want) => need(is((await rejection()).error, want), 'rejects.toBe'),
			toThrow: async (want) => need(thrown((await rejection()).error, want), 'rejects.toThrow'),
		},
	};
}
export const vi = {
	spyOn(target, key) {
		const original = target[key];
		let replacement = original;
		target[key] = (...args) => replacement(...args);
		const spy = {
			mockReturnValue(value) { replacement = () => value; return spy; },
			mockRestore() { target[key] = original; },
		};
		return spy;
	},
};

// What the databases hold, read by separate client processes that never load the code under test.
export const stored = {
	postgres(table, id) {
		const out = execFileSync('/usr/lib/postgresql/18/bin/psql', [process.env.POSTGRES_TEST_URL, '-tAqc',
			`SELECT json_build_object('progress', progress, 'lockedAtMs', floor(extract(epoch FROM locked_at) * 1000)) FROM "${table}" WHERE id = '${String(id).replace(/[^0-9a-f-]/gi, '')}'`],
			{ encoding: 'utf8' }).trim();
		return out ? parse(out) : null;
	},
	redis(prefix, id) {
		const value = (field) => execFileSync('/usr/local/bin/redis-cli', ['-h', '127.0.0.1', '-p', '6379', 'HGET', `${prefix}job:${id}`, field], { encoding: 'utf8' }).trim();
		const number = (text) => (text === '' || text === 'null' ? null : Number(text));
		return { progress: number(value('progress')), lockedAtMs: number(value('lockedAtMs')) };
	},
	mongo(uri, database, id) {
		const script = `const { MongoClient, ObjectId } = require('mongodb');
(async () => { const c = new MongoClient(process.argv[1]); await c.connect();
const d = await c.db(process.argv[2]).collection('agendaJobs').findOne({ _id: new ObjectId(process.argv[3]) });
process.stdout.write(JSON.stringify(d && { progress: d.progress ?? null, lockedAtMs: d.lockedAt ? d.lockedAt.getTime() : null }));
await c.close(); })();`;
		return parse(execFileSync(node, ['--input-type=commonjs', '-e', script, uri, database, String(id)], { encoding: 'utf8' }));
	},
};

const limited = async (fn, ms) => {
	let timer;
	try {
		await Promise.race([
			Promise.resolve().then(fn),
			new Promise((_, reject) => { timer = later(() => reject(new Failure('timed out')), ms); }),
		]);
	} finally {
		clear(timer);
	}
};

export async function run() {
	process.on('unhandledRejection', () => {});
	for (const fn of before) await limited(fn, 90000);
	for (const [title, fn] of tests) {
		let status = 'passed';
		try {
			for (const hook of each) await limited(hook, 30000);
			await limited(fn, 30000);
		} catch (error) {
			status = 'failed';
			writeSync(2, `${title}: ${String((error && error.stack) || error).slice(0, 400)}\n`);
		}
		writeSync(1, `${nonce} ${stringify([status, title])}\n`);
	}
	for (const fn of after) await limited(fn, 30000).catch(() => {});
	exit(0);
}
