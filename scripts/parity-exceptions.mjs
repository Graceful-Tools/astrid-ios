// parity-exceptions.mjs — which of the differences in a parity check are already agreed (ADEV-1018).
//
//   node scripts/parity-exceptions.mjs <out dir>     # appends to <out dir>/summary.md
//
// The agreed ones are core's: astrid-core `design/EXCEPTIONS.md`, "Recorded exceptions", read
// from origin/main of the sibling checkout (ASTRID_CORE_DIR names another). The words come from
// there every time. This repo holds only where each row can be SEEN, in parity-exceptions.json:
// `shows` is a list of `<family>-<screen>` globs, empty (with a `why`) for a behaviour no still
// picture shows. Whatever a picture shows that is not listed for it is a finding.
//
// Exits 1 when the json names a row the register no longer has: that difference is not agreed any
// more, or was renumbered. A register row the json has not placed is named in the summary. With no
// astrid-core checkout the summary says it is not labelled, and the captures still stand.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const REGISTER_PATH = 'design/EXCEPTIONS.md';

const cells = line => line.trim().replace(/^\||\|$/g, '').split(/(?<!\\)\|/).map(c => c.trim().replaceAll('\\|', '|'));

/** The rows of the register's "Recorded exceptions" table, and of no other table. */
export function exceptionRows(register) {
  const body = register.split(/^## /m).find(part => part.startsWith('Recorded exceptions')) ?? '';
  return body.split('\n').filter(line => /^\|\s*X\d+\s*\|/.test(line)).map(line => {
    const [id, client, differs, why] = cells(line);
    return { id, client, differs, why };
  });
}

/** `<family>-<screen>` for every pair the summary scored. */
export function capturedScreens(summary) {
  return summary.split('\n').map(line => line.match(/^\| (iphone|ipad|mac) \| (\S+) \| [\d.]+% \|/))
    .filter(Boolean).map(m => `${m[1]}-${m[2]}`);
}

const matches = (glob, name) => new RegExp(`^${glob.replaceAll('*', '.*')}$`).test(name);

/** The summary's section, the placed rows the register dropped, and its rows nobody has placed. */
export function section({ register, summary, places, sha }) {
  const rows = exceptionRows(register);
  if (rows.length === 0) throw new Error(`no recorded exceptions found in ${REGISTER_PATH} at ${sha}`);
  const screens = capturedScreens(summary);
  const listed = rows
    .map(row => ({ ...row, on: screens.filter(s => (places[row.id]?.shows ?? []).some(glob => matches(glob, s))) }))
    .filter(row => row.on.length > 0);
  const known = new Set(rows.map(r => r.id));
  const gone = Object.keys(places).filter(id => !known.has(id));
  const unplaced = rows.map(r => r.id).filter(id => !places[id]);
  const covered = new Set(listed.flatMap(row => row.on));
  const bare = screens.filter(s => !covered.has(s));

  const lines = ['', '## Agreed exceptions', '',
    `From astrid-core \`${REGISTER_PATH}\` at \`${sha}\`. Any other difference in these pictures is a finding.`, ''];
  if (listed.length > 0) {
    lines.push('| Exception | Client | What differs | Shows on |', '|---|---|---|---|');
    for (const row of listed) {
      lines.push(`| ${[row.id, row.client, row.differs, row.on.join(', ')].map(c => c.replaceAll('|', '\\|')).join(' | ')} |`);
    }
    lines.push('');
  }
  if (bare.length > 0) lines.push(`No agreed exception covers: ${bare.join(', ')}.`, '');
  if (unplaced.length > 0) lines.push(`Not placed yet in scripts/parity-exceptions.json: ${unplaced.join(', ')}.`, '');
  if (gone.length > 0) lines.push(`No longer in the register, so not agreed: ${gone.join(', ')}.`, '');
  return { text: lines.join('\n'), listed, gone, unplaced };
}

function main() {
  const outDir = process.argv[2];
  if (!outDir) {
    console.log('usage: node scripts/parity-exceptions.mjs <out dir>');
    process.exit(2);
  }
  const here = path.dirname(fileURLToPath(import.meta.url));
  const core = process.env.ASTRID_CORE_DIR || path.resolve(here, '../../astrid-core');
  const git = (...args) => execFileSync('git', ['-C', core, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
  const summaryPath = path.join(outDir, 'summary.md');
  const summary = fs.readFileSync(summaryPath, 'utf8');

  let register, sha;
  try {
    // Offline, the last fetched register still answers; the summary names its commit.
    try { git('fetch', '--quiet', 'origin', 'main'); } catch { /* offline */ }
    sha = git('rev-parse', '--short', 'origin/main').trim();
    register = git('show', `origin/main:${REGISTER_PATH}`);
  } catch {
    const note = `Agreed exceptions not labelled: no ${REGISTER_PATH} in an astrid-core checkout at ${core}.`;
    fs.appendFileSync(summaryPath, `\n${note}\n`);
    console.log(note);
    return;
  }

  const places = JSON.parse(fs.readFileSync(path.join(here, 'parity-exceptions.json'), 'utf8'));
  const { text, listed, gone, unplaced } = section({ register, summary, places, sha });
  fs.appendFileSync(summaryPath, `${text}\n`);
  console.log(`Agreed exceptions on these screens: ${listed.map(r => r.id).join(', ') || 'none'} (astrid-core ${sha})`);
  if (unplaced.length > 0) console.log(`Not placed yet in scripts/parity-exceptions.json: ${unplaced.join(', ')}`);
  if (gone.length > 0) {
    console.log(`No longer in the register: ${gone.join(', ')} (update scripts/parity-exceptions.json)`);
    process.exit(1);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
