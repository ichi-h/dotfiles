import { readFileSync } from 'node:fs';
import { stripVTControlCharacters } from 'node:util';

const [status, commit, diffFile, applyFile] = process.argv.slice(2);
const read = path => stripVTControlCharacters(readFileSync(path, 'utf8'));

// Parse only helm-diff headers and Helmfile's affected release list. Never
// forward arbitrary manifest lines, even when the output format changes.
const header = /^([\w.-]*), ([\w.:-]+), (\w+) \([\w./-]*\) (changed ownership:|has been added:|has been removed:|has changed:|has changed, but diff is empty after suppression\.)$/;
const field = /^[+-]\s+(?:- )?(image|replicas|resources|cpu|memory|port|targetPort|strategy|schedule|storage|env):/;

function summarize(diff) {
  const releases = [];
  const resources = [];
  const counts = { '+': 0, '~': 0, '-': 0 };
  let inReleases = false;
  let fields;
  for (const line of diff.split(/\r?\n/)) {
    if (inReleases) {
      const release = /^\s+([\w.-]+) \(.+\) (UPDATED|DELETED)$/.exec(line);
      if (release) {
        releases.push(`${release[1]} ${release[2]}`);
        continue;
      }
    }
    inReleases = line === 'Affected releases are:';
    const match = header.exec(line);
    if (match) {
      const [, ns, name, kind, action] = match;
      const op = action === 'has been added:' ? '+' : action === 'has been removed:' ? '-' : '~';
      counts[op]++;
      fields = op === '~' && kind !== 'Secret' ? new Set() : undefined;
      if (action === 'changed ownership:') fields = new Set(['ownership']);
      resources.push({ label: `${op} ${ns || '-'} ${kind}/${name}`, fields });
    } else if (fields) {
      const key = field.exec(line);
      if (key) fields.add(key[1]);
    }
  }
  const lines = releases.map(release => `Release: ${release}`);
  for (const { label, fields } of resources) {
    lines.push(fields?.size ? `${label} (${[...fields].join(', ')})` : label);
  }
  const totals = resources.length ? `+${counts['+']} ~${counts['~']} -${counts['-']}` : 'Resource details unavailable';
  return { totals, lines };
}

function failureOutput() {
  const text = read(applyFile).replaceAll('`', "'").replaceAll('@', '＠');
  const chars = Array.from(text);
  const excerpt = chars.length > 300
    ? `${chars.slice(0, 150).join('')}\n...[truncated]...\n${chars.slice(-150).join('')}`
    : text;
  return `\n\nApply stdout/stderr:\n\`\`\`text\n${excerpt}\n\`\`\``;
}

const { totals, lines } = summarize(read(diffFile));
let content = `@everyone helmfile-cd apply ${status} (${commit})\n\nDiff: ${totals}\n\`\`\`diff\n`;
const footer = '```' + (status === 'failed' ? failureOutput() : '');
// JS string length counts UTF-16 units, including both halves of emoji.
for (const [i, line] of lines.entries()) {
  const omitted = `... ${lines.length - i} more\n`;
  const reserve = i + 1 < lines.length ? omitted.length : 0;
  if (content.length + line.length + 1 + reserve + footer.length > 2000) {
    content += omitted;
    break;
  }
  content += `${line}\n`;
}
console.log(JSON.stringify({ content: content + footer, allowed_mentions: { parse: ['everyone'] } }));
