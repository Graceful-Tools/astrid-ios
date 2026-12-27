// ADEV-1018 ninth slice: the nightly parity check, without a simulator, a board or a clock.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { compare, isDue, message, nightly, readScores, runBounded, taskFor } from './parity-nightly.mjs';

const summaryOf = scores => ['| Device | Screen | Pixels that match | Picture |', '|---|---|---|---|',
  ...Object.entries(scores).map(([key, score]) => {
    const [family, ...screen] = key.split(' ');
    return score === null || typeof score === 'string'
      ? `| ${family} | ${screen.join(' ')} | ${score ?? 'one side only'} | |`
      : `| ${family} | ${screen.join(' ')} | ${score}% | \`${family}-${screen.join(' ')}.png\` |`;
  })].join('\n');

const at = (day, hour) => new Date(2026, 11, day, hour, 10);

/** A nightly run over a canned capture; `board` records what would have been written. */
function fixture() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'parity-nightly-'));
  const statePath = path.join(dir, 'state.json');
  const board = { filed: [], posted: [] };
  const night = async (day, scores, { ok = true, fileFails = false, args = [], output = '' } = {}) => {
    const out = path.join(dir, `parity-${day}`);
    if (scores) {
      fs.mkdirSync(out, { recursive: true });
      fs.writeFileSync(path.join(out, 'summary.md'), summaryOf(scores));
    }
    return nightly({
      args, statePath, now: at(day, 3),
      capture: async () => ({ out: scores ? out : null, result: ok ? 'RESULT: OK — captured' : 'RESULT: FAILED — mac (screen locked)', ok, output }),
      file: async task => {
        if (fileFails) throw new Error('offline');
        board.filed.push(task);
        return `id-${board.filed.length}`;
      },
      post: async text => { board.posted.push(text); },
    });
  };
  return { dir, board, night, state: () => JSON.parse(fs.readFileSync(statePath, 'utf8')) };
}

test('ADEV-1018: due once a night, between 02:00 and 06:00', () => {
  assert.equal(isDue({}, at(22, 1)), false);
  assert.equal(isDue({}, at(22, 2)), true);
  assert.equal(isDue({}, at(22, 5)), true);
  assert.equal(isDue({}, at(22, 6)), false);
  assert.equal(isDue({ lastNight: '2026-12-22' }, at(22, 4)), false);
  assert.equal(isDue({ lastNight: '2026-12-21' }, at(22, 4)), true);
});

test('ADEV-1018: reads every scored pair, and only those', () => {
  assert.deepEqual(readScores(summaryOf({ 'iphone list': 63.7, 'ipad list-dark': 88.6, 'mac board': null })),
    { 'iphone list': 63.7, 'ipad list-dark': 88.6 });
});

test('ADEV-1018: a drop is a finding once it reaches the threshold; jitter is not', () => {
  const { drops, accepted } = compare({ a: 80, b: 80, c: 80 }, { a: 77.1, b: 77, c: 80.1 });
  assert.deepEqual(drops, [{ key: 'b', from: 80, to: 77 }]);
  // Jitter does not lower the bar, so a slow slide still adds up to a finding; a rise lifts it.
  assert.deepEqual(accepted, { a: 80, b: 77, c: 80.1 });
});

test('ADEV-1018: a screen that was not captured keeps its accepted score', () => {
  const { drops, accepted, missing } = compare({ a: 80, b: 70 }, { a: 80 });
  assert.deepEqual(drops, []);
  assert.deepEqual(accepted, { a: 80, b: 70 });
  assert.deepEqual(missing, ['b']);
});

test('ADEV-1018: one task per screen, with every device and theme it moved on', () => {
  const task = taskFor('list', [
    { key: 'iphone list', from: 80, to: 60 }, { key: 'ipad list-dark', from: 90, to: 70 },
  ], '/out');
  assert.match(task.title, /list/);
  assert.match(task.description, /iphone list.*80%.*60%/);
  assert.match(task.description, /ipad list-dark.*90%.*70%/);
  assert.match(task.description, /ADEV-1018/);
  assert.deepEqual(task.pictures, ['/out/iphone-list.png', '/out/ipad-list-dark.png']);
});

test('ADEV-1018: the first night records scores and files nothing', async () => {
  const f = fixture();
  assert.match(await f.night(20, { 'iphone list': 63.7 }), /^RESULT: OK/);
  assert.equal(f.board.filed.length, 0);
  assert.equal(f.board.posted.length, 1);
  assert.deepEqual(f.state().accepted, { 'iphone list': 63.7 });
});

test('ADEV-1018: a drop is filed once; quiet nights say nothing', async () => {
  const f = fixture();
  await f.night(20, { 'iphone list': 80, 'ipad list': 80, 'mac board': 50 });
  await f.night(21, { 'iphone list': 60, 'ipad list': 61, 'mac board': 40 });
  assert.equal(f.board.filed.length, 2);
  assert.match(f.board.posted[1], /id-1/);
  await f.night(22, { 'iphone list': 60, 'ipad list': 61, 'mac board': 40 });
  assert.equal(f.board.filed.length, 2);
  assert.equal(f.board.posted.length, 2);
});

test('ADEV-1018: a finding that could not be filed is tried again the next night', async () => {
  const f = fixture();
  await f.night(20, { 'iphone list': 80 });
  assert.match(await f.night(21, { 'iphone list': 60 }, { fileFails: true }), /^RESULT: FAILED/);
  assert.equal(f.state().accepted['iphone list'], 80);
  await f.night(22, { 'iphone list': 60 });
  assert.equal(f.board.filed.length, 1);
});

test('ADEV-1018: a capture that fails the same way every night is posted once', async () => {
  const f = fixture();
  await f.night(20, { 'iphone list': 80 });
  assert.match(await f.night(21, { 'iphone list': 80 }, { ok: false }), /^RESULT: FAILED/);
  await f.night(22, null, { ok: false });
  assert.equal(f.board.posted.length, 2);
  assert.match(f.board.posted[1], /screen locked/);
  assert.equal(f.state().accepted['iphone list'], 80);
  await f.night(23, { 'iphone list': 80 });
  await f.night(24, { 'iphone list': 80 }, { ok: false });
  assert.equal(f.board.posted.length, 3);
});

// 2026-12-24: web reworded the due date, no due picture was taken on either device, and nobody
// heard, because the locked Mac had already failed the night before.
test('ADEV-1018: a screen its device can no longer capture is filed once, whatever else fails', async () => {
  const f = fixture();
  const all = { 'iphone list': 80, 'iphone due': 88, 'iphone due-dark': 84, 'ipad list': 80, 'ipad due': 35, 'mac list': 20 };
  const lost = { 'iphone list': 80, 'iphone due': null, 'iphone due-dark': null, 'ipad list': 80, 'ipad due': null };
  await f.night(20, all);
  await f.night(21, { 'iphone list': 80, 'iphone due': 88, 'iphone due-dark': 84, 'ipad list': 80, 'ipad due': 35 }, { ok: false });
  assert.equal(f.board.filed.length, 0, 'a device that captured nothing is a failed run, not a lost screen');

  await f.night(22, lost, { ok: false, output: '    WebParityCaptureUITests/testADEV1018_duePicker() — failed - no due date\n' });
  assert.equal(f.board.filed.length, 1);
  const [task] = f.board.filed;
  assert.match(task.title, /due/);
  assert.match(task.description, /iphone due, iphone due-dark, ipad due/);
  assert.match(task.description, /testADEV1018_duePicker\(\) — failed - no due date/);
  assert.doesNotMatch(task.description, /mac list/);
  assert.match(f.board.posted.at(-1), /id-1/);

  await f.night(23, lost, { ok: false });
  assert.equal(f.board.filed.length, 1);
  assert.equal(f.state().accepted['iphone due'], 88);

  // Captured again, then lost again: that is a new finding.
  await f.night(24, all);
  await f.night(25, lost, { ok: false });
  assert.equal(f.board.filed.length, 2);
});

// 2026-12-27: nothing loaded for two and a half minutes, and one cause became three tasks.
test('ADEV-1321: a night that loses several screens files one task, naming them all', async () => {
  const f = fixture();
  await f.night(20, { 'iphone list': 80, 'iphone board': 70, 'iphone lists': 60, 'iphone lists-dark': 61, 'iphone mytasks': 50 });
  await f.night(21, { 'iphone list': 80 }, { ok: false });
  assert.equal(f.board.filed.length, 1);
  const [task] = f.board.filed;
  assert.match(task.title, /board, lists, mytasks/);
  assert.match(task.description, /not taken: iphone board, iphone lists, iphone lists-dark, iphone mytasks\./);
  assert.match(task.description, /--screens board,lists,mytasks`/);
  assert.match(task.description, /^NEEDS-MAC:/);
  await f.night(22, { 'iphone list': 80 }, { ok: false });
  assert.equal(f.board.filed.length, 1);
});

// The interactions have no match score, so without this a lost one would never be missed.
test('ADEV-1018: an interaction that is no longer captured is filed once too', async () => {
  const f = fixture();
  const film = 'app 350 ms, web 280 ms';
  await f.night(20, { 'iphone list': 80, 'iphone opensidebar': film, 'ipad list': 80, 'ipad opensidebar': film });
  assert.deepEqual(f.state().accepted, { 'iphone list': 80, 'ipad list': 80 });
  await f.night(21, { 'iphone list': 80, 'iphone opensidebar': 'app 900 ms, web 280 ms', 'ipad list': 80, 'ipad opensidebar': film });
  assert.equal(f.board.filed.length, 0, 'a different time is not a finding');
  for (const day of [22, 23]) await f.night(day, { 'iphone list': 80, 'iphone opensidebar': film, 'ipad list': 80 });
  assert.equal(f.board.filed.length, 1);
  assert.match(f.board.filed[0].title, /opensidebar/);
  assert.match(f.board.filed[0].description, /not taken: ipad opensidebar\./);
});

test('ADEV-1262: an interaction the check no longer films is forgotten, not filed as lost', async () => {
  const f = fixture();
  const film = 'app 350 ms, web 280 ms';
  await f.night(20, { 'iphone list': 80 });
  const statePath = path.join(f.dir, 'state.json');
  fs.writeFileSync(statePath, JSON.stringify({ ...f.state(), interactions: ['iphone swiperow', 'iphone opensidebar'] }));
  await f.night(21, { 'iphone list': 80, 'iphone opensidebar': film });
  assert.equal(f.board.filed.length, 0);
  assert.deepEqual(f.state().interactions, ['iphone opensidebar']);
});

test('ADEV-1018: a lost screen that could not be filed is tried again the next night', async () => {
  const f = fixture();
  await f.night(20, { 'iphone list': 80, 'iphone due': 88 });
  await f.night(21, { 'iphone list': 80 }, { fileFails: true });
  assert.match(f.board.posted.at(-1), /Could not file: due/);
  await f.night(22, { 'iphone list': 80 });
  assert.equal(f.board.filed.length, 1);
});

test('ADEV-1018: --if-due is silent when it already ran, and a crash counts as having run', async () => {
  const f = fixture();
  await f.night(20, { 'iphone list': 80 }, { args: ['--if-due'] });
  assert.equal(await f.night(20, { 'iphone list': 10 }, { args: ['--if-due'] }), null);
  await assert.rejects(nightly({
    args: ['--if-due'], statePath: path.join(f.dir, 'state.json'), now: at(21, 3),
    capture: async () => { throw new Error('boom'); }, file: async () => '', post: async () => {},
  }));
  assert.equal(f.state().lastNight, '2026-12-21');
});

test('ADEV-1018: keeps the last seven nights of pictures and removes only its own', async () => {
  const f = fixture();
  const mine = path.join(f.dir, 'parity-by-hand');
  fs.mkdirSync(mine);
  for (let day = 1; day <= 9; day++) await f.night(day, { 'iphone list': 80 });
  const left = fs.readdirSync(f.dir).filter(name => /^parity-\d+$/.test(name)).sort();
  assert.deepEqual(left, [3, 4, 5, 6, 7, 8, 9].map(day => `parity-${day}`));
  assert.ok(fs.existsSync(mine));
});

test('ADEV-1018: a wedged capture is stopped, children included', async () => {
  const started = Date.now();
  const { output, timedOut } = await runBounded('/bin/bash', ['-c', 'echo begun; sleep 30 & wait'], { timeoutMs: 300, graceMs: 200 });
  assert.equal(timedOut, true);
  assert.match(output, /begun/);
  assert.ok(Date.now() - started < 10_000);
});

test('ADEV-1018: the message names what to open', () => {
  const text = message({ first: false, filed: [{ screen: 'list', id: 'abc' }], unfiled: [], failure: null, count: 3, out: '/out' });
  assert.match(text, /!\[list\]\(abc\)/);
  assert.doesNotMatch(text, /(^|\s)@/);
});
