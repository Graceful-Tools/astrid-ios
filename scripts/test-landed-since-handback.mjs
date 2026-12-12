// ADEV-856: before a resumed task is worked, the loop checks whether its work already landed on
// main after the question was asked (the 2026-12-10 duplicate: an interactive session landed
// ADEV-806 while a loop run resumed it and made the same pin bump).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { landedSince, mentionsTask } from './landed-since-handback.mjs';

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'landed-since-handback.mjs');

test('ADEV-856: a commit names the task only by its whole identifier', () => {
  assert.equal(mentionsTask('ADEV-806: bump core', 'ADEV-806'), true);
  assert.equal(mentionsTask('Merge branch fix/adev-806-pin into fixall-loop', 'ADEV-806'), true);
  assert.equal(mentionsTask('ADEV-8061: something else', 'ADEV-806'), false);
  assert.equal(mentionsTask('XADEV-806 nope', 'ADEV-806'), false);
  assert.equal(mentionsTask('unrelated', 'ADEV-806'), false);
});

test('ADEV-856: only commits after the hand-back count', () => {
  const log = [
    'aaa\t2026-12-10T20:00:00Z\tADEV-806: first half, before the question',
    'bbb\t2026-12-10T21:20:00Z\tADEV-806: bump core 1 -> 2',
    'ccc\t2026-12-10T21:22:00Z\tADEV-900: another task',
    'ddd\t2026-12-10T21:25:00Z\tMerge branch fix/adev-806-pin-bump',
  ].join('\n');
  const hits = landedSince(log, 'ADEV-806', '2026-12-10T21:00:00Z');
  assert.deepEqual(hits.map((c) => c.sha), ['bbb', 'ddd']);
  assert.deepEqual(landedSince(log, 'ADEV-806', '2026-12-10T22:00:00Z'), []);
});

function git(cwd, ...args) {
  return execFileSync('git', args, { cwd, encoding: 'utf8', env: { ...process.env, ...dateEnv } });
}
let dateEnv = {};

test('ADEV-856: the CLI exits 3 and names the commit when the work already landed', (t) => {
  const repo = mkdtempSync(path.join(tmpdir(), 'landed-since-'));
  t.after(() => rmSync(repo, { recursive: true, force: true }));
  git(repo, 'init', '-q', '-b', 'main');
  git(repo, 'config', 'user.email', 't@example.com');
  git(repo, 'config', 'user.name', 'T');
  dateEnv = { GIT_COMMITTER_DATE: '2026-12-10T20:00:00Z', GIT_AUTHOR_DATE: '2026-12-10T20:00:00Z' };
  git(repo, 'commit', '-q', '--allow-empty', '-m', 'ADEV-806: before the question');
  dateEnv = { GIT_COMMITTER_DATE: '2026-12-10T21:20:00Z', GIT_AUTHOR_DATE: '2026-12-10T21:20:00Z' };
  git(repo, 'commit', '-q', '--allow-empty', '-m', 'ADEV-806: bump core');
  dateEnv = {};

  const run = (since) => {
    try {
      return { code: 0, out: execFileSync('node', [SCRIPT, 'ADEV-806', '--since', since, '--ref', 'main', '--no-fetch'], { cwd: repo, encoding: 'utf8' }) };
    } catch (error) {
      return { code: error.status, out: String(error.stdout) };
    }
  };

  const landed = run('2026-12-10T21:00:00Z');
  assert.equal(landed.code, 3);
  assert.match(landed.out, /LANDED/);
  assert.match(landed.out, /ADEV-806: bump core/);

  const clear = run('2026-12-10T21:30:00Z');
  assert.equal(clear.code, 0);
  assert.match(clear.out, /NOT-LANDED/);
});
