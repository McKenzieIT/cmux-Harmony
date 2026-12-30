#!/usr/bin/env node
'use strict';
// Checks the native app's string resources before a build: every string the
// code asks for exists in base, zh_CN and en_US; the three files carry the same
// keys; and a string's %d / %s placeholders match across languages, so a
// translated message never runs out of arguments (or shows a stray "%s").
//
//   node scripts/check-strings.js         (scripts/ci.sh runs it)
//   CMUX_SKIP_STRING_CHECK=1              # skip, e.g. outside the repository
const fs = require('fs');
const path = require('path');

const repo = path.resolve(__dirname, '..');
const resDir = path.join(repo, 'entry', 'src', 'main', 'resources');
const srcDir = path.join(repo, 'entry', 'src', 'main', 'ets');
const LOCALES = ['base', 'zh_CN', 'en_US'];
const PLACEHOLDER = /%[ds]/g;
const failures = [];
const fail = (msg) => failures.push(msg);

if (process.env.CMUX_SKIP_STRING_CHECK === '1') {
  console.log('string check skipped (CMUX_SKIP_STRING_CHECK=1)');
  process.exit(0);
}

// ---------------------------------------------------------------- read resources

/** Parses one string.json into a Map; duplicates are an error. */
function readStrings(locale) {
  const file = path.join(resDir, locale, 'element', 'string.json');
  let parsed;
  try {
    parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (e) {
    fail(locale + '/element/string.json: ' + e.message);
    return new Map();
  }
  const out = new Map();
  for (const entry of parsed.string || []) {
    if (typeof entry.name !== 'string' || entry.name === '') {
      fail(locale + ': an entry has no name: ' + JSON.stringify(entry));
      continue;
    }
    if (out.has(entry.name)) {
      fail(locale + ': duplicate string ' + entry.name);
      continue;
    }
    if (typeof entry.value !== 'string' || entry.value.trim() === '') {
      fail(locale + ': string ' + entry.name + ' has no value');
      continue;
    }
    out.set(entry.name, entry.value);
  }
  return out;
}

// ---------------------------------------------------------------- find usages

function* walk(dir) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      yield* walk(full);
    } else if (entry.name.endsWith('.ets')) {
      yield full;
    }
  }
}

/**
 * Maps string name -> sorted list of the files that ask for it. A name picked at
 * runtime (RES.string(cond ? 'a' : 'b')) is a quoted literal like any other, so
 * the second pass counts every quoted literal that happens to be a string name.
 */
function findUsages(names) {
  const used = new Map();
  const use = (name, file) => {
    const list = used.get(name) || [];
    if (!list.includes(file)) {
      list.push(file);
    }
    used.set(name, list);
  };
  const forms = [
    /\$r\(\s*'app\.string\.([A-Za-z0-9_]+)'/g, // UI code
    /RES\.string\(\s*'([A-Za-z0-9_]+)'/g, // stores and services
    /'([A-Za-z0-9_]+)'/g // any quoted name (covers the dynamic case)
  ];
  const onlyKnown = (name) => names.has(name);
  for (const file of walk(srcDir)) {
    const text = fs.readFileSync(file, 'utf8');
    const rel = path.relative(repo, file).split(path.sep).join('/');
    for (const re of forms) {
      for (const m of text.matchAll(re)) {
        if (re === forms[2] && !onlyKnown(m[1])) {
          continue;
        }
        use(m[1], rel);
      }
    }
  }
  // The module and app profiles ask for strings by name too ($string:label).
  for (const rel of ['entry/src/main/module.json5', 'AppScope/app.json5']) {
    const text = fs.readFileSync(path.join(repo, rel), 'utf8');
    for (const m of text.matchAll(/\$string:([A-Za-z0-9_]+)/g)) {
      if (onlyKnown(m[1])) {
        use(m[1], rel);
      }
    }
  }
  return used;
}

// ---------------------------------------------------------------- check

const tables = new Map(LOCALES.map((l) => [l, readStrings(l)]));
const used = findUsages(new Set(tables.get('base').keys()));

for (const locale of LOCALES) {
  for (const [name, files] of used) {
    if (!tables.get(locale).has(name)) {
      fail(locale + ': missing string "' + name + '" used in ' + files.join(', '));
    }
  }
}

const base = tables.get('base');
for (const locale of LOCALES.slice(1)) {
  const table = tables.get(locale);
  for (const name of base.keys()) {
    if (!table.has(name)) {
      fail(locale + ': missing string "' + name + '" (present in base)');
    }
  }
  for (const name of table.keys()) {
    if (!base.has(name)) {
      fail(locale + ': string "' + name + '" is not in base');
    }
  }
}

/** Placeholder signature: "%d … %s" becomes "ds", ignoring anything else. */
const signature = (text) => (text.match(PLACEHOLDER) || []).join('');
for (const [name, value] of base) {
  const want = signature(value);
  for (const locale of LOCALES.slice(1)) {
    const got = signature(tables.get(locale).get(name) || '');
    if (got !== want) {
      fail(name + ': placeholders differ between base (' + (want || 'none') + ') and ' + locale + ' (' + (got || 'none') + ')');
    }
  }
}

// Strings nobody asks for are not wrong (some may be used by name from the
// system), but they are worth knowing about.
const unused = [...base.keys()].filter((name) => !used.has(name));

if (failures.length) {
  console.error('string resources:');
  for (const f of failures) {
    console.error('  FAIL ' + f);
  }
  console.error(failures.length + ' problem(s)');
  process.exit(1);
}
console.log('string resources: ' + base.size + ' strings in ' + LOCALES.length + ' locales, ' + used.size + ' used' +
  (unused.length ? '; not referenced in code: ' + unused.join(', ') : ''));
