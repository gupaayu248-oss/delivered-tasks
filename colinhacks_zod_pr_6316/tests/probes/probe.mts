// Deterministic counting probe for the zod error construction task. Uses the public API only.
// Result lines are written with descriptors captured BEFORE any candidate code is imported.
import { createHash } from "node:crypto";
import { writeSync } from "node:fs";
import { pathToFileURL } from "node:url";

const OrigProxy = Proxy;
const OrigReflect = Reflect;
const origStringify = JSON.stringify;
const origDefineProperty = Object.defineProperty;
const writeOut = (s: string) => writeSync(1, s + "\n");
const SRC = process.env.SRC as string;
// PROBE_ONLY=<check id> runs that one check (verifier fallback when a probe process stops before reaching a check).
const ONLY = process.env.PROBE_ONLY ?? "";

let renders = 0; // JSON.stringify calls that use a replacer function (how zod renders messages)
let touches = 0; // reads of the instrumented issue payloads

JSON.stringify = function (value: any, replacer?: any, space?: any) {
  if (typeof replacer === "function") renders++;
  return origStringify.call(JSON, value, replacer, space);
} as typeof JSON.stringify;

// Plain objects whose properties are accessors: every read of the data is counted, whatever the reader is.
function payload(tag: string) {
  return {
    get tag() {
      touches++;
      return tag;
    },
    get n() {
      touches++;
      return 1;
    },
  };
}

const sha = (s: string) => "sha256:" + createHash("sha256").update(s).digest("hex");
const refReplacer = (_: string, v: any) => (typeof v === "bigint" ? v.toString() : v);
const refMessage = (issues: any[]) => origStringify(issues, refReplacer, 2);

const mod: any = await import(pathToFileURL(SRC + "/packages/zod/src/index.ts").href);
const modMini: any = await import(pathToFileURL(SRC + "/packages/zod/src/mini/index.ts").href);
const z = mod;
const zm = modMini;

type Line = Record<string, unknown>;
const done = new Set<string>();
function emit(check_id: string, counters: Record<string, unknown>, digestSource?: unknown) {
  if (done.has(check_id)) return;
  done.add(check_id);
  const line: Line = { check_id, status: "ok", counters, error_kind: null };
  line.digest = sha(origStringify(digestSource === undefined ? counters : digestSource));
  writeOut(origStringify(line));
}
// The message is produced when it is first read: data changed between the failure and that read shows in it.
let marks = 0;
function lateRead(e: any) {
  const mark = `late-${++marks}-${Math.random().toString(36).slice(2)}`;
  const issues = e.issues;
  issues[issues.length - 1].message = mark;
  if (!e.message.includes(mark)) throw new Error("message was produced before it was read");
  if (!String(e).includes(mark)) throw new Error("string form was produced before it was read");
}
const thrownBy = (fn: () => unknown) => {
  try {
    fn();
  } catch (e) {
    return e;
  }
  throw new Error("expected a validation error");
};
const rejectedBy = async (fn: () => Promise<unknown>) => {
  try {
    await fn();
  } catch (e) {
    return e;
  }
  throw new Error("expected a validation error");
};
const plainItem = () => z.any().superRefine((_v: unknown, ctx: any) => ctx.addIssue({ code: "custom", message: "plain" }));
const LAZY = new Set(["A1", "A2", "A3", "A4", "B1", "B2", "B3", "B4", "B5", "C1", "C2", "C3", "D1", "E2", "F2"]);
async function check(id: string, fn: () => unknown | Promise<unknown>) {
  if (ONLY && id !== ONLY) return;
  try {
    if (LAZY.has(id)) lateRead(z.safeParse(z.string(), 1).error);
    await fn();
  } catch (e: any) {
    process.stderr.write(`check ${id} failed: ${String(e?.stack ?? e).slice(0, 600)}\n`);
    if (!done.has(id)) {
      done.add(id);
      writeOut(origStringify({ check_id: id, status: "error", error_kind: String(e?.name ?? "Error").slice(0, 40) }));
    }
  }
}
const snap = () => ({ r: renders, t: touches });
const since = (s: { r: number; t: number }) => ({ r: renders - s.r, t: touches - s.t });

// ---------------------------------------------------------------------------------------------------------
const P = payload("shared");
const item = z.any().superRefine((v: unknown, ctx: any) => {
  ctx.addIssue({ code: "custom", message: "bad " + String(v), params: P });
});
const arrSchema = z.array(item);
const arrInput = (n: number) => Array.from({ length: n }, (_, i) => i);
const objSchema = (n: number) => z.object(Object.fromEntries(Array.from({ length: n }, (_, i) => ["k" + i, item])));
const objInput = (n: number) => Object.fromEntries(Array.from({ length: n }, (_, i) => ["k" + i, i]));
const mkIssue = (i: number, tag = "i") => ({ code: "custom", path: [tag, i], message: `m${tag}${i}`, params: P });
const mkIssues = (n: number, tag = "i") => Array.from({ length: n }, (_, i) => mkIssue(i, tag));
const SIZES = [1, 7, 61, 509];
const HELPERS = ["format", "flatten", "addIssue", "addIssues", "isEmpty", "toString"];

function ownCount(e: object) {
  return Reflect.ownKeys(e).length;
}

// G1: the candidate sources load and the public entry points exist
await check("G1", () => {
  const ok = typeof z.safeParse === "function" && typeof zm.safeParse === "function" && typeof z.ZodError === "function";
  emit("G1", { loaded: ok ? 1 : 0 });
});

// A1: classic safeParse: no rendering / payload reads while constructing; text identical
await check("A1", () => {
  lateRead(z.safeParse(z.array(plainItem()), [1, 2, 3]).error);
  let cr = 0, ct = 0;
  const msgs: string[] = [];
  for (const n of SIZES) {
    const s = snap();
    const r: any = z.safeParse(arrSchema, arrInput(n));
    const d = since(s);
    cr += d.r;
    ct += d.t;
    msgs.push(r.error.message);
  }
  emit("A1", { construct_renders: cr, construct_touches: ct }, msgs);
});

// A2: footprint of a fresh error and visibility of helpers
await check("A2", () => {
  const plain: any = z.safeParse(z.array(plainItem()), [1, 2, 3]).error;
  if (ownCount(plain) > 5 || ownCount(new z.ZodError([{ code: "custom", path: [], message: "p" }])) > 5) {
    throw new Error("more than five own properties");
  }
  let own = 0;
  let visible = 1;
  const keys: string[][] = [];
  for (const n of SIZES) {
    const r: any = z.safeParse(arrSchema, arrInput(n));
    own = Math.max(own, ownCount(r.error));
    for (const h of HELPERS) if (!(h in r.error)) visible = 0;
    keys.push(Object.keys(r.error));
  }
  emit("A2", { own_max: own, helpers_visible: visible }, keys);
});

// A3: throwing parse
await check("A3", () => {
  lateRead(thrownBy(() => z.parse(z.array(plainItem()), [1, 2, 3])));
  let cr = 0, ct = 0, own = 0, stackOk = 1;
  const msgs: string[] = [];
  for (const n of SIZES) {
    const s = snap();
    let err: any;
    try {
      z.parse(arrSchema, arrInput(n));
    } catch (e) {
      err = e;
    }
    const d = since(s);
    cr += d.r;
    ct += d.t;
    own = Math.max(own, ownCount(err));
    const m = err.message;
    msgs.push(m);
    if (!String(err.stack).startsWith("ZodError: " + m + "\n    at ")) stackOk = 0;
  }
  emit("A3", { construct_renders: cr, construct_touches: ct, own_max: own, stack_ok: stackOk }, msgs);
});

// A4: reading renders once per set of issues
await check("A4", () => {
  let rr = 0, rt = 0;
  const outs: unknown[] = [];
  for (const n of SIZES) {
    const e: any = z.safeParse(arrSchema, arrInput(n)).error;
    const s = snap();
    const a = e.message;
    const b = e.message;
    const c = String(e);
    const d = `${e}`;
    const f = e.toString();
    const g = origStringify(e);
    const d0 = since(s);
    rr += d0.r;
    rt += d0.t;
    outs.push([a === b, b === c, c === d, d === f, g]);
  }
  emit("A4", { read_renders: rr, read_touches: rt }, outs);
});

// A5: message corpus
await check("A5", () => {
  const big = z.object({
    a: z.string().min(3),
    b: z.number().int().max(10),
    c: z.array(z.object({ d: z.enum(["x", "y"]), e: z.literal(5n) })),
    f: z.union([z.string(), z.number()]),
    g: z.tuple([z.string(), z.boolean()]),
    h: z.record(z.string(), z.number()),
    i: z.discriminatedUnion("t", [z.object({ t: z.literal("a"), v: z.string() }), z.object({ t: z.literal("b"), v: z.number() })]),
    j: z.map(z.string(), z.number()),
    k: z.set(z.number()),
    l: z.string().regex(/^a+$/),
    m: z.templateLiteral(["a", z.number()]),
    n: z.bigint().min(3n),
    o: z.strictObject({ p: z.string() }),
    q: z.string().email(),
    r: z.intersection(z.object({ s: z.string() }), z.object({ t: z.number() })),
  });
  const inputs: unknown[] = [
    {},
    { a: "x", b: 99.5, c: [{ d: "z", e: 4n }], f: null, g: [1, 2], h: { x: "y" }, i: { t: "b", v: "s" }, j: new Map([[1, 2]]), k: new Set(["a"]), l: "b", m: "q", n: 1n, o: { p: 1, q: 2 }, q: "nope", r: { s: 1 } },
    null,
    [1, 2, 3],
  ];
  const msgs: string[] = [];
  for (const inp of inputs) {
    const r: any = z.safeParse(big, inp);
    msgs.push(r.success ? "ok" : r.error.message);
    const r2: any = z.safeParse(big, inp, { reportInput: true });
    msgs.push(r2.success ? "ok" : r2.error.message);
  }
  emit("A5", { messages: msgs.length }, msgs);
});

// A6: observable shape parity across constructors
await check("A6", () => {
  const issues = [{ code: "custom", path: ["a", 0], message: "m1" }, { code: "custom", path: [], message: "m2", extra: 5n }];
  const errs: any[] = [
    z.safeParse(z.string(), 1).error,
    (() => { try { z.parse(z.number(), "x"); } catch (e) { return e; } })(),
    zm.safeParse(z.string(), 1).error,
    new z.ZodError(issues),
    new z.ZodRealError(issues),
    new z.core.$ZodError(issues),
    new z.core.$ZodRealError(issues),
  ];
  const desc = errs.map((e) => [
    Object.keys(e),
    origStringify(e),
    origStringify({ ...e }),
    e.name,
    e instanceof Error,
    e instanceof z.ZodError,
    e instanceof z.core.$ZodError,
    Object.prototype.toString.call(e),
    String(e),
    typeof e.stack,
    Object.getPrototypeOf(e) === Error.prototype,
    Array.isArray(e.issues),
  ]);
  emit("A6", { errors: errs.length }, desc);
});

// B1: async entry points
await check("B1", async () => {
  lateRead((await z.safeParseAsync(z.array(plainItem()), [1, 2])).error);
  lateRead(await rejectedBy(() => z.parseAsync(z.array(plainItem()), [1, 2])));
  let cr = 0, ct = 0, own = 0;
  const msgs: string[] = [];
  for (const n of [3, 37, 211]) {
    const s = snap();
    const r: any = await z.safeParseAsync(arrSchema, arrInput(n));
    let thrown: any;
    try {
      await z.parseAsync(arrSchema, arrInput(n));
    } catch (e) {
      thrown = e;
    }
    const d = since(s);
    cr += d.r;
    ct += d.t;
    own = Math.max(own, ownCount(r.error), ownCount(thrown));
    msgs.push(r.error.message, thrown.message);
  }
  emit("B1", { construct_renders: cr, construct_touches: ct, own_max: own }, msgs);
});

// B2: zod/mini entry points
await check("B2", () => {
  lateRead((zm.safeParse(z.array(plainItem()), [1, 2]) as any).error);
  lateRead(thrownBy(() => zm.parse(z.array(plainItem()), [1, 2])));
  let cr = 0, ct = 0, own = 0;
  const msgs: string[] = [];
  for (const n of [3, 37, 211]) {
    const s = snap();
    const r: any = zm.safeParse(arrSchema, arrInput(n));
    let thrown: any;
    try {
      zm.parse(arrSchema, arrInput(n));
    } catch (e) {
      thrown = e;
    }
    const d = since(s);
    cr += d.r;
    ct += d.t;
    own = Math.max(own, ownCount(r.error), ownCount(thrown));
    msgs.push(r.error.message, thrown.message);
  }
  emit("B2", { construct_renders: cr, construct_touches: ct, own_max: own }, msgs);
});

// B3: directly constructed errors
await check("B3", () => {
  for (const C of [z.ZodError, z.ZodRealError, z.core.$ZodError, z.core.$ZodRealError]) {
    lateRead(new C([{ code: "custom", path: [1], message: "direct" }]));
  }
  let cr = 0, ct = 0, own = 0;
  const msgs: string[] = [];
  for (const n of [2, 29, 257]) {
    const s = snap();
    const es: any[] = [
      new z.ZodError(mkIssues(n, "a")),
      new z.ZodRealError(mkIssues(n, "b")),
      new z.core.$ZodError(mkIssues(n, "c")),
      new z.core.$ZodRealError(mkIssues(n, "d")),
    ];
    const d = since(s);
    cr += d.r;
    ct += d.t;
    for (const e of es) {
      own = Math.max(own, ownCount(e));
      msgs.push(e.message);
    }
  }
  emit("B3", { construct_renders: cr, construct_touches: ct, own_max: own }, msgs);
});

// B4: encode / decode families
await check("B4", async () => {
  {
    const sch = z.array(plainItem());
    lateRead(thrownBy(() => z.decode(sch, [1])));
    lateRead(thrownBy(() => z.encode(sch, [1])));
    lateRead((z.safeDecode(sch, [1]) as any).error);
    lateRead((z.safeEncode(sch, [1]) as any).error);
    lateRead(await rejectedBy(() => z.decodeAsync(sch, [1])));
    lateRead(await rejectedBy(() => z.encodeAsync(sch, [1])));
    lateRead(((await z.safeDecodeAsync(sch, [1])) as any).error);
    lateRead(((await z.safeEncodeAsync(sch, [1])) as any).error);
  }
  let cr = 0, ct = 0, own = 0;
  const msgs: string[] = [];
  for (const n of [5, 23]) {
    const inp = arrInput(n);
    const s = snap();
    const errs: any[] = [];
    const sync = (fn: () => unknown) => {
      try {
        fn();
      } catch (e) {
        errs.push(e);
      }
    };
    sync(() => z.decode(arrSchema, inp));
    sync(() => z.encode(arrSchema, inp));
    errs.push((z.safeDecode(arrSchema, inp) as any).error);
    errs.push((z.safeEncode(arrSchema, inp) as any).error);
    try { await z.decodeAsync(arrSchema, inp); } catch (e) { errs.push(e); }
    try { await z.encodeAsync(arrSchema, inp); } catch (e) { errs.push(e); }
    errs.push(((await z.safeDecodeAsync(arrSchema, inp)) as any).error);
    errs.push(((await z.safeEncodeAsync(arrSchema, inp)) as any).error);
    const d = since(s);
    cr += d.r;
    ct += d.t;
    for (const e of errs) {
      own = Math.max(own, ownCount(e));
      msgs.push(e.message);
    }
  }
  emit("B4", { construct_renders: cr, construct_touches: ct, own_max: own, errors: msgs.length }, msgs);
});

// B5: schema method entry points
await check("B5", async () => {
  {
    const sch = z.array(plainItem());
    lateRead(thrownBy(() => sch.parse([1])));
    lateRead(sch.safeParse([1]).error);
    lateRead(await rejectedBy(() => sch.parseAsync([1])));
    lateRead((await sch.safeParseAsync([1])).error);
    lateRead(thrownBy(() => sch.decode([1])));
    lateRead(sch.safeEncode([1]).error);
  }
  let cr = 0, ct = 0, own = 0;
  const msgs: string[] = [];
  for (const n of [4, 19]) {
    const inp = arrInput(n);
    const s = snap();
    const errs: any[] = [];
    try { arrSchema.parse(inp); } catch (e) { errs.push(e); }
    errs.push(arrSchema.safeParse(inp).error);
    try { await arrSchema.parseAsync(inp); } catch (e) { errs.push(e); }
    errs.push((await arrSchema.safeParseAsync(inp)).error);
    try { arrSchema.decode(inp); } catch (e) { errs.push(e); }
    errs.push(arrSchema.safeEncode(inp).error);
    const d = since(s);
    cr += d.r;
    ct += d.t;
    for (const e of errs) {
      own = Math.max(own, ownCount(e));
      msgs.push(e.message);
    }
  }
  emit("B5", { construct_renders: cr, construct_touches: ct, own_max: own, errors: msgs.length }, msgs);
});

// C: adding issues must cost work proportional to what the error holds
function addCost(kind: "one" | "batch" | "preread", k: number, base: number) {
  const e: any = base > 0 ? new z.ZodError(mkIssues(base, "base")) : new z.ZodError([]);
  if (kind === "preread") e.message;
  const s = snap();
  if (kind === "batch") {
    for (let i = 0; i < k; i += 5) e.addIssues(Array.from({ length: Math.min(5, k - i) }, (_, j) => mkIssue(i + j, "add")));
  } else {
    for (let i = 0; i < k; i++) e.addIssue(mkIssue(i, "add"));
  }
  const m = e.message;
  const d = since(s);
  return { t: d.t, r: d.r, m, total: base + k };
}
async function scaling(id: string, kind: "one" | "batch" | "preread", base: number) {
  await check(id, () => {
    // adding produces nothing either: the added data is still read at message access
    const added: any = new z.ZodError([{ code: "custom", path: [], message: "first" }]);
    if (kind === "preread") added.message;
    if (kind === "batch") added.addIssues([{ code: "custom", path: [1], message: "a" }, { code: "custom", path: [2], message: "b" }]);
    else added.addIssue({ code: "custom", path: [1], message: "a" });
    lateRead(added);
    const pairs: [number, number][] = [[61, 509], [13, 101]];
    const c: Record<string, number> = {};
    const msgs: string[] = [];
    pairs.forEach(([a, b], idx) => {
      const x = addCost(kind, a, base);
      const y = addCost(kind, b, base);
      c["touches_lo" + idx] = x.t;
      c["touches_hi" + idx] = y.t;
      c["total_ratio" + idx] = y.total / x.total;
      msgs.push(x.m, y.m);
    });
    emit(id, c, msgs);
  });
}
await scaling("C1", "one", 0);
await scaling("C2", "batch", 3);
await scaling("C3", "preread", 256);

// D1: facilities that do not read the message must not render it
await check("D1", () => {
  const e: any = z.safeParse(z.object({ a: arrSchema, b: z.string() }), { a: arrInput(6), b: 1 }).error;
  const s = snap();
  const out: unknown[] = [];
  out.push(e.issues.length, e.name, e.isEmpty, "message" in e, Object.getOwnPropertyNames(e).length > 0, e instanceof z.ZodError);
  out.push(e.format(), e.flatten(), e.flatten((i: any) => i.path.join(".")), e.format((i: any) => i.code));
  out.push(z.flattenError(e), z.formatError(e), z.treeifyError(e), z.prettifyError(e));
  e.addIssue(mkIssue(0, "d1"));
  e.addIssues([mkIssue(1, "d1"), mkIssue(2, "d1")]);
  out.push(e.issues.length, e.isEmpty, e.flatten().formErrors.length);
  const d = since(s);
  emit("D1", { renders: d.r, touches: d.t }, out);
});

// D3: detached helpers, live issues, stable identity
await check("D3", () => {
  const e: any = z.safeParse(arrSchema, arrInput(5)).error;
  const { format, flatten, addIssue, addIssues, toString } = e;
  const out: unknown[] = [];
  out.push(e.format === e.format, e.addIssue === e.addIssue, e.toString === e.toString);
  addIssue(mkIssue(0, "x"));
  out.push(e.issues.length, toString() === e.message);
  addIssues([mkIssue(1, "y"), mkIssue(2, "y")]);
  out.push(e.issues.length, e.message.length, flatten(), format());
  e.issues.push(mkIssue(3, "z"));
  out.push(e.isEmpty, e.flatten().formErrors.length, Object.keys(e.format()).length);
  const fresh: any = new z.ZodError([]);
  const detachedEmpty = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(fresh), "isEmpty") ? fresh.isEmpty : fresh.isEmpty;
  out.push(detachedEmpty);
  fresh.addIssue(mkIssue(0, "q"));
  out.push(fresh.isEmpty, fresh.message);
  emit("D3", { ok: 1 }, out);
});

// D4: an assigned message wins
await check("D4", () => {
  const e: any = z.safeParse(arrSchema, arrInput(9)).error;
  const s = snap();
  e.message = "custom text";
  const a = [e.message, String(e), origStringify(e), e.toString()];
  const d = since(s);
  e.addIssue(mkIssue(0, "n"));
  const b = e.message;
  const f: any = new z.core.$ZodError(mkIssues(3, "k"));
  f.message = "other";
  emit("D4", { renders: d.r, touches: d.t }, [a, b, f.message, String(f)]);
});

// D5: subclasses
await check("D5", () => {
  class MyErr extends z.ZodError {
    tag = "mine";
  }
  const issues = mkIssues(4, "s");
  const e: any = new MyErr(issues);
  const sib: any = new z.ZodError(mkIssues(2, "t"));
  const out: unknown[] = [e instanceof MyErr, e instanceof z.ZodError, e.tag, Object.keys(e), e.isEmpty, e.message, String(e), e.flatten(), e.format()];
  e.addIssue(mkIssue(9, "u"));
  out.push(e.message, sib.message, sib.flatten(), Object.keys(sib));
  emit("D5", { ok: 1 }, out);
});

// E1: many errors, interleaved reads, no cross-instance leakage
await check("E1", () => {
  const errs: any[] = [];
  const handles: any[] = [];
  for (let i = 0; i < 6; i++) {
    const e: any = i % 2 ? new z.ZodError(mkIssues(3 + i * 7, "e" + i)) : (z.safeParse(arrSchema, arrInput(2 + i * 5)) as any).error;
    errs.push(e);
    handles.push(e.format);
  }
  const order = [4, 1, 5, 0, 3, 2, 3, 0];
  let mismatches = 0;
  const outs: unknown[] = [];
  for (const k of order) {
    const e = errs[k];
    if (e.message !== refMessage(e.issues)) mismatches++;
    if (String(e) !== e.message) mismatches++;
    const f = handles[k]();
    if (origStringify(f) !== origStringify(e.format())) mismatches++;
    outs.push(e.message.length, origStringify(f));
  }
  errs[2].addIssue(mkIssue(0, "late"));
  for (const e of errs) if (e.message !== refMessage(e.issues)) mismatches++;
  emit("E1", { mismatches }, outs);
});

// E2: full cycles return to the same work profile
await check("E2", () => {
  const perRound: number[] = [];
  const msgs: string[] = [];
  for (let round = 0; round < 3; round++) {
    const s = snap();
    const e: any = z.safeParse(arrSchema, arrInput(13)).error;
    e.message; e.message; String(e);
    for (let i = 0; i < 4; i++) e.addIssue(mkIssue(i, "r" + round));
    e.message; e.toString()
    e.message = "x";
    e.message;
    e.addIssues([mkIssue(7, "r"), mkIssue(8, "r")]);
    msgs.push(e.message);
    e.message;
    perRound.push(since(s).r);
  }
  emit("E2", { renders_total: perRound.reduce((a, b) => a + b, 0), rounds_equal: perRound.every((x) => x === perRound[0]) ? 1 : 0 }, msgs);
});

// E3: dropped errors and their issues are collectable
await check("E3", async () => {
  const gc: any = (globalThis as any).gc;
  if (typeof gc !== "function") throw new Error("gc unavailable");
  const refs: WeakRef<object>[] = [];
  (function make() {
    for (let i = 0; i < 6; i++) {
      const e: any = i % 2 ? new z.ZodError(mkIssues(40, "g" + i)) : (z.safeParse(arrSchema, arrInput(40)) as any).error;
      e.format; e.message;
      refs.push(new WeakRef(e.issues), new WeakRef(e));
    }
  })();
  for (let i = 0; i < 5; i++) {
    await new Promise((r) => setTimeout(r, 5));
    gc();
  }
  const alive = refs.filter((r) => r.deref() !== undefined).length;
  emit("E3", { alive, total: refs.length });
});

// F1: generated corpus (varied content, unicode, bigint)
await check("F1", () => {
  let seed = 12345;
  const rnd = (n: number) => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed % n;
  };
  const words = ["α", "日本語", "😀", "a\"b", "line\nbreak", "ünï", "", "x/y", " ", "toString", "__proto__"];
  const msgs: string[] = [];
  for (let t = 0; t < 30; t++) {
    const n = rnd(25);
    const issues = Array.from({ length: n }, (_, i) => ({
      code: "custom",
      path: Array.from({ length: rnd(4) }, () => (rnd(2) ? rnd(100) : words[rnd(words.length)])),
      message: words[rnd(words.length)] + rnd(1000),
      params: { big: BigInt(rnd(1e6)), w: words[rnd(words.length)], nested: [{ v: rnd(9) }] },
    }));
    const e: any = t % 3 === 0 ? new z.ZodError(issues) : t % 3 === 1 ? new z.ZodRealError(issues) : new z.core.$ZodRealError(issues);
    msgs.push(e.message);
    if (t % 3 !== 2) {
      e.addIssue({ code: "custom", path: [t], message: "late" + t });
      msgs.push(e.message);
    }
  }
  emit("F1", { messages: msgs.length }, msgs);
});

// F2: object shapes at odd sizes
await check("F2", () => {
  lateRead(z.safeParse(z.object({ a: plainItem(), b: plainItem() }), { a: 1, b: 2 }).error);
  let cr = 0, ct = 0, own = 0;
  const msgs: string[] = [];
  for (const n of [2, 3, 5, 127, 1021]) {
    const sch = objSchema(n);
    const inp = objInput(n);
    const s = snap();
    const e: any = z.safeParse(sch, inp).error;
    const d = since(s);
    cr += d.r;
    ct += d.t;
    own = Math.max(own, ownCount(e));
    msgs.push(sha(e.message));
  }
  emit("F2", { construct_renders: cr, construct_touches: ct, own_max: own }, msgs);
});

// F3: same length, different content; same input twice
await check("F3", () => {
  const a: any = z.safeParse(arrSchema, [1, 2, 3, 4, 5, 6, 7]).error;
  const b: any = z.safeParse(arrSchema, [11, 12, 13, 14, 15, 16, 17]).error;
  const c: any = z.safeParse(arrSchema, [1, 2, 3, 4, 5, 6, 7]).error;
  const out: unknown[] = [a.message === b.message, a.message === c.message, a !== c, a.issues !== c.issues];
  a.addIssue(mkIssue(0, "only-a"));
  out.push(a.message === c.message, c.issues.length, a.message.length > c.message.length, c.message === refMessage(c.issues));
  const x: any = new z.ZodError(mkIssues(5, "p"));
  const y: any = new z.ZodError(mkIssues(5, "q"));
  out.push(x.message === y.message, x.message.includes('"p"'), y.message.includes('"q"'));
  emit("F3", { ok: 1 }, [out, a.message, b.message, x.message, y.message]);
});

// D2 (last: a faulty implementation could pollute shared prototypes): foreign objects
await check("D2", () => {
  class Foo extends Error {}
  const snapProto = (o: object) => origStringify(Reflect.ownKeys(o).map((k) => [String(k), Object.getOwnPropertyDescriptor(o, k)?.enumerable, typeof Object.getOwnPropertyDescriptor(o, k)?.get]));
  const before = [Object.prototype, Error.prototype, Foo.prototype, Object.getPrototypeOf(Foo.prototype)].map(snapProto);
  const issues = mkIssues(4, "f");
  const plain: any = {};
  z.ZodError.init(plain, issues);
  const plain2: any = {};
  z.core.$ZodError.init(plain2, issues);
  const err: any = new Error("native");
  z.ZodError.init(err, issues);
  const foo: any = new Foo("foo");
  z.ZodError.init(foo, issues);
  const nul: any = Object.create(null);
  z.ZodError.init(nul, issues);
  const sib: any = new Foo("sibling");
  const after = [Object.prototype, Error.prototype, Foo.prototype, Object.getPrototypeOf(Foo.prototype)].map(snapProto);
  let changed = 0;
  before.forEach((b, i) => { if (b !== after[i]) changed++; });
  const out: unknown[] = [
    ({} as any).toString(), String(new Error("e")), String(sib), "format" in sib, "isEmpty" in sib, ({} as any).format, typeof (Object.prototype as any).addIssue,
    plain.toString() === plain.message, err.toString() === err.message, foo.toString() === foo.message,
    plain.flatten().formErrors.length, plain.isEmpty, foo.isEmpty, (() => { const { format } = err; return origStringify(format()); })(),
    typeof plain2.flatten, typeof nul.format, nul.isEmpty,
    Reflect.ownKeys(plain).length > 5,
  ];
  emit("D2", { prototypes_changed: changed }, out);
});

// G2 is emitted by runner_entry.sh (pristine test slice)
