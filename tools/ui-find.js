#!/usr/bin/env node
'use strict';
// Finds widgets in a uitest layout dump and prints where to tap.
//
//   hdc shell uitest dumpLayout -p /data/local/tmp/l.json
//   hdc file recv /data/local/tmp/l.json layout.json
//   node tools/ui-find.js layout.json 网关重构            # by visible text (substring)
//   node tools/ui-find.js layout.json --id NavdestinationField__BackButton
//   node tools/ui-find.js layout.json --type Button         # every widget of a type
//
// Coordinates are the screen's physical pixels, which is what
// `uitest uiInput click x y` wants; the last line is "x y" of the first match
// so a script can read it. Screenshots may be scaled: never convert by eye.
const fs = require('fs');

const [file, ...args] = process.argv.slice(2);
if (!file || args.length === 0) {
  console.error('usage: node tools/ui-find.js <layout.json> <text> | --id <id> | --type <type> [--all] [--clickable]');
  process.exit(2);
}
const all = args.includes('--all');
const clickableOnly = args.includes('--clickable');
const value = (flag) => {
  const i = args.indexOf(flag);
  return i >= 0 ? args[i + 1] : null;
};
const wantText = args[0].startsWith('--') ? null : args[0];
const wantId = value('--id');
const wantType = value('--type');

const root = JSON.parse(fs.readFileSync(file, 'utf8'));
const found = [];
(function walk(node) {
  const a = node.attributes || {};
  const bounds = /^\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]$/.exec(a.bounds || '');
  const hit = (wantText && typeof a.text === 'string' && a.text.includes(wantText)) ||
    (wantId && a.id === wantId) ||
    (wantType && a.type === wantType);
  if (hit && bounds && (!clickableOnly || a.clickable === 'true')) {
    found.push({ text: a.text || '', id: a.id || '', type: a.type, clickable: a.clickable,
      x1: +bounds[1], y1: +bounds[2], x2: +bounds[3], y2: +bounds[4] });
  }
  for (const c of node.children || []) walk(c);
})(root);

for (const f of found.slice(0, all ? undefined : 10)) {
  console.log(`${f.type}${f.id ? '#' + f.id : ''} ${JSON.stringify(f.text)} clickable=${f.clickable} [${f.x1},${f.y1}][${f.x2},${f.y2}]`);
}
if (found.length === 0) {
  console.error('not found');
  process.exit(1);
}
const f = found[0];
console.log(Math.round((f.x1 + f.x2) / 2) + ' ' + Math.round((f.y1 + f.y2) / 2));
