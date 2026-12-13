#!/usr/bin/env node
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');

const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);

function merge(base, local) {
  if (Array.isArray(base) && Array.isArray(local)) return base.concat(local);
  if (!isObject(base) || !isObject(local)) return local;
  const result = Object.assign(Object.create(null), base);
  for (const [key, value] of Object.entries(local)) result[key] = merge(result[key], value);
  return result;
}

function main(args) {
  const usage = 'Usage: srt-settings [--print] [--trust-project-settings]';
  if (args.length === 1 && args[0] === '--help') {
    return process.stdout.write([
      usage,
      '',
      'By default, reads only ~/.srt-settings.json and prints the path to a temporary SRT settings file.',
      '',
      '  --print                   Print the merged settings as JSON without creating a file.',
      '  --trust-project-settings  Merge .srt-settings.json from the current directory.',
      '                            Project settings can expand permissions; use only after reviewing them.',
      '                            Pass this as the first argument to srt-pi as well.',
      '',
    ].join('\n'));
  }
  const options = new Set(args);
  if (options.size !== args.length || args.some(arg => arg !== '--print' && arg !== '--trust-project-settings')) {
    throw new Error(usage);
  }

  const name = '.srt-settings.json';
  const globalFile = path.join(os.homedir(), name);
  const files = new Set([globalFile]);
  if (options.has('--trust-project-settings')) files.add(path.resolve(name));
  let config;
  for (const file of files) {
    let text;
    try {
      text = fs.readFileSync(file, 'utf8');
    } catch (error) {
      if (error.code === 'ENOENT' && file !== globalFile) continue;
      throw error;
    }
    try {
      const data = JSON.parse(text.replace(/^\uFEFF/, ''));
      if (!isObject(data)) throw new Error('Expected a JSON object at the root');
      config = merge(config || {}, data);
    } catch (error) {
      throw new Error(`${file}: ${error.message}`);
    }
  }
  const json = JSON.stringify(config, null, 2) + '\n';
  if (options.has('--print')) return process.stdout.write(json);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'srt-settings-'));
  const file = path.join(dir, name);
  try {
    fs.writeFileSync(file, json, { mode: 0o600, flag: 'wx' });
  } catch (error) {
    try { fs.rmSync(dir, { recursive: true, force: true }); } catch { }
    throw error;
  }
  process.stdout.write(file + '\n');
}

try {
  main(process.argv.slice(2));
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
