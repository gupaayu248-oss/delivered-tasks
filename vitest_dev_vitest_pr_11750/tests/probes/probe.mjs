import { createHash } from 'node:crypto'
import { close as closeInspector, open as openInspector } from 'node:inspector'
import { existsSync, mkdirSync, readFileSync, rmSync, symlinkSync, utimesSync, writeFileSync, writeSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const { createVitest } = await import(pathToFileURL(join(process.env.SRC, 'packages/vitest/dist/node.js')).href)
const root = join(process.env.OUT, 'fixtures')
const output = process.env.PROBE_OUTPUT || resolve('.perf-probe-output')
mkdirSync(root, { recursive: true })
mkdirSync(output, { recursive: true })
if (!existsSync(join(root, 'node_modules'))) symlinkSync(join(process.env.SRC, 'node_modules'), join(root, 'node_modules'), 'dir')

// Characters of every inline source-map payload in a piece of compiled code, whatever the data URL's MIME type,
// charset or other parameters are.
const PAYLOAD = 'sourceMapping' + 'URL=data:[^,\\s\'"]*,([^\\s\'"]+)'
const inlinePayload = text => [...text.matchAll(new RegExp(PAYLOAD, 'g'))].reduce((n, m) => n + m[1].length, 0)

function digest(value) {
  return `sha256:${createHash('sha256').update(JSON.stringify(value)).digest('hex')}`
}

function makeFixture(name, size, order = 'forward', failure = false, missing = false, marker = false) {
  const dir = join(root, name)
  rmSync(dir, { recursive: true, force: true })
  mkdirSync(dir, { recursive: true })
  const indices = Array.from({ length: size }, (_, i) => i)
  if (order === 'reverse') indices.reverse()
  if (order === 'shuffle') indices.sort((a, b) => ((a * 17) % size) - ((b * 17) % size))
  const source = indices.map((i) => `export const value${i}: number = ${i}`).join('\n')
  writeFileSync(join(dir, 'values.ts'), `${source}\n${marker ? "export const marker = '\\n//# vitestSourceMap=not-a-cache-record'\n" : ''}`)
  writeFileSync(join(dir, 'server.ts'), `import { value0 } from './values'\nexport function compute() { return value0 + ${size} }\n`)
  const test = `
import { expect, test } from 'vitest'
import * as values from './values'
${missing ? "import './missing'" : ''}
import { Session } from 'node:inspector/promises'
import { writeFileSync } from 'node:fs'

test('values and mapping', async () => {
  const session = new Session()
  session.connect()
  const scripts = []
  session.on('Debugger.scriptParsed', ({ params }) => scripts.push(params))
  await session.post('Debugger.enable')
  // scripts are matched by their path alone (no query or fragment) and must hold the module's own code
  const path = url => url.split('?')[0].split('#')[0]
  const inline = text => [...text.matchAll(new RegExp('sourceMapping' + ${JSON.stringify(PAYLOAD.slice('sourceMapping'.length))}, 'g'))].reduce((n, m) => n + m[1].length, 0)
  const load = async (name, content) => {
    const found = []
    for (const script of scripts.filter(s => path(s.url).endsWith('/' + name))) {
      const { scriptSource } = await session.post('Debugger.getScriptSource', { scriptId: script.scriptId })
      if (scriptSource.includes(content)) found.push({ script, source: scriptSource })
    }
    found.sort((a, b) => b.source.length - a.source.length)
    return { script: found[0]?.script, source: found[0]?.source || '', inline: found.reduce((n, f) => n + inline(f.source), 0) }
  }
  const main = await load('module.test.ts', 'values and mapping')
  const dep = await load('values.ts', 'value${size - 1}')
  const script = main.script
  const dependency = dep.script
  const scriptSource = main.source
  const dependencySource = dep.source
  session.disconnect()
  const keys = Object.keys(values).filter(k => k.startsWith('value')).sort()
  const sum = keys.reduce((n, k) => n + values[k], 0)
  const data = { sourceMapURL: script?.sourceMapURL || '', dependencyMapURL: dependency?.sourceMapURL || '', scriptSourceLength: scriptSource.length, dependencySourceLength: dependencySource.length, scriptInlineChars: main.inline, dependencyInlineChars: dep.inline, sum, keys }
  writeFileSync(process.env.PROBE_RESULT_FILE, JSON.stringify(data))
  expect(sum).toBe(${size * (size - 1) / 2})
})
${failure ? "test('mapped failure', () => { throw new Error('probe-failure') })" : ''}
`
  const file = join(dir, 'module.test.ts')
  writeFileSync(file, test)
  return { dir, file }
}

async function runCase(name, { pool = 'threads', size = 17, order = 'forward', cache = false, debuggerOpen = false, fixtureName = name, reuse = false, failure = false, missing = false, resolveMissing = false, editFailure = false, marker = false, serverRunner = false } = {}) {
  const { dir, file } = reuse ? { dir: join(root, fixtureName), file: join(root, fixtureName, 'module.test.ts') } : makeFixture(fixtureName, size, order, failure, missing, marker)
  if (resolveMissing) writeFileSync(join(dir, 'missing.ts'), 'export const recovered = true\n')
  if (editFailure) {
    writeFileSync(file, readFileSync(file, 'utf8').replace("throw new Error('probe-failure')", "\n\nthrow new Error('probe-failure')"))
    utimesSync(file, new Date(2000000000), new Date(2000000000))
  }
  const resultFile = join(output, `${name}.json`)
  rmSync(resultFile, { force: true })
  process.env.PROBE_RESULT_FILE = resultFile
  if (debuggerOpen) openInspector(0)
  let state = 'missing'
  let errorKinds = []
  let caseErrors = []
  let moduleErrors = []
  let graph = null
  let dependencyGraph = null
  let server = null
  let ctx
  try {
    ctx = await createVitest('test', {
      root: dir,
      watch: false,
      maxWorkers: 1,
      pool,
      server: { fs: { allow: [dir, process.env.SRC] } },
      reporters: [{
        onTestCaseResult(testCase) {
          for (const error of testCase.result().errors || []) {
            const frame = error.stacks?.find(s => s.file?.endsWith('module.test.ts')) || error.stacks?.[0]
            caseErrors.push({ name: error.name || 'Error', message: (error.message || '').replaceAll(dir, '<root>'), line: frame?.line ?? null, column: frame?.column ?? null, file: frame?.file ? basename(frame.file) : null })
          }
        },
        onTestModuleEnd(testModule) {
          moduleErrors = testModule.errors().map(error => ({ name: error.name || 'Error', message: (error.message || '').replaceAll(dir, '<root>') }))
        },
        onTestRunEnd(_, errors, reason) { state = reason; errorKinds = errors.map(e => e?.name || 'Error') },
      }],
      fsModuleCache: cache,
      fsModuleCachePath: join(output, 'cache'),
    })
    const specs = await ctx.globTestSpecifications()
    await ctx.runTestSpecifications(specs, false)
    const node = ctx.getRootProject().vite.environments.ssr.moduleGraph.getModuleById(file)
    graph = node?.transformResult || null
    const dependencyNode = ctx.getRootProject().vite.environments.ssr.moduleGraph.getModuleById(join(dir, 'values.ts'))
    dependencyGraph = dependencyNode?.transformResult || null
    if (serverRunner) {
      const env = ctx.getRootProject().vite.environments.ssr
      const exports = await env.runner.import('./server.ts')
      const evaluated = env.runner.evaluatedModules.getModuleById(join(dir, 'server.ts'))
      const serverCode = evaluated?.meta?.code || ''
      server = { value: exports.compute(), codeChars: serverCode.length, inlineChars: serverCode.includes('compute') ? inlinePayload(serverCode) : -1 }
    }
  }
  catch (error) {
    errorKinds = [error?.name || 'Error']
    state = 'error'
  }
  finally {
    if (ctx) await ctx.close()
    if (debuggerOpen) closeInspector()
  }
  const reported = existsSync(resultFile) ? JSON.parse(readFileSync(resultFile, 'utf8')) : null
  const code = graph?.code || ''
  const map = graph?.map
  const result = {
    check_id: ({ threads_17: 'A1', forks_17: 'A2', vmThreads_17: 'A3', vmForks_17: 'A4', threads_31: 'A5', threads_64: 'C1', debug_threads: 'F1', cache_first: 'E1', cache_second: 'E2', server_17: 'B4', mapped_error: 'D1', missing_first: 'D3', missing_second: 'D4', edit_first: 'E4', edit_second: 'E5', marker_19: 'F3' })[name],
    status: state === (failure || (missing && !resolveMissing) ? 'failed' : 'passed') ? 'ok' : 'error',
    counters: {
      gi: inlinePayload(code),
      gc: code.length,
      si: reported?.scriptInlineChars ?? -1,
      sc: reported?.scriptSourceLength ?? -1,
      sm: reported?.sourceMapURL.length ?? -1,
      di: reported?.dependencyInlineChars ?? -1,
      dc: reported?.dependencySourceLength ?? -1,
      ms: Array.isArray(map?.sources) ? map.sources.length : -1,
      dms: Array.isArray(dependencyGraph?.map?.sources) ? dependencyGraph.map.sources.length : -1,
      n: reported?.keys.length ?? -1,
      svi: server?.inlineChars ?? -1,
      sv: server?.value ?? -1,
    },
    digest: reported ? digest({ sum: reported.sum, keys: reported.keys, source: basename(file) }) : null,
    error_kind: caseErrors[0]?.name || moduleErrors[0]?.name || errorKinds[0] || null,
  }
  if (debuggerOpen) {
    let mapValid = false
    try {
      const encoded = reported?.sourceMapURL.split('base64,')[1]
      const parsed = JSON.parse(Buffer.from(encoded, 'base64').toString('utf8'))
      mapValid = parsed.version === 3 && Array.isArray(parsed.sources) && parsed.sources.some(source => source.endsWith('module.test.ts'))
    }
    catch {}
    result.counters.mv = mapValid
  }
  if (caseErrors[0]) result.frame = caseErrors[0]
  if (moduleErrors[0] || caseErrors[0]) result.error_message = moduleErrors[0]?.message || caseErrors[0]?.message
  return result
}

const cases = [
  ['threads_17', { pool: 'threads', size: 17 }],
  ['forks_17', { pool: 'forks', size: 17 }],
  ['vmThreads_17', { pool: 'vmThreads', size: 17 }],
  ['vmForks_17', { pool: 'vmForks', size: 17 }],
  ['threads_31', { pool: 'threads', size: 31, order: 'reverse' }],
  ['threads_64', { pool: 'threads', size: 64, order: 'shuffle' }],
  ['debug_threads', { pool: 'threads', size: 19, debuggerOpen: true }],
  ['cache_first', { pool: 'threads', size: 23, cache: true, fixtureName: 'cache_shared' }],
  ['cache_second', { pool: 'threads', size: 23, cache: true, fixtureName: 'cache_shared', reuse: true }],
  ['server_17', { pool: 'threads', size: 17, serverRunner: true }],
  ['mapped_error', { pool: 'threads', size: 19, failure: true }],
  ['missing_first', { pool: 'threads', size: 13, missing: true, fixtureName: 'retry_shared', cache: true }],
  ['missing_second', { pool: 'threads', size: 13, missing: true, fixtureName: 'retry_shared', cache: true, reuse: true, resolveMissing: true }],
  ['edit_first', { pool: 'threads', size: 11, failure: true, fixtureName: 'edit_shared', cache: true }],
  ['edit_second', { pool: 'threads', size: 11, failure: true, fixtureName: 'edit_shared', cache: true, reuse: true, editFailure: true }],
  ['marker_19', { pool: 'threads', size: 19, marker: true }],
]

const companionChecks = {
  threads_17: ['B1'],
  forks_17: ['B2'],
  threads_31: ['C2'],
  threads_64: ['C3'],
  cache_first: ['F2'],
  cache_second: ['B3', 'E3'],
}
// Single-check re-run (added in the v5 conversion): PROBE_ONLY="<check ids>" runs only the cases that produce those
// checks, plus the cases they build on (shared fixtures and caches, or the debugger session F2 follows), and prints
// only the requested lines. Without PROBE_ONLY every case runs and every line is printed, exactly as before.
const mainCheck = { threads_17: 'A1', forks_17: 'A2', vmThreads_17: 'A3', vmForks_17: 'A4', threads_31: 'A5', threads_64: 'C1', debug_threads: 'F1', cache_first: 'E1', cache_second: 'E2', server_17: 'B4', mapped_error: 'D1', missing_first: 'D3', missing_second: 'D4', edit_first: 'E4', edit_second: 'E5', marker_19: 'F3' }
const prerequisites = { cache_second: ['cache_first'], missing_second: ['missing_first'], edit_second: ['edit_first'], cache_first: ['debug_threads'] }
const only = (process.env.PROBE_ONLY || '').split(/[\s,]+/).filter(Boolean)
const wanted = new Set()
if (only.length) {
  const add = (name) => { if (!wanted.has(name)) { wanted.add(name); for (const p of prerequisites[name] || []) add(p) } }
  for (const [name] of cases) {
    if ([mainCheck[name], ...(companionChecks[name] || [])].some(id => only.includes(id))) add(name)
  }
}
const emit = (line) => { if (!only.length || only.includes(line.check_id)) writeSync(3, `${JSON.stringify(line)}\n`) }

for (const [name, options] of cases) {
  if (only.length && !wanted.has(name)) continue
  const result = await runCase(name, options)
  emit(result)
  for (const check_id of companionChecks[name] || []) {
    emit({ ...result, check_id })
  }
}
