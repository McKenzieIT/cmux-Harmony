#!/usr/bin/env node
'use strict';
// Runs the native app's unit tests under Node.
//
// DevEco's own build (scripts/test.sh, task UnitTestBuild) proves that the
// sources and the tests compile with the real ArkTS compiler. This runner
// additionally *executes* the tests that need no UI: it copies the .ets
// sources as TypeScript, declares the few HarmonyOS kit members they import,
// transpiles with DevEco's bundled TypeScript compiler and runs the
// hypium-style tests.
//
//   node tools/run-native-tests.js       (needs DEVECO_CLI_STUDIO_PATH)
//   node tools/run-native-tests.js --capture FILE
//
// --capture skips the unit tests and instead runs the native app's decoders
// over frames recorded from a real cmux by tools/live-probe.js --capture,
// checking them against the web client's decoders (proto.js) on the same
// frames: the two are meant to be mirrors.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const repo = path.resolve(__dirname, '..');
const mainSrc = path.join(repo, 'entry', 'src', 'main', 'ets');
const testSrc = path.join(repo, 'entry', 'src', 'test');

const captureArg = process.argv.indexOf('--capture');
const captureFile = captureArg >= 0 ? process.argv[captureArg + 1] : '';
if (captureArg >= 0 && !captureFile) {
  console.error('--capture needs a file written by tools/live-probe.js --capture');
  process.exit(2);
}

function findTsc() {
  if (process.env.CMUX_TSC) return process.env.CMUX_TSC;
  const studio = process.env.DEVECO_CLI_STUDIO_PATH || '';
  const found = path.join(studio, 'tools', 'hvigor', 'hvigor', 'node_modules', 'typescript', 'bin', 'tsc');
  if (!studio || !fs.existsSync(found)) {
    console.error('TypeScript compiler not found; set DEVECO_CLI_STUDIO_PATH (the DevEco Studio folder) or CMUX_TSC');
    process.exit(2);
  }
  return found;
}

// UI files need the ArkUI runtime and nothing under test imports them.
const UI_DIRS = ['pages', 'view', 'component', 'entryability'];
const isUiFile = (file) => path.relative(mainSrc, file).split(path.sep).some((part) => UI_DIRS.includes(part));

const KIT_TYPES = {
  '@kit.PerformanceAnalysisKit': 'export namespace hilog { export function debug(...a: any[]): void; export function info(...a: any[]): void; export function warn(...a: any[]): void; export function error(...a: any[]): void; }',
  '@kit.BasicServicesKit': 'export class BusinessError extends Error { code: number = 0; }',
  '@kit.NetworkKit': 'export namespace webSocket { export function createWebSocket(): any; }',
  '@kit.ArkTS': 'export namespace util { export class TextEncoder { encodeInto(input?: string): Uint8Array; } export class TextDecoder { decodeToString(input: Uint8Array): string; static create(encoding?: string): TextDecoder; } }',
  '@kit.ArkData': 'export namespace preferences { export function getPreferencesSync(...a: any[]): any; }',
  '@kit.AssetStoreKit': 'export namespace asset { export type Value = boolean | number | Uint8Array; export type AssetMap = Map<Tag, Value>; export enum Tag { ALIAS = 1, SECRET = 2, RETURN_TYPE = 3, ACCESSIBILITY = 4 } export enum ReturnType { ALL = 0 } export enum Accessibility { DEVICE_FIRST_UNLOCKED = 1 } export function addSync(a: AssetMap): void; export function updateSync(q: AssetMap, a: AssetMap): void; export function querySync(q: AssetMap): Array<AssetMap>; export function removeSync(q: AssetMap): void; }',
  '@kit.AbilityKit': 'export namespace common { export type Context = any; export interface Want { uri?: string; } }',
  '@kit.LocalizationKit': 'export namespace resourceManager { export interface ResourceManager { getStringByNameSync(name: string, ...a: any[]): string; } }',
};

const HYPium = `
const suites = [];
let current = null;
function describe(name, fn) { const s = { name, tests: [] }; suites.push(s); const prev = current; current = s; fn(); current = prev; }
function it(name, level, fn) { if (!current) throw new Error('it() outside describe()'); current.tests.push({ name, fn }); }
function expect(actual) {
  const check = (pass, message) => { if (!pass) throw new Error(message + ' (actual: ' + JSON.stringify(actual) + ')'); };
  return {
    assertEqual(expected) { check(Object.is(actual, expected) || actual === expected, 'expected ' + JSON.stringify(expected)); return this; },
    assertTrue() { check(actual === true, 'expected true'); return this; },
    assertFalse() { check(actual === false, 'expected false'); return this; },
    assertNull() { check(actual === null || actual === undefined, 'expected null'); return this; },
  };
}
module.exports = { describe, it, expect, __suites: suites };
`;

function copyAsTs(from, to) {
  fs.mkdirSync(path.dirname(to), { recursive: true });
  fs.copyFileSync(from, to);
}

// ------------------------------------------------------------- --capture

let captureProblems = 0;

/** Runs the ArkTS decoders (transpiled into outDir) over recorded frames and compares with proto.js. */
function decodeCapture(outDir) {
  const P = require(path.join(repo, 'gateway', 'internal', 'web', 'static', 'proto.js'));
  const protocol = require(path.join(outDir, 'model', 'CmuxProtocol.js'));
  const { GridModel, ApplyResult } = require(path.join(outDir, 'core', 'terminal', 'GridModel.js'));
  const { spanWidth } = require(path.join(outDir, 'core', 'terminal', 'Cluster.js'));
  const capture = JSON.parse(fs.readFileSync(captureFile, 'utf8'));
  const frames = capture.frames || {};
  const say = (ok, msg) => { if (!ok) captureProblems++; console.log('  ' + (ok ? 'OK   ' : 'FAIL ') + msg); };
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const pick = (o, keys) => { const r = {}; for (const k of keys) r[k] = o[k]; return r; };
  console.log('capture from ' + capture.meta.host + ' at ' + capture.meta.at);

  // hello / host status
  const hello = frames.hello ? P.decodeGateway(frames.hello) : null;
  const helloHost = hello && hello.upstream ? protocol.decodeHostStatus(hello.upstream.hostStatus) : null;
  const webHelloHost = hello && hello.upstream ? P.decodeHostStatus(hello.upstream.hostStatus) : null;
  say(!!hello && hello.event === 'hello', 'hello frame decodes (gateway ' + (frames.hello.data || {}).gateway_version + ')');
  say(same(helloHost, webHelloHost), 'hello host_status: ArkTS and web decode identically (' + (helloHost ? helloHost.capabilities.length : 0) + ' capabilities)');

  if (frames.host_status) {
    const a = protocol.decodeHostStatus(frames.host_status);
    const b = P.decodeHostStatus(frames.host_status);
    say(same(a, b), 'mobile.host.status: ' + a.workspaceCount + ' workspaces, fidelity ' + a.terminalFidelity);
  }

  if (frames.workspace_list) {
    const a = protocol.decodeWorkspaceList(frames.workspace_list);
    const b = P.decodeWorkspaceList(frames.workspace_list);
    const WS = ['id', 'title', 'isSelected', 'isPinned', 'hasUnread', 'unreadCount', 'lastActivityAt', 'preview', 'currentDirectory', 'groupId', 'terminals'];
    const sameWs = a.workspaces.length === b.workspaces.length && a.workspaces.every((w, i) => same(pick(w, WS), pick(b.workspaces[i], WS)));
    const sameGroups = same(a.groups, b.groups);
    say(sameWs && sameGroups, 'mobile.workspace.list: ' + a.workspaces.length + ' workspaces (' + a.workspaces.reduce((n, w) => n + w.terminals.length, 0) + ' terminals, ' + a.workspaces.filter((w) => w.terminals.some((t) => t.isFocused)).length + ' with a focused one), ' + a.groups.length + ' groups');
    const primary = a.workspaces.filter((w) => protocol.primaryTerminal(w) !== null).length;
    say(primary === a.workspaces.filter((w) => w.terminals.length > 0).length, 'primaryTerminal resolves for every workspace that has a terminal (' + primary + ')');
    // The grouped list is projected by a mirror on each side; with no local
    // decisions every group follows the Mac's own collapse state.
    const { projectWorkspaceSections } = require(path.join(outDir, 'model', 'WorkspaceSections.js'));
    const undecided = new Map();
    const sa = projectWorkspaceSections(a.workspaces, a.groups, undecided);
    const sb = P.projectWorkspaceSections(b.workspaces, b.groups, undecided);
    const headers = sa.filter((s) => s.kind === 'group').length;
    say(same(sa, sb), 'grouped list: ' + headers + ' header(s), ' + (sa.length - headers) + ' rows (' + sa.filter((s) => s.kind === 'workspace' && s.showDirectory).length + ' showing a directory); ArkTS and web project identically');
    // Search and filter are mirrored too: a query from the first workspace's
    // title and "unread only" narrow both ends the same way.
    const { filterWorkspaceSections } = require(path.join(outDir, 'model', 'WorkspaceSections.js'));
    const query = a.workspaces.length > 0 ? a.workspaces[0].title.substring(0, 2) : '';
    for (const filter of [{ query: query, unreadOnly: false }, { query: '', unreadOnly: true }]) {
      const fa = filterWorkspaceSections(a.workspaces, a.groups, filter);
      const fb = P.filterWorkspaceSections(b.workspaces, b.groups, filter);
      say(same(fa, fb), 'filter ' + JSON.stringify(filter) + ': ' + fa.length + ' row(s); ArkTS and web filter identically');
    }
  }

  for (const r of frames.replays || []) {
    const title = JSON.stringify(r.title || r.surface_id);
    if (!r.result || !r.result.render_grid) {
      say(r.error === null || r.error === undefined, 'replay ' + title + ': ok without a grid (terminal not ready) — handled, not an error');
      continue;
    }
    const a = protocol.decodeReplay(r.result);
    const b = P.decodeReplay(r.result);
    if (!a || !b) { say(false, 'replay ' + title + ': decoder returned null (ArkTS ' + !!a + ', web ' + !!b + ')'); continue; }
    const G = ['columns', 'rows', 'full', 'styles', 'rowSpans', 'clearedRows', 'cursor', 'renderEpoch', 'renderRevision', 'stateSeq', 'foreground', 'background', 'activeScreen', 'historyRows', 'scrollbackRows', 'scrollbackSpans'];
    const equal = same(pick(a, G), pick(b, G));
    const overflow = a.rowSpans.filter((s) => s.column + spanWidth(s.text) > a.columns || s.row >= a.rows).length;
    const m = new GridModel();
    const first = m.apply(a);
    const second = m.apply(protocol.decodeReplay(r.result));
    // A replay brings back no more history than it asked for: max_scrollback_rows
    // caps the scrollback rows (0 = the screen only); without it the terminal's
    // whole history may come.
    const maxRows = r.params && Number.isFinite(r.params.max_scrollback_rows) ? r.params.max_scrollback_rows : a.historyRows;
    const within = a.scrollbackRows <= maxRows;
    say(equal && overflow === 0 && first === ApplyResult.Changed && second === ApplyResult.Unchanged && within,
      'replay ' + title + ': ' + a.columns + 'x' + a.rows + ', ' + a.rowSpans.length + ' spans (' + overflow + ' outside), ' + a.styles.length + ' styles, ' + a.scrollbackRows + ' scrollback rows; ArkTS and web agree; GridModel ' + first + ' then ' + second);
  }

  if (frames.feed_list) {
    const a = protocol.decodeFeedList(frames.feed_list);
    const b = P.decodeFeedList(frames.feed_list);
    const F = ['id', 'kind', 'requestId', 'toolName', 'toolInput', 'workspaceId', 'surfaceId', 'questions', 'defaultMode', 'planSummary'];
    say(a.length === b.length && a.every((x, i) => same(pick(x, F), pick(b[i], F))), 'feed.list: ' + a.length + ' pending items decode identically');
  }

  const events = frames.events || [];
  if (events.length) {
    const decoded = events.filter((e) => e.type === 'event').map((e) => [protocol.decodeEvent(e), P.decodeEvent(e)]);
    say(decoded.every(([a, b]) => same(a, b)), 'events: ' + decoded.length + ' decode identically (' + (events.length - decoded.length) + ' other frames)');
  }
  console.log('\n' + (captureProblems ? captureProblems + ' problem(s)' : 'no problems'));
}

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'cmux-harmony-native-tests-'));
let exitCode = 1;
try {
  const src = path.join(work, 'src');
  const out = path.join(work, 'out');

  // 1. Sources, laid out as in the project so the tests' imports resolve unchanged.
  (function walk(dir) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        walk(full);
      } else if (entry.name.endsWith('.ets') && !isUiFile(full)) {
        copyAsTs(full, path.join(src, 'main', 'ets', path.relative(mainSrc, full)).replace(/\.ets$/, '.ts'));
      }
    }
  })(mainSrc);
  for (const entry of fs.readdirSync(testSrc)) {
    if (entry.endsWith('.ets')) {
      copyAsTs(path.join(testSrc, entry), path.join(src, 'test', entry).replace(/\.ets$/, '.ts'));
    }
  }

  // 2. Types for what the sources import: the kits, a few globals, hypium.
  const types = path.join(work, 'node_modules', '@types', 'cmux-stubs');
  fs.mkdirSync(types, { recursive: true });
  let declarations = 'declare function setTimeout(fn: () => void, ms: number): number;\n' +
    'declare function clearTimeout(id: number): void;\n' +
    'declare const ObservedV2: any;\ndeclare const Trace: any;\n' +
    "declare module '@ohos/hypium' {\n  export function describe(name: string, fn: () => void): void;\n" +
    '  export function it(name: string, level: number, fn: () => void | Promise<void>): void;\n' +
    '  export interface Expectation { assertEqual(expected: any): Expectation; assertTrue(): Expectation; assertFalse(): Expectation; assertNull(): Expectation; }\n' +
    '  export function expect(actual: any): Expectation;\n}\n';
  for (const [name, body] of Object.entries(KIT_TYPES)) {
    declarations += "declare module '" + name + "' {\n" + body + '\n}\n';
  }
  fs.writeFileSync(path.join(types, 'index.d.ts'), declarations);
  fs.writeFileSync(path.join(types, 'package.json'), JSON.stringify({ name: '@types/cmux-stubs', types: 'index.d.ts' }));
  const hypiumDir = path.join(work, 'node_modules', '@ohos', 'hypium');
  fs.mkdirSync(hypiumDir, { recursive: true });
  fs.writeFileSync(path.join(hypiumDir, 'index.js'), HYPium);

  // 3. Transpile with DevEco's TypeScript.
  const config = path.join(work, 'tsconfig.json');
  fs.writeFileSync(config, JSON.stringify({
    compilerOptions: {
      target: 'ES2020',
      module: 'CommonJS',
      moduleResolution: 'node',
      strict: true,
      noEmitOnError: false,
      skipLibCheck: true,
      experimentalDecorators: true,
      outDir: out,
      rootDir: src,
      typeRoots: [path.join(work, 'node_modules', '@types')],
      types: ['cmux-stubs'],
      lib: ['ES2020'],
    },
    include: [path.join(src, '**', '*.ts')],
  }));
  const tsc = findTsc();
  const compiled = spawnSync(process.execPath, [tsc, '-p', config], { encoding: 'utf8' });
  const errors = (compiled.stdout + compiled.stderr).split('\n').filter((line) => /error TS\d+/.test(line));
  // The stand-ins are looser than the real kits, so a few type errors in the
  // sources are expected; anything in the tests themselves is a real problem.
  const inTests = errors.filter((line) => /[\\/]src[\\/]test[\\/]/.test(line));
  if (compiled.status !== 0 && (inTests.length || !fs.existsSync(path.join(out, 'test', 'List.test.js')))) {
    console.error(errors.concat(inTests).join('\n') || 'transpiling failed');
    process.exitCode = compiled.status || 1;
    throw new Error('__abort__');
  }

  // 4. Run.
  if (captureFile) {
    decodeCapture(path.join(out, 'main', 'ets'));
    process.exitCode = captureProblems ? 1 : 0;
    throw new Error('__done__');
  }
  const Module = require('module');
  const originalResolve = Module._resolveFilename;
  Module._resolveFilename = function (request, ...rest) {
    return request === '@ohos/hypium' ? path.join(hypiumDir, 'index.js') : originalResolve.call(this, request, ...rest);
  };
  const hypium = require('@ohos/hypium');
  require(path.join(out, 'test', 'List.test.js')).default();

  (async () => {
    let passed = 0;
    let failed = 0;
    for (const suite of hypium.__suites) {
      for (const t of suite.tests) {
        try {
          await t.fn();
          passed++;
          console.log('  ok   ' + suite.name + ' > ' + t.name);
        } catch (e) {
          failed++;
          console.log('  FAIL ' + suite.name + ' > ' + t.name + '\n         ' + (e && e.message ? e.message : e));
        }
      }
    }
    console.log('\n' + passed + ' passed, ' + failed + ' failed');
    process.exitCode = failed ? 1 : 0;
  })().catch((e) => { console.error(e); process.exitCode = 2; });
} catch (e) {
  if (e && e.message !== '__abort__' && e && e.message !== '__done__') {
    console.error(e);
    process.exitCode = 2;
  }
} finally {
  // The async run above may still be going; clean up when the process exits.
  process.on('exit', () => fs.rmSync(work, { recursive: true, force: true }));
}
