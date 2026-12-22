// Self-test for appstore-submit.mjs (ADEV-921): which version record a submission uses, and what
// stops one. Nothing here talks to Apple.
import test from 'node:test';
import assert from 'node:assert/strict';
import { planVersion, submitProblem } from './appstore-submit.mjs';

const live = { id: 'a', version: '1.9.6', state: 'READY_FOR_SALE' };
const rejected = { id: 'b', version: '1.9.7', state: 'REJECTED' };

test('ADEV-921 a rejected version is renamed, since Apple allows one in the works', () => {
  assert.deepEqual(planVersion([rejected, live], '1.9.8'), { action: 'rename', id: 'b', from: '1.9.7' });
});

test('ADEV-921 an editable version with the number is reused, and with none open one is created', () => {
  assert.deepEqual(planVersion([rejected, live], '1.9.7'), { action: 'reuse', id: 'b' });
  assert.deepEqual(planVersion([live], '1.9.8'), { action: 'create' });
});

test('ADEV-921 a released number, or a version already with Apple, is refused', () => {
  assert.equal(planVersion([live], '1.9.6').action, 'refuse');
  for (const state of ['WAITING_FOR_REVIEW', 'IN_REVIEW', 'PENDING_DEVELOPER_RELEASE']) {
    const plan = planVersion([{ id: 'c', version: '1.9.7', state }, live], '1.9.8');
    assert.equal(plan.action, 'refuse', state);
    assert.match(plan.why, new RegExp(state));
  }
});

const ready = {
  version: '1.9.8', state: 'REJECTED',
  build: { number: '1806', state: 'VALID', expired: false },
  notes: [{ locale: 'en-US', whatsNew: '• Add tasks by voice' }],
};

test('ADEV-921 submit takes only the named version with the named VALID build and its notes', () => {
  assert.equal(submitProblem(ready, '1.9.8', '1806'), null);
  assert.match(submitProblem(undefined, '1.9.8', '1806'), /run prepare first/);
  assert.match(submitProblem({ ...ready, state: 'WAITING_FOR_REVIEW' }, '1.9.8', '1806'), /WAITING_FOR_REVIEW/);
  assert.match(submitProblem({ ...ready, build: undefined }, '1.9.8', '1806'), /no build/);
  assert.match(submitProblem(ready, '1.9.8', '1805'), /1806 attached, not 1805/);
  assert.match(submitProblem({ ...ready, build: { ...ready.build, state: 'PROCESSING' } }, '1.9.8', '1806'), /not VALID/);
  assert.match(submitProblem({ ...ready, build: { ...ready.build, expired: true } }, '1.9.8', '1806'), /expired/);
  assert.match(submitProblem({ ...ready, notes: [{ locale: 'en-US', whatsNew: ' ' }] }, '1.9.8', '1806'), /What's New/);
});
