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
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const repo = path.resolve(__dirname, '..');
const mainSrc = path.join(repo, 'entry', 'src', 'main', 'ets');
const testSrc = path.join(repo, 'entry', 'src', 'test');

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
  if (e && e.message !== '__abort__') {
    console.error(e);
    process.exitCode = 2;
  }
} finally {
  // The async run above may still be going; clean up when the process exits.
  process.on('exit', () => fs.rmSync(work, { recursive: true, force: true }));
}
