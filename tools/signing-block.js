#!/usr/bin/env node
// Keeps the signing block of build-profile.json5 out of git while reusing it
// between builds.
//
// DevEco's `signature generate` makes a new certificate every time it runs,
// and the app's identity follows the certificate: the Asset Store, where the
// pairing token lives, belongs to one identity, so a phone is un-paired by
// every rebuild. So the block is generated once, saved under .sign/ (which
// git ignores) and injected into the committed profile for each build.
//
//   node tools/signing-block.js extract <generated profile> <block file>
//   node tools/signing-block.js inject <profile> <block file>
'use strict';

const fs = require('fs');

/** Offsets of the [ and ] of the signingConfigs array in a JSON5 profile. */
function signingArray(text) {
  const key = /["']?signingConfigs["']?\s*:\s*\[/.exec(text);
  if (key === null) {
    throw new Error('signingConfigs not found in the profile');
  }
  let depth = 0;
  let quote = null;
  for (let i = key.index + key[0].length - 1; i < text.length; i++) {
    const c = text[i];
    if (quote !== null) {
      if (c === '\\') {
        i++;
      } else if (c === quote) {
        quote = null;
      }
      continue;
    }
    if (c === '"' || c === "'") {
      quote = c;
    } else if (c === '[') {
      depth++;
    } else if (c === ']') {
      depth--;
      if (depth === 0) {
        return [key.index + key[0].length - 1, i];
      }
    }
  }
  throw new Error('unterminated signingConfigs array in the profile');
}

function read(path) {
  return fs.readFileSync(path, 'utf8');
}

const [command, profilePath, blockPath] = process.argv.slice(2);

if (command === 'extract') {
  const text = read(profilePath);
  const [start, end] = signingArray(text);
  const block = text.slice(start + 1, end).trim();
  if (block === '') {
    console.error('the profile has an empty signingConfigs array; run devecocli signature generate first');
    process.exit(1);
  }
  fs.writeFileSync(blockPath, block + '\n');
} else if (command === 'inject') {
  const text = read(profilePath);
  const block = read(blockPath).trim();
  const [start, end] = signingArray(text);
  const indent = /^ */.exec(text.slice(text.lastIndexOf('\n', start) + 1))[0];
  const body = block.split('\n').map((line) => (line.trim() === '' ? '' : indent + '  ' + line)).join('\n');
  fs.writeFileSync(profilePath, text.slice(0, start + 1) + '\n' + body + '\n' + indent + text.slice(end));
} else {
  console.error('usage: node tools/signing-block.js extract|inject <profile> <block file>');
  process.exit(2);
}
