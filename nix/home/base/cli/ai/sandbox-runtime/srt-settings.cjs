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
  const usage = 'Usage: node srt-settings.cjs [--print]';
  if (args.length === 1 && args[0] === '--help') return console.log(usage);
  const print = args.length === 1 && args[0] === '--print';
  if (args.length && !print) throw new Error(usage);

  const name = '.srt-settings.json';
  const files = new Set([path.join(os.homedir(), name), path.resolve(name)]);
  let config;
  for (const file of files) {
    let text;
    try {
      text = fs.readFileSync(file, 'utf8');
    } catch (error) {
      if (error.code === 'ENOENT') continue;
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
  if (!config) throw new Error(`No settings file found: ${[...files].join(', ')}`);
  const json = JSON.stringify(config, null, 2) + '\n';
  if (print) return process.stdout.write(json);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'srt-settings-'));
  const file = path.join(dir, name);
  try {
    fs.writeFileSync(file, json, { mode: 0o600, flag: 'wx' });
  } catch (error) {
    try { fs.rmSync(dir, { recursive: true, force: true }); } catch { }
    throw error;
  }
  console.log(file);
}

try {
  main(process.argv.slice(2));
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
