// test-close-built-tasks.mjs — pins the rules in scripts/lib/built-task-closer.mjs.
//
// Doing filled up because closing a task waited on a session the quiet loop never started
// (2026-09-27). The closer runs unattended every tick, so what it must NOT close matters as much
// as what it must: a reopened task, a task with no marker, a build that does not carry the fix.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { agentMayComplete, alreadyLive, awaitingSha, buildCarrying, closeRequests, closingComment, testingRequests } from './lib/built-task-closer.mjs';

const AGENT = 'ai-agent-claude';
const c = (createdAt, content, extra = {}) => ({ createdAt, content, authorId: AGENT, systemEventType: null, ...extra });
const marker = sha => `## Merged and pushed\n\n...\n\n**Awaiting build:** \`${sha}\``;

test('a marker from the agent names the fix commit', () => {
  assert.equal(awaitingSha([c('2026-09-27T10:00:00Z', marker('ABC1234'))], AGENT), 'abc1234');
});

// ADEV-635: a report wrote the sha without backticks and the task sat in Doing after its builds.
test('a marker without backticks still names the fix commit', () => {
  const bare = '**Awaiting build:** c4d5919400a7c25a4725b78d98cf40c9713c1d61\n\n- detail';
  assert.equal(awaitingSha([c('2026-12-06T16:26:42Z', bare)], AGENT), 'c4d5919400a7c25a4725b78d98cf40c9713c1d61');
});

test('a word that only starts with hex is not a sha', () => {
  assert.equal(awaitingSha([c('2026-12-06T16:26:42Z', '**Awaiting build:** deadbeefxyz')], AGENT), null);
});

test('no marker leaves the task alone', () => {
  assert.equal(awaitingSha([c('2026-09-27T10:00:00Z', '## Strategy')], AGENT), null);
});

// An interactive session posts through the astrid MCP or the OAuth comment script, and both
// write as Jon, not as the agent. Requiring the agent's id left AITD-454/458/459 in Doing after
// their builds were VALID, logging "no Awaiting build marker" every tick (2026-10-04).
test('a marker counts whoever posted it', () => {
  assert.equal(awaitingSha([c('2026-09-27T10:00:00Z', marker('abc1234'), { authorId: 'person' })]), 'abc1234');
});

test('a person\'s newer marker wins over the agent\'s older one', () => {
  assert.equal(awaitingSha([
    c('2026-09-27T10:00:00Z', marker('aaaaaaa')),
    c('2026-09-27T12:00:00Z', marker('bbbbbbb'), { authorId: 'person' }),
  ]), 'bbbbbbb');
});

test('the newest marker wins', () => {
  assert.equal(awaitingSha([
    c('2026-09-27T10:00:00Z', marker('aaaaaaa')),
    c('2026-09-27T12:00:00Z', marker('bbbbbbb')),
  ], AGENT), 'bbbbbbb');
});

test('a reopened task is not closed on the fix that missed', () => {
  assert.equal(awaitingSha([
    c('2026-09-27T10:00:00Z', marker('aaaaaaa')),
    c('2026-09-27T11:00:00Z', 'Claude Agent marked this as complete', { authorId: null, systemEventType: 'COMPLETED' }),
  ], AGENT), null);
});

test('a new marker after the reopen counts again', () => {
  assert.equal(awaitingSha([
    c('2026-09-27T10:00:00Z', marker('aaaaaaa')),
    c('2026-09-27T11:00:00Z', 'done', { authorId: null, systemEventType: 'COMPLETED' }),
    c('2026-09-27T13:00:00Z', marker('ccccccc')),
  ], AGENT), 'ccccccc');
});

// ADEV-360: Jon answered the agent's completion comment with "we want a button on all
// platforms", and the next tick would have closed the task on the build he was asking to change.
// A person's comment newer than the marker, with no agent reply after it, holds the close.
test('ADEV-360: an unanswered person\'s comment after the marker holds the close', () => {
  assert.equal(awaitingSha([
    c('2026-11-28T07:30:00Z', marker('a6aec22')),
    c('2026-11-28T07:55:00Z', 'The ui is text but we want a button', { authorId: 'person' }),
  ]), null);
});

test('ADEV-360: once an agent answers the person, the marker counts again', () => {
  assert.equal(awaitingSha([
    c('2026-11-28T07:30:00Z', marker('a6aec22')),
    c('2026-11-28T07:45:00Z', 'Test', { authorId: 'person' }),
    c('2026-11-28T07:48:00Z', 'Your "Test" comment came through.'),
  ]), 'a6aec22');
});

test('ADEV-360: system events after the marker do not hold the close', () => {
  assert.equal(awaitingSha([
    c('2026-11-28T07:30:00Z', marker('a6aec22')),
    c('2026-11-28T07:40:00Z', 'Jon Paris changed the due date', { authorId: null }),
  ]), 'a6aec22');
});

const builds = [
  { number: '1074', state: 'VALID', sha: 'run1074' },
  { number: '1072', state: 'VALID', sha: 'run1072' },
  { number: '1076', state: 'PROCESSING', sha: 'run1076' },
];

test('picks the first VALID build that carries the fix', () => {
  const carries = (fix, run) => ['run1074', 'run1076'].includes(run);
  assert.equal(buildCarrying('fix', builds, carries)?.number, '1074');
});

test('a build still processing does not count', () => {
  const carries = (fix, run) => run === 'run1076';
  assert.equal(buildCarrying('fix', builds, carries), null);
});

test('no build carrying the fix means wait', () => {
  assert.equal(buildCarrying('fix', builds, () => false), null);
});

test('the comment names the builds and the commit', () => {
  const text = closingComment({ sha: 'abcdef123', ios: { number: '1074' }, mac: { number: '1075' } });
  assert.match(text, /iOS build \*\*1074\*\* and Mac build \*\*1075\*\*/);
  assert.match(text, /`abcdef1`/);
  assert.doesNotMatch(text, /shipped/i);
});

// ── The build watch (2026-12-06) ─────────────────────────────────────────────────────────────
// Jon, 2026-12-05: "what is up? why stuck in doing for so long?" Xcode Cloud can skip a workflow
// on a push or fail the run, and the closer waited in silence. Now a task whose fix has no build
// says why on the task, once, and a push that started no run gets its Internal builds started.
import { buildWatch, watchComment, watchSaid, BUILD_WATCH_MINUTES } from './lib/built-task-closer.mjs';

const T0 = Date.parse('2026-12-06T10:00:00Z');
const later = minutes => T0 + minutes * 60_000;
const run = (workflow, number, sha, progress = 'COMPLETE', completion = 'SUCCEEDED') =>
  ({ workflow, number, sha, progress, completion });
const INTERNAL = ['iOS Internal testers', 'Mac app internal testers'];
const carriesFix = (fix, r) => r === 'withfix';
const watch = (over = {}) => buildWatch({
  sha: 'f0e1234', markerAt: T0, now: later(BUILD_WATCH_MINUTES + 1), runs: [], contains: carriesFix,
  onDevBranch: true, said: new Set(), internal: INTERNAL, ...over,
});

test('build watch: a run carrying the fix that is still going means wait', () => {
  assert.deepEqual(watch({ runs: [run('iOS Internal testers', 1608, 'withfix', 'RUNNING', null)] }), { action: 'wait' });
});

test('build watch: a run that succeeded is processing in App Store Connect — wait', () => {
  assert.deepEqual(watch({ runs: [run('iOS Internal testers', 1608, 'withfix')] }), { action: 'wait' });
});

test('build watch: every run carrying the fix failed — say so once, naming the runs', () => {
  const runs = [run('iOS Internal testers', 1608, 'withfix', 'COMPLETE', 'FAILED'),
    run('Mac app internal testers', 1609, 'withfix', 'COMPLETE', 'CANCELED'),
    run('iOS Internal testers', 1600, 'older', 'COMPLETE', 'SUCCEEDED')];
  const v = watch({ runs });
  assert.equal(v.action, 'say');
  assert.equal(v.kind, 'failed');
  assert.deepEqual(v.runs.map(r => r.number), [1608, 1609]);
  assert.deepEqual(watch({ runs, said: new Set(['failed']) }), { action: 'wait' });
});

test('build watch: no run yet, but the push is recent — wait', () => {
  assert.deepEqual(watch({ now: later(30) }), { action: 'wait' });
});

test('build watch: a push Xcode Cloud missed is started after 40 minutes, not 90 (Jon, 2026-12-08)', () => {
  // cf811bd9 was pushed at 07:12 and Xcode Cloud started no run; a normal push starts within a
  // minute, and the slowest webhook seen was ~36 minutes. 90 minutes cost the build an hour.
  assert.equal(BUILD_WATCH_MINUTES, 40);
  assert.deepEqual(watch({ now: later(39) }), { action: 'wait' });
  assert.deepEqual(watch({ now: later(41) }), { action: 'trigger', workflows: INTERNAL });
});

test('build watch: no run long after the push — start the Internal builds, once', () => {
  assert.deepEqual(watch(), { action: 'trigger', workflows: INTERNAL });
  assert.deepEqual(watch({ said: new Set(['triggered']) }), { action: 'wait' });
});

test('build watch: only the workflows that have no run carrying the fix are started', () => {
  const runs = [run('Mac app internal testers', 1609, 'withfix', 'RUNNING', null)];
  assert.deepEqual(watch({ runs }), { action: 'wait' });
});

test('build watch: a fix that never reached iosdev/macdev is said, not triggered', () => {
  const v = watch({ onDevBranch: false });
  assert.equal(v.action, 'say');
  assert.equal(v.kind, 'unpushed');
  assert.deepEqual(watch({ onDevBranch: false, said: new Set(['unpushed']) }), { action: 'wait' });
});

test('build watch: comments carry a marker the next tick reads back, per commit', () => {
  const text = watchComment({ sha: 'f0e1234abcd', kind: 'failed',
    runs: [run('iOS Internal testers', 1608, 'withfix', 'COMPLETE', 'FAILED')] });
  assert.match(text, /iOS Internal testers/);
  assert.match(text, /1608/);
  const said = watchSaid([c('2026-12-06T12:00:00Z', text)], 'f0e1234abcd');
  assert.deepEqual([...said], ['failed']);
  assert.equal(watchSaid([c('2026-12-06T12:00:00Z', text)], '0abc999').size, 0);
});

test('build watch: its own comment never counts as an agent answering a person (ADEV-360)', () => {
  assert.equal(awaitingSha([
    c('2026-12-06T10:00:00Z', marker('f0e1234')),
    c('2026-12-06T11:00:00Z', 'This still scrolls wrong', { authorId: 'person' }),
    c('2026-12-06T12:00:00Z', watchComment({ sha: 'f0e1234', kind: 'triggered', workflows: INTERNAL })),
  ]), null);
});

// ADEV-772: the closing comment and the completion went out unsigned, so the server signed them
// as the OAuth client's owner. "In TestFlight: iOS build N" and "marked this as complete" read as
// Jon, and the fleet throughput report credited him with 27 of 38 iOS completions in a week.
test('the closing comment and the completion are both signed as the agent (ADEV-772)', () => {
  const [comment, complete] = closeRequests({ taskId: 't1', sha: 'abc1234', ios: { number: 1641 }, mac: null, agentId: AGENT, complete: true });
  assert.equal(comment.path, '/api/v1/tasks/t1/comments');
  assert.equal(comment.method, 'POST');
  assert.equal(JSON.parse(comment.body).aiAgentId, AGENT);
  assert.equal(JSON.parse(comment.body).type, 'MARKDOWN');
  assert.equal(complete.path, '/api/v1/tasks/t1');
  assert.equal(complete.method, 'PUT');
  assert.deepEqual(JSON.parse(complete.body), { completed: true, aiAgentId: AGENT });
});

// ── ADEV-781: landed work moves to Testing; Done is a person's move ───────────────────────────
// Jon, 2026-12-10: "Humans can move to done." The rule is astrid-web docs/FIXALL_WORKFLOW.md →
// "Work on main moves to Testing; only a person moves it to Done" (ADEV-783).

test('only a repeating task or one closed as not done is still completed by the agent (ADEV-781)', () => {
  assert.equal(agentMayComplete({ repeating: 'never' }), false);
  assert.equal(agentMayComplete({}), false);
  assert.equal(agentMayComplete({ repeating: 'weekly' }), true);
  assert.equal(agentMayComplete({ repeating: 'never', closedReason: 'duplicate' }), true);
});

test('moving to Testing is a signed status write, and wakes each open task it blocks (ADEV-781)', () => {
  const requests = testingRequests({
    task: { id: 'x', blocks: [{ id: 'f1', completed: false }, { id: 'f2', completed: true }, { id: 'f3' }] },
    agentId: AGENT,
  });
  assert.deepEqual(requests.map(r => `${r.method} ${r.path}`), [
    'PUT /api/v1/tasks/x', 'DELETE /api/v1/tasks/f1/blockers/x', 'DELETE /api/v1/tasks/f3/blockers/x',
  ]);
  assert.deepEqual(JSON.parse(requests[0].body), { statusRole: 'testing', aiAgentId: AGENT });
});

test('a VALID build is reported with one signed comment, and the task is not completed (ADEV-781)', () => {
  const requests = closeRequests({ taskId: 't1', sha: 'abc1234def', ios: { number: 1641 }, mac: { number: 1642 }, agentId: AGENT, complete: false });
  assert.deepEqual(requests.map(r => `${r.method} ${r.path}`), ['POST /api/v1/tasks/t1/comments']);
  const body = JSON.parse(requests[0].body);
  assert.equal(body.aiAgentId, AGENT);
  assert.match(body.content, /iOS build \*\*1641\*\*/);
  assert.match(body.content, /\*\*Live in TestFlight:\*\* `abc1234def`/);
  assert.doesNotMatch(body.content, /Closing/);
});

test('a build already reported for this fix is not reported again (ADEV-781)', () => {
  const live = JSON.parse(closeRequests({ taskId: 't', sha: 'abc1234', ios: { number: 1 }, mac: null, agentId: AGENT, complete: false })[0].body).content;
  assert.equal(alreadyLive([c('2026-12-10T06:00:00Z', live)], 'abc1234'), true);
  assert.equal(alreadyLive([c('2026-12-10T06:00:00Z', live)], 'def5678'), false, 'a newer fix is reported anew');
  assert.equal(alreadyLive([], 'abc1234'), false);
});
