// parity-nightly.mjs — the parity check, once a night, filing what moved apart (ADEV-1018).
//
//   node scripts/parity-nightly.mjs --if-due     # what fixall-loop.sh runs on every tick
//   node scripts/parity-nightly.mjs              # now, whatever the hour
//   node scripts/parity-nightly.mjs --from <dir> # judge a finished parity:check run instead
//   … --dry-run                                  # print what it would file and post; keep no state
//
// The loop calls it while it holds the machine lock, so it never shares the simulators with a run.
// It is due on the first tick between 02:00 and 06:00 that has not run that night.
//
// What counts as a finding. Repeat captures of one screen score within about 0.1 points of each
// other, so a drop of DROP_POINTS or more from the accepted score means the app or web changed. It
// does not say they moved apart: web's half-width drawer (ADEV-1112) is closer to the app, and scored
// 30 points lower. So it files one web-board task per screen to look at, and the lower score becomes
// the accepted one, so the drop is filed once. Smaller drops leave the accepted score where it was,
// so a slow slide still adds up to a finding. A score cannot say what already differed on the
// first night: those differences are found by looking at the pictures.
//
// The screens that had a score and are missing tonight, though their device ran (and parity-check.sh
// took them twice), get one task between them, once until they are captured again. So does a lost interaction, which has times for each side and no score. A device that captured nothing (a locked Mac) is a failed run instead.
//
// The board hears about the first night, a night that filed something, and a failure that is new.
// Ends with one RESULT: line, or prints nothing at all when --if-due and not due.
import { execFile, spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';

export const DROP_POINTS = 3;
const FIRST_HOUR = 2;
const END_HOUR = 6;
const KEEP_NIGHTS = 7;
/** Interactions the check no longer films, so a state file that remembers them files no lost screen. */
const RETIRED = new Set(['swiperow']);  // ADEV-1262: a task row has no swipe
const TIMEOUT_MS = 90 * 60_000;
const IOS_LIST_ID = 'aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const web = process.env.ASTRID_WEB_DIR || path.resolve(root, '../astrid-web');
const defaultState = path.join(os.homedir(), 'Library/Application Support/Astrid/parity-nightly/state.json');

const nightOf = now => [now.getFullYear(), now.getMonth() + 1, now.getDate()].map(n => String(n).padStart(2, '0')).join('-');

export function isDue(state, now) {
  return now.getHours() >= FIRST_HOUR && now.getHours() < END_HOUR && state.lastNight !== nightOf(now);
}

/** `<family> <screen>` → score, for every pair the summary scored. */
export function readScores(summary) {
  return Object.fromEntries(summary.split('\n')
    .map(line => line.match(/^\| (iphone|ipad|mac) \| (\S+) \| ([\d.]+)% \|/))
    .filter(Boolean).map(m => [`${m[1]} ${m[2]}`, Number(m[3])]));
}

/** `<family> <screen>` of every interaction captured on both sides. They are timed, not scored. */
export function readInteractions(summary) {
  return summary.split('\n').map(line => line.match(/^\| (iphone|ipad|mac) \| (\S+) \| app \d+ ms, web \d+ ms \|/))
    .filter(Boolean).map(m => `${m[1]} ${m[2]}`);
}

export function compare(before, scores) {
  const accepted = { ...before };
  const drops = [];
  for (const [key, to] of Object.entries(scores)) {
    const from = before[key];
    // Tenths, compared as whole numbers: 80 - 77.1 is not 2.9 in floating point.
    if (from !== undefined && Math.round((from - to) * 10) >= DROP_POINTS * 10) drops.push({ key, from, to });
    else if (from !== undefined && to <= from) continue;
    accepted[key] = to;
  }
  return { drops, accepted, missing: Object.keys(before).filter(key => !(key in scores)) };
}

const pictureOf = key => `${key.replace(' ', '-')}.png`;
/** The screen without its variant: `list-dark` and `list-landscape` are both `list`. */
const screenOf = key => key.split(' ')[1].split('-')[0];

export function taskFor(screen, drops, out) {
  return {
    screen,
    title: `The app or web changed on ${screen}: fewer pixels match (nightly parity check)`,
    description: [
      `The nightly parity check (ADEV-1018) captures the same screen in the native app and on web, and scores how many pixels match. On \`${screen}\` the match fell since the last accepted score:`,
      '',
      ...drops.map(d => `- ${d.key}: ${d.from}% → ${d.to}%`),
      '',
      'The attached pictures show app | web | difference. Compare them with the same screens from an earlier night, find which side changed, and check whether the change was meant.',
      '',
      '- **Meant, on one side only:** bring the other side to match (the reference client for each family is in `docs/FIXALL_WORKFLOW.md`, *One fix, every client*), or record the exception in astrid-core `design/EXCEPTIONS.md`.',
      '- **Meant, on both sides, or one side moved closer to the other:** nothing to do. A score can fall while the layouts get closer. Close this as not planned; the new score is already the accepted one.',
      '- **Not meant:** fix it where the pattern lives.',
      '',
      `Capture it again on the Mac, in astrid-ios: \`npm run parity:check -- --screens ${screen}\`. Pictures from this night: \`${out}\`.`,
    ].join('\n'),
    pictures: drops.map(d => path.join(out, pictureOf(d.key))),
  };
}

/** The screens (as keys) with an accepted score that `scores` lacks, though their device ran. */
export function lostScreens(missing, scores) {
  const ran = new Set(Object.keys(scores).map(key => key.split(' ')[0]));
  return missing.filter(key => ran.has(key.split(' ')[0]));
}

/** One task for everything a night lost: screens lost together usually share a cause (ADEV-1321). */
export function lostTaskFor(keys, failures, out) {
  const screens = [...new Set(keys.map(screenOf))];
  const screen = screens.join(', ');
  return {
    screen,
    title: `[mac] The nightly parity check can't capture ${screen} any more`,
    description: [
      'NEEDS-MAC: the parity simulators, and tonight\'s result bundles.',
      '',
      `The nightly parity check (ADEV-1018) used to capture ${screens.map(name => `\`${name}\``).join(', ')} in the native app and on web. Tonight the same devices ran, and these pictures were not taken: ${keys.join(', ')}. Until they are, nobody sees that drift.`,
      '',
      ...(failures.length > 0 ? ['What failed tonight, on any screen:', '', ...failures.map(line => `- ${line}`), ''] : []),
      'Open the pictures of where it stopped first (`…-unreached`, `native-no-list-row`, `web-page-did-not-load`; `manifest.json` in each `…-captures` folder names them and gives the time).',
      '',
      '- **Blank pages, or an app with no lists or tasks:** nothing was loading. Capture it again before changing anything.',
      '- **The screen is there, and the capture looked for something else:** the words or the control changed. Fix it in astrid-ios `Astrid AppUITests/WebParityCaptureUITests.swift` (the Mac: `Astrid MacUITests/MacParityCaptureUITests.swift`).',
      '- **The screen itself is broken:** fix the screen.',
      '',
      `Capture it again on the Mac, in astrid-ios: \`npm run parity:check -- --screens ${screens.join(',')}\`. Tonight's results: \`${out}\`.`,
    ].join('\n'),
    pictures: [],
  };
}

export function message({ first, filed, lost = [], unfiled, failure, count, out }) {
  const lines = ['## Nightly parity check'];
  if (first) lines.push(`First night: recorded the match score of ${count} pictures. From now on, a screen that falls ${DROP_POINTS} points or more gets a task on the web board.`);
  if (filed.length > 0) lines.push('Fewer pixels match than before between the app and web, so one of them changed. To check:', ...filed.map(f => `- ![${f.screen}](${f.id})`));
  if (lost.length > 0) lines.push('No longer captured, so nobody would see these change:', ...lost.map(f => `- ![${f.screen}](${f.id})`));
  if (unfiled.length > 0) lines.push(`Could not file: ${unfiled.join(', ')}. It tries again tomorrow night.`);
  if (failure) lines.push(`Part of the check did not run: ${failure}. The board hears about this once, not every night.`);
  if (out) lines.push(`Pictures: \`${out}\``);
  return lines.join('\n\n').replaceAll('\n\n- ', '\n- ');
}

/** Runs a command in its own process group, so a timeout stops its children too. */
export function runBounded(command, args, { timeoutMs, graceMs = 30_000, echo = false, ...options }) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { ...options, detached: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '';
    let timedOut = false;
    const signal = name => { try { process.kill(-child.pid, name); } catch { /* already gone */ } };
    const stop = () => {
      signal('SIGTERM');
      return setTimeout(() => signal('SIGKILL'), graceMs);
    };
    let killer;
    const timer = setTimeout(() => { timedOut = true; killer = stop(); }, timeoutMs);
    const forward = () => { killer ??= stop(); };
    process.on('SIGTERM', forward);
    process.on('SIGINT', forward);
    for (const stream of [child.stdout, child.stderr]) {
      stream.on('data', data => { output += data; if (echo) process.stdout.write(data); });
    }
    const done = () => {
      clearTimeout(timer);
      clearTimeout(killer);
      process.off('SIGTERM', forward);
      process.off('SIGINT', forward);
    };
    child.on('error', error => { done(); reject(error); });
    child.on('close', code => { done(); resolve({ code, output, timedOut }); });
  });
}

function readState(statePath) {
  let text;
  try { text = fs.readFileSync(statePath, 'utf8'); } catch (error) {
    if (error.code === 'ENOENT') return {};
    throw error;
  }
  return JSON.parse(text);
}

function writeState(statePath, state) {
  fs.mkdirSync(path.dirname(statePath), { recursive: true });
  fs.writeFileSync(`${statePath}.tmp`, `${JSON.stringify(state, null, 2)}\n`);
  fs.renameSync(`${statePath}.tmp`, statePath);
}

/** One night. Returns the RESULT line, or null when --if-due and not due. */
export async function nightly({ args, statePath, now, capture, file, post }) {
  const dryRun = args.includes('--dry-run');
  const state = readState(statePath);
  if (args.includes('--if-due') && !isDue(state, now)) return null;
  const save = () => { if (!dryRun) writeState(statePath, state); };
  // Before the capture: a night that crashes is not tried again on every tick until six.
  state.lastNight = nightOf(now);
  save();

  const { out, result, ok, output = '' } = await capture();
  const summaryPath = out && path.join(out, 'summary.md');
  const summary = summaryPath && fs.existsSync(summaryPath) ? fs.readFileSync(summaryPath, 'utf8') : '';
  const scores = readScores(summary);
  const count = Object.keys(scores).length;
  const before = state.accepted ?? {};
  const first = Object.keys(before).length === 0 && count > 0;
  const { drops, accepted, missing } = compare(before, scores);
  const interactions = readInteractions(summary);
  state.interactions = (state.interactions ?? []).filter(key => !RETIRED.has(screenOf(key)));
  missing.push(...(state.interactions ?? []).filter(key => !interactions.includes(key)));
  state.interactions = [...new Set([...(state.interactions ?? []), ...interactions])];

  const filed = [];
  const unfiled = [];
  for (const screen of new Set(drops.map(d => screenOf(d.key)))) {
    const moved = drops.filter(d => screenOf(d.key) === screen);
    try {
      filed.push({ screen, id: await file(taskFor(screen, moved, out)) });
    } catch (error) {
      console.log(`  could not file ${screen}: ${error.message}`);
      unfiled.push(screen);
      for (const d of moved) accepted[d.key] = d.from;
    }
  }
  state.accepted = accepted;

  // A lost screen is filed once: `state.lost` holds the ones already filed, until they come back.
  // This cannot lean on the failure message below, which a locked Mac screen keeps quiet for weeks.
  const known = (state.lost ?? []).filter(key => missing.includes(key));
  const fresh = lostScreens(missing, scores).filter(key => !known.includes(key));
  const failures = output.split('\n').filter(line => line.includes(' — failed')).map(line => line.trim());
  const lost = [];
  state.lost = known;
  if (fresh.length > 0) {
    const task = lostTaskFor(fresh, failures, out);
    try {
      lost.push({ screen: task.screen, id: await file(task) });
      state.lost.push(...fresh);
    } catch (error) {
      console.log(`  could not file ${task.screen}: ${error.message}`);
      unfiled.push(task.screen);
    }
  }

  const failure = ok && count > 0 ? null : result.replace(/^RESULT: FAILED — /, '') || 'no scores';
  // Whether it failed, not the exact words: those carry dates and paths that change every night.
  const newFailure = failure && !state.failing;
  state.failing = Boolean(failure);

  if (out && !args.includes('--from')) {
    const runs = [...(state.runs ?? []).filter(dir => dir !== out), out];
    if (!dryRun) for (const old of runs.slice(0, -KEEP_NIGHTS)) fs.rmSync(old, { recursive: true, force: true });
    state.runs = runs.slice(-KEEP_NIGHTS);
  }
  save();

  if (missing.length > 0) console.log(`  not captured this time: ${missing.join(', ')}`);
  if (first || filed.length > 0 || lost.length > 0 || unfiled.length > 0 || newFailure) {
    await post(message({ first, filed, lost, unfiled, failure: newFailure ? failure : null, count, out }));
  }
  const tally = `${count} pictures scored, ${filed.length + lost.length} task(s) filed`;
  if (failure) return `RESULT: FAILED — ${failure} (${tally})`;
  if (unfiled.length > 0) return `RESULT: FAILED — could not file ${unfiled.join(', ')} (${tally})`;
  return `RESULT: OK — ${tally}`;
}

const execFileAsync = promisify(execFile);
const helper = async (script, ...args) =>
  (await execFileAsync(path.join(web, 'node_modules/.bin/tsx'), [`scripts/${script}`, ...args], { cwd: web })).stdout;

async function captureNow() {
  // The Mac half drives the real screen, which must stay on for as long as this lives.
  spawn('caffeinate', ['-d', '-i', '-m', '-w', String(process.pid)], { stdio: 'ignore' }).on('error', () => {}).unref();
  const { output, timedOut } = await runBounded(path.join(root, 'scripts/parity-check.sh'), [], { cwd: root, timeoutMs: TIMEOUT_MS, echo: true });
  const out = output.match(/^Side by side: (.+) \(summary\.md\)$/m)?.[1] ?? null;
  const result = timedOut
    ? `RESULT: FAILED — stopped after ${TIMEOUT_MS / 60_000} minutes`
    : output.match(/^RESULT: .*$/gm)?.at(-1) ?? 'RESULT: FAILED — no RESULT line';
  return { out, result, output, ok: result.startsWith('RESULT: OK') };
}

async function fileTask({ title, description, pictures }) {
  const id = (await helper('create-task.ts', title, description, '-p', '2')).match(/Task ID: (\S+)/)?.[1];
  if (!id) throw new Error('create-task.ts named no task id');
  // The task exists now. What follows makes it better, and must not file it a second time.
  for (const step of [
    ...(pictures.length > 0 ? [() => helper('upload-task-attachment.ts', id, ...pictures.filter(p => fs.existsSync(p)), '--caption', 'app | web | difference', '--agent', 'claude')] : []),
    () => helper('set-task-status.ts', id, 'Ready', '--agent', 'claude'),
  ]) {
    try { await step(); } catch (error) { console.log(`  ${id}: ${error.message}`); }
  }
  return id;
}

async function main() {
  const args = process.argv.slice(2);
  const dryRun = args.includes('--dry-run');
  const from = args.includes('--from') ? args[args.indexOf('--from') + 1] : null;
  if (args.includes('--from') && !(from && fs.existsSync(path.join(from, 'summary.md')))) {
    console.log('RESULT: FAILED — --from needs a finished parity:check folder with a summary.md');
    process.exit(2);
  }
  const result = await nightly({
    args,
    statePath: process.env.ASTRID_PARITY_NIGHTLY_STATE || defaultState,
    now: new Date(),
    capture: from ? async () => ({ out: path.resolve(from), result: 'RESULT: OK', ok: true }) : captureNow,
    file: dryRun ? async task => { console.log(`would file: ${task.title}\n${task.description}`); return 'dry-run'; } : fileTask,
    post: dryRun
      ? async text => console.log(`would post:\n${text}`)
      : async text => {
        try { await helper('post-list-message.ts', IOS_LIST_ID, text); } catch { console.log('  (could not post to the list chat)'); }
      },
  });
  if (result) {
    console.log(result);
    if (!result.startsWith('RESULT: OK')) process.exitCode = 1;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(error => {
    console.log(`RESULT: FAILED — ${error.message}`);
    process.exitCode = 1;
  });
}
