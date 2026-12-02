// test-wake-unblocked-tasks.mjs — pins the rules in scripts/lib/unblocked-waker.mjs.
//
// A task sat in Waiting after everything it waited on was done (Jon, 2026-12-02). The waker runs
// unattended on every tick, so what it must NOT wake matters as much as what it must.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { wakeDecision, wakeComment } from './lib/unblocked-waker.mjs';

const NOW = new Date('2026-12-02T05:00:00Z');
const waiting = (extra = {}) => ({ id: 't1', identifier: 'ADEV-516', statusRole: 'waiting', completed: false, dueDateTime: null, ...extra });
const done = id => ({ id, identifier: id, completed: true });
const open = id => ({ id, identifier: id, completed: false });

test('every blocker done wakes it', () => {
  const d = wakeDecision({ task: waiting(), blockers: [done('ADEV-507')], now: NOW });
  assert.equal(d.wake, true);
  assert.match(d.reason, /ADEV-507 is done/);
});

test('one open blocker keeps it waiting, and says which', () => {
  const d = wakeDecision({ task: waiting(), blockers: [done('ADEV-507'), open('ADEV-526')], now: NOW });
  assert.equal(d.wake, false);
  assert.match(d.reason, /ADEV-526/);
  assert.doesNotMatch(d.reason, /ADEV-507/);
});

test('blockers done but a future date keeps it waiting', () => {
  const d = wakeDecision({ task: waiting({ dueDateTime: '2026-12-10T00:00:00Z' }), blockers: [done('A')], now: NOW });
  assert.equal(d.wake, false);
});

test('a passed date with no blockers wakes it', () => {
  const d = wakeDecision({ task: waiting({ dueDateTime: '2026-12-01T00:00:00Z' }), now: NOW });
  assert.equal(d.wake, true);
  assert.match(d.reason, /date/);
});

test('a passed date with an open blocker keeps it waiting', () => {
  const d = wakeDecision({ task: waiting({ dueDateTime: '2026-12-02T00:00:00Z' }), blockers: [open('ADEV-526')], now: NOW });
  assert.equal(d.wake, false);
});

test('no blocker and no date is left alone — nothing it waited on has happened', () => {
  assert.equal(wakeDecision({ task: waiting(), now: NOW }).wake, false);
});

test('an AWAITING-DEPLOY marker keeps it where it is', () => {
  const d = wakeDecision({ task: waiting(), blockers: [done('A')], comments: [{ content: 'AWAITING-DEPLOY: abc1234' }], now: NOW });
  assert.equal(d.wake, false);
});

test('only Waiting, open tasks are candidates', () => {
  assert.equal(wakeDecision({ task: waiting({ statusRole: 'doing' }), blockers: [done('A')], now: NOW }).wake, false);
  assert.equal(wakeDecision({ task: waiting({ completed: true }), blockers: [done('A')], now: NOW }).wake, false);
  assert.equal(wakeDecision({ task: waiting({ statusRole: 'Waiting' }), blockers: [done('A')], now: NOW }).wake, true);
});

test('the comment says why it came back', () => {
  assert.match(wakeComment('ADEV-507 is done'), /Back to \*\*Ready\*\*: ADEV-507 is done/);
});
