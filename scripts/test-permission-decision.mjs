// ADEV-249: a command the scheduled loop is not allowed to run becomes a decision on the task.
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  requestSignature, decisionComment, readAnswer, nextStep, hookOutput, taskFromClaims, worktreeTaskKey, approversOf, plainForm, AGENT_ID, waitingHandBack, resumeAfterWait, timeoutMessage, givesBackAfterWait, APPROVAL_WAIT_DEFAULT_SECONDS,
} from './lib/permission-decision.mjs';

const bash = { tool_name: 'Bash', tool_input: { command: 'curl -s https://example.com', description: 'Fetch it' } };
const sig = requestSignature(bash);
const asked = (id = 'c1', at = '2026-11-24T10:00:00Z') => ({
  id, authorId: AGENT_ID, author: { isAIAgent: true }, createdAt: at, content: decisionComment(bash),
});
const ok = new Set(['jon']);
const reply = (content, at = '2026-11-24T10:01:00Z', id = 'r1') => ({
  id, authorId: 'jon', author: { isAIAgent: false }, createdAt: at, content,
});

test('ADEV-249 the signature is stable for the same request and differs for another', () => {
  assert.equal(sig, requestSignature({ ...bash }));
  assert.match(sig, /^[0-9a-f]{8}$/);
  assert.notEqual(sig, requestSignature({ tool_name: 'Bash', tool_input: { command: 'rm -rf build' } }));
});

test('ADEV-640 a timeout or background flag does not make an approved command a new request', () => {
  // Jon allowed 7358f6bf for the task; the next run added timeout 300000, got a new id, and waited
  // 20 minutes unanswered.
  const cmd = { tool_name: 'Bash', tool_input: { command: 'node docs/design/empathy-states/generate.mjs', description: 'Render' } };
  const s = requestSignature(cmd);
  assert.equal(requestSignature({ ...cmd, tool_input: { ...cmd.tool_input, timeout: 300000 } }), s);
  assert.equal(requestSignature({ ...cmd, tool_input: { ...cmd.tool_input, run_in_background: true } }), s);
  assert.equal(requestSignature({ ...cmd, tool_input: { ...cmd.tool_input, description: 'Other words' } }), s);
});

test('ADEV-640 what changes what runs still changes the request', () => {
  const cmd = { tool_name: 'Bash', tool_input: { command: 'make' } };
  assert.notEqual(requestSignature({ tool_name: 'Bash', tool_input: { command: 'make', dangerouslyDisableSandbox: true } }), requestSignature(cmd));
  const edit = c => ({ tool_name: 'Edit', tool_input: { file_path: '/a', old_string: 'x', new_string: c } });
  assert.notEqual(requestSignature(edit('y')), requestSignature(edit('z')));
});

test('ADEV-249 the comment is a decision with the command and three numbered options', () => {
  const md = decisionComment(bash);
  assert.match(md, /^\*\*Decision:\*\*/);
  assert.ok(md.includes('curl -s https://example.com'));
  assert.match(md, /\n- \*\*1\.\*\* Allow once\n- \*\*2\.\*\* Allow for this task\n- \*\*3\.\*\* Deny\n/);
  assert.ok(md.includes(`Request \`${sig}\``));
});

test('ADEV-249 a long command is shortened, and backticks cannot break out of the code span', () => {
  const md = decisionComment({ tool_name: 'Bash', tool_input: { command: 'echo `x` ' + 'a'.repeat(900) } });
  assert.ok(md.length < 1200);
  assert.ok(!md.includes('`x`'));
});

test('ADEV-249 a tapped card or a typed number is the answer; words are passed on', () => {
  assert.deepEqual(readAnswer('1 — Allow once'), { choice: 1 });
  assert.deepEqual(readAnswer('2'), { choice: 2 });
  assert.deepEqual(readAnswer(' 3 - Deny'), { choice: 3 });
  assert.deepEqual(readAnswer('use wget instead'), { words: 'use wget instead' });
  assert.deepEqual(readAnswer('2 days is fine'), { words: '2 days is fine' });
});

test('ADEV-249 with nothing asked yet, it asks', () => {
  assert.deepEqual(nextStep(bash, [], new Set(), ok), { step: 'ask' });
});

test('ADEV-249 an unanswered question is waited on, not asked twice', () => {
  assert.deepEqual(nextStep(bash, [asked()], new Set(), ok), { step: 'wait', commentId: 'c1' });
});

test('ADEV-249 Allow once allows once, then the next identical request asks again', () => {
  const comments = [asked(), reply('1 — Allow once')];
  assert.deepEqual(nextStep(bash, comments, new Set(), ok), { step: 'allow', consume: 'r1' });
  assert.deepEqual(nextStep(bash, comments, new Set(['r1']), ok), { step: 'ask' });
});

test('ADEV-249 Allow for this task keeps allowing the same request', () => {
  const comments = [asked(), reply('2 — Allow for this task')];
  assert.deepEqual(nextStep(bash, comments, new Set(), ok), { step: 'allow' });
  assert.deepEqual(nextStep(bash, comments, new Set(['r1']), ok), { step: 'allow' });
});

test('ADEV-249 Deny and a reply in words both deny; words send the agent to the comment', () => {
  assert.equal(nextStep(bash, [asked(), reply('3 — Deny')], new Set(), ok).step, 'deny');
  const words = nextStep(bash, [asked(), reply('use the API script instead')], new Set(), ok);
  assert.equal(words.step, 'deny');
  // The words are not relayed through the tool result, which the model rightly distrusts; the
  // agent is sent to the comment, read as any instruction on the task.
  assert.ok(!words.message.includes('use the API script instead'));
  assert.match(words.message, /get_task_comments/);
  assert.equal(words.commentId, 'r1');
});

test('ADEV-249 only a person answers: the agent\'s own comments and earlier replies do not count', () => {
  const agentReply = { ...reply('1'), authorId: AGENT_ID, author: { isAIAgent: true } };
  assert.equal(nextStep(bash, [asked(), agentReply], new Set(), ok).step, 'wait');
  const before = reply('1', '2026-11-24T09:00:00Z');
  assert.equal(nextStep(bash, [before, asked()], new Set(), ok).step, 'wait');
});

test('ADEV-249 another request\'s question does not answer this one', () => {
  const other = { tool_name: 'Bash', tool_input: { command: 'rm -rf build' } };
  const comments = [{ ...asked(), content: decisionComment(other) }, reply('2')];
  assert.deepEqual(nextStep(bash, comments, new Set(), ok), { step: 'ask' });
});

test('ADEV-249 only the list\'s owner or an admin can answer; another member cannot approve', () => {
  const member = { ...reply('2 — Allow for this task'), authorId: 'member' };
  assert.equal(nextStep(bash, [asked(), member], new Set(), ok).step, 'wait');
  assert.equal(nextStep(bash, [asked(), reply('2')], new Set(), new Set()).step, 'wait');
  const task = { lists: [{ ownerId: 'jon', listMembers: [
    { userId: 'jon', role: 'admin' }, { userId: 'member', role: 'member' }, { userId: AGENT_ID, role: 'admin' },
    { userId: 'other-admin', role: 'admin' },
  ] }] };
  assert.deepEqual([...approversOf(task)].sort(), ['jon', 'other-admin']);
});

test('ADEV-249 the hook prints the PermissionRequest decision shape', () => {
  assert.deepEqual(hookOutput('allow'), {
    hookSpecificOutput: { hookEventName: 'PermissionRequest', decision: { behavior: 'allow' } },
  });
  assert.deepEqual(hookOutput('deny', 'no').hookSpecificOutput.decision, { behavior: 'deny', message: 'no' });
});

test('ADEV-249 the task asked on is the run\'s latest claim', () => {
  assert.equal(taskFromClaims('a\nb\n'), 'b');
  assert.equal(taskFromClaims(''), null);
});

// 2026-12-20: a batch run's subagents each work one task in their own worktree. Their requests were
// all asked on the run's latest claim, a web task Jon had already closed, so the cards for ADEV-1024,
// ADEV-984 and ADEV-1004 sat on ADEV-1015. A request that names a task's worktree is asked there.
test('a request in a task\'s worktree is asked on that task', () => {
  const claims = 'ADEV-1024\nADEV-984\nc911f74a-fb48-44ea-988c-507eb55472da\n';
  const req = cmd => ({ tool_name: 'Bash', tool_input: { command: cmd } });
  assert.equal(taskFromClaims(claims, req('git -C ../astrid-ios-worktrees/ADEV-984 add -A')), 'ADEV-984');
  assert.equal(taskFromClaims(claims, req('git -C ../astrid-ios-worktrees/adev-1024-two-view commit -F x')), 'ADEV-1024');
  assert.equal(taskFromClaims(claims, { tool_name: 'Edit', tool_input: { file_path: '/u/mycode/astrid-ios-worktrees/ADEV-1024/a.swift' } }), 'ADEV-1024');
  // No worktree in the request: the latest claim, as before.
  assert.equal(taskFromClaims(claims, req('npm run predeploy')), 'c911f74a-fb48-44ea-988c-507eb55472da');
  // Claims hold uuids in a real run: the hook looks the worktree's identifier up (worktreeTaskKey).
  assert.equal(worktreeTaskKey(req('git -C ../astrid-ios-worktrees/ADEV-984 add -A')), 'ADEV-984');
  assert.equal(worktreeTaskKey(req('git -C ../astrid-web-worktrees/android-ADEV-729 push')), 'ADEV-729');
  assert.equal(worktreeTaskKey(req('git -C ../astrid-ios-worktrees/fixall-batch status')), null);
  // A worktree for a task that is not the run's: never asked there.
  assert.equal(taskFromClaims(claims, req('git -C ../astrid-ios-worktrees/ADEV-7 add -A')), 'c911f74a-fb48-44ea-988c-507eb55472da');
});

// --- What stalled ADEV-328 for 13 hours (2026-11-27) -------------------------------------------
// Two requests waited 20 minutes each for a command that was allowed in its plain form, and the
// answer "Allow." was then read as a deny.

test('ADEV-328 stall: a typed option name is the answer, with or without a full stop', () => {
  assert.deepEqual(readAnswer('Allow.'), { choice: 1 });
  assert.deepEqual(readAnswer('allow once'), { choice: 1 });
  assert.deepEqual(readAnswer('Allow for this task'), { choice: 2 });
  assert.deepEqual(readAnswer('Deny!'), { choice: 3 });
  assert.deepEqual(readAnswer('yes'), { choice: 1 });
  assert.deepEqual(readAnswer('No'), { choice: 3 });
  // A sentence is still words: it may say something other than the option it starts with.
  assert.deepEqual(readAnswer('Allow core work and allow bash for this session'),
    { words: 'Allow core work and allow bash for this session' });
  assert.deepEqual(readAnswer('allow, but only the fetch'), { words: 'allow, but only the fetch' });
});

test('ADEV-328 stall: the question says a typed allow or deny counts', () => {
  assert.match(decisionComment(bash), /Typing \*\*allow\*\*, \*\*allow everything\*\* or \*\*deny\*\* works too/);
});

const parent = '/Users/someone/code';
const cmd = command => ({ tool_name: 'Bash', tool_input: { command } });

test('ADEV-328 stall: an absolute path to a sibling checkout is sent back as the relative one', () => {
  const hint = plainForm(cmd(`git -C ${parent}/astrid-core grep -n goal_links origin/main -- crates`), { parentDir: parent });
  assert.match(hint, /\.\.\/astrid-core/);
  assert.ok(!hint.includes(parent), 'the hint does not repeat the machine path');
  assert.equal(plainForm(cmd('git -C ../astrid-core fetch origin'), { parentDir: parent }), null);
});

test('ADEV-328 stall: a chained, piped or redirected command is sent back to be split', () => {
  for (const c of [
    'git -C ../astrid-core fetch origin -q && git -C ../astrid-core grep -n x origin/main | head -60',
    'cargo test; echo done',
    'git log --oneline > /tmp/out.txt',
    'echo $(git rev-parse HEAD)',
    'git status\ngit diff',
  ]) assert.match(plainForm(cmd(c), { parentDir: parent }), /one plain command/, c);
});

test('ADEV-328 stall: operators inside quotes are not operators, and other tools get no hint', () => {
  assert.equal(plainForm(cmd(`git -C ../astrid-core grep -n -e "a|b" -e 'x && y' origin/main`), { parentDir: parent }), null);
  assert.equal(plainForm(cmd('git commit -m "fix; and more > less"'), { parentDir: parent }), null);
  assert.equal(plainForm({ tool_name: 'WebFetch', tool_input: { url: 'https://example.com/a|b' } }, { parentDir: parent }), null);
  assert.equal(plainForm(cmd('curl -s https://example.com'), { parentDir: parent }), null);
});

test('ADEV-328 stall: the board helpers\' own `cd ../astrid-web &&` form is left alone', () => {
  assert.equal(plainForm(cmd('cd ../astrid-web && npx tsx scripts/post-list-message.ts abc "two\nlines"'), { parentDir: parent }), null);
  assert.match(plainForm(cmd('cd ../astrid-web && npx tsx scripts/ready-tasks.ts | tail -5'), { parentDir: parent }), /one plain command/);
});

// Jon, 2026-12-06: "we can also give claude [the] capability to approve more that are safe."
// A command that only reads is allowed without asking: nobody should wait 20 minutes on `ls`.
import { safeToAllow } from './lib/permission-decision.mjs';
const sh = command => ({ tool_name: 'Bash', tool_input: { command } });

test('safe: read-only commands are allowed without asking, chained or piped', () => {
  for (const c of [
    'ls -la ../astrid-web/scripts',
    'git -C ../astrid-core log --oneline -5 origin/main',
    'git log --oneline -20 | head -5',
    'git status --short && git diff --stat',
    'cd ../astrid-web && git show HEAD --stat',
    'grep -rn "attentionReason" ../astrid-web/lib 2>/dev/null | head -20',
    'find . -name "*.swift" -newer Package.swift',
    "sed -n '10,40p' scripts/run-tests.sh",
    'gh pr view 574 --json state,mergedAt',
    'gh run list --limit 5',
    'xcrun simctl list devices booted',
    'xcrun xcresulttool get test-results summary --path build/x.xcresult',
    'launchctl list',
    'pmset -g',
    'wc -l scripts/*.mjs',
    'git branch --show-current',
    'npm run fixall:status',
  ]) assert.ok(safeToAllow(sh(c)), c);
});

test('safe: anything that writes, runs code, reaches the network or deletes is still asked', () => {
  for (const c of [
    'rm -rf build',
    'git push origin main',
    'git checkout -- .',
    'git branch -D old',
    'git reset --hard',
    'find . -name x -delete',
    'find . -exec rm {} ;',
    "sed -i '' s/a/b/ file",
    'sort -o out.txt in.txt',
    'ls > files.txt',
    'cat a >> b',
    'echo $(whoami)',
    'ls `pwd`',
    'curl -s https://example.com',
    'gh pr merge 1',
    'gh api repos/x/y -X DELETE',
    'npm run land',
    'node scripts/close-built-tasks.mjs',
    'awk \'{system("rm x")}\' f',
    'xargs rm < list',
    'git log | sh',
    'xcrun simctl erase all',
    'rg --pre ./run.sh foo',
    'tree -o out.txt',
    'uniq in.txt out.txt',
    'sysctl -w kern.x=1',
    'git fetch --upload-pack=./evil origin',
    'git -c core.pager=sh log',
    'ls &',
  ]) assert.equal(safeToAllow(sh(c)), null, c);
});

test('safe: secrets are never read without asking', () => {
  for (const c of [
    'cat ../astrid-web/.env.local',
    'grep KEY .env',
    'cat ~/Downloads/key.pem',
    'ls ~/.ssh',
    'security find-generic-password -s astrid-agent-coder-key -w',
    'printenv',
    'env',
    'grep -rn ASTRID_OAUTH_CLIENT_SECRET ../astrid-web',
  ]) assert.equal(safeToAllow(sh(c)), null, c);
});

test('safe: the file tools read anything but a secret, and never write', () => {
  assert.ok(safeToAllow({ tool_name: 'Read', tool_input: { file_path: '/Users/x/mycode/astrid-core/src/lib.rs' } }));
  assert.ok(safeToAllow({ tool_name: 'Grep', tool_input: { pattern: 'foo', path: '/Users/x/mycode/astrid-core' } }));
  assert.equal(safeToAllow({ tool_name: 'Read', tool_input: { file_path: '/Users/x/mycode/astrid-web/.env.local' } }), null);
  assert.equal(safeToAllow({ tool_name: 'Write', tool_input: { file_path: '/tmp/x', content: 'y' } }), null);
  assert.equal(safeToAllow({ tool_name: 'Edit', tool_input: { file_path: '/tmp/x' } }), null);
});

// 2026-12-09 (ADEV-729): a run waited 20 minutes on Jon's answer with the task in Doing, assigned
// to Claude, so the card never said "Waiting on you". While it waits, the task is handed to the
// list's owner in the Inbox (an agent's hand-back, which the server marks agent_question), and
// given back to the agent in Doing once the wait ends.
const doing = (over = {}) => ({ id: 't1', statusRole: 'doing', assigneeId: AGENT_ID, completed: false, lists: [{ ownerId: 'jon', listMembers: [] }], ...over });

test('a run waiting on a person hands the task to the list owner in the Inbox, signed by the agent', () => {
  assert.deepEqual(waitingHandBack(doing()), { assigneeId: 'jon', statusRole: null, aiAgentId: AGENT_ID });
});

test('no hand-back when the task is not the agent\'s in Doing, or has no owner', () => {
  assert.equal(waitingHandBack(doing({ statusRole: 'ready' })), null);
  assert.equal(waitingHandBack(doing({ assigneeId: 'someone' })), null);
  assert.equal(waitingHandBack(doing({ completed: true })), null);
  assert.equal(waitingHandBack(doing({ lists: [{ ownerId: null, listMembers: [] }] })), null);
});

test('after the wait the task goes back to the agent in Doing, whether or not the tap reassigned it', () => {
  const back = { assigneeId: AGENT_ID, statusRole: 'doing', aiAgentId: AGENT_ID };
  assert.deepEqual(resumeAfterWait(doing({ statusRole: null, assigneeId: 'jon' }), 'jon'), back);
  assert.deepEqual(resumeAfterWait(doing({ statusRole: null, assigneeId: AGENT_ID }), 'jon'), back);
});

test('a person who moved the task on while it waited is not overridden', () => {
  assert.equal(resumeAfterWait(doing({ statusRole: 'waiting', assigneeId: 'jon' }), 'jon'), null);
  assert.equal(resumeAfterWait(doing({ statusRole: null, assigneeId: 'amy' }), 'jon'), null);
  assert.equal(resumeAfterWait(doing({ statusRole: null, assigneeId: 'jon', completed: true }), 'jon'), null);
});

// ADEV-729 (2026-12-08/09): a four-step chore on the Mac came back to Jon seven times in 21 hours.
// "Allow for this task" covers one exact command, so every next command (even gui/501 → gui/502)
// was a new question, and each answer waited for the next tick. Option 4 covers the whole task:
// one tap, and the rest of the task's commands run (the settings deny list still refuses its own).
const other = { tool_name: 'Bash', tool_input: { command: 'git -C ../astrid-android push -u origin agent/x' } };

test('ADEV-729 the card offers a fourth option that covers everything this task needs', () => {
  const card = decisionComment(bash);
  assert.match(card, /- \*\*3\.\*\* Deny/, 'Deny keeps its number, so an old card answered 3 still denies');
  assert.match(card, /- \*\*4\.\*\* Allow everything this task needs/);
  assert.equal(readAnswer('4 — Allow everything this task needs').choice, 4);
  assert.equal(readAnswer('allow everything').choice, 4);
  assert.equal(readAnswer('Allow all').choice, 4);
});

test('ADEV-729 after option 4, a different command on the same task runs without asking', () => {
  const thread = [asked(), reply('4 — Allow everything this task needs')];
  assert.deepEqual(nextStep(other, thread, new Set(), ok), { step: 'allow' });
  assert.deepEqual(nextStep(bash, thread, new Set(), ok), { step: 'allow' });
});

test('ADEV-729 option 4 counts only from an approver, and only answering one of the run\'s cards', () => {
  const stranger = { ...reply('4 — Allow everything this task needs'), authorId: 'amy' };
  assert.deepEqual(nextStep(other, [asked(), stranger], new Set(), ok), { step: 'ask' });
  // A "4" typed before any card was posted answers nothing.
  assert.deepEqual(nextStep(other, [reply('4', '2026-11-24T09:00:00Z'), asked('c1', '2026-11-24T10:00:00Z')], new Set(), ok).step, 'ask');
});

test('ADEV-729 "Allow for this task" still covers only the same command', () => {
  const thread = [asked(), reply('2 — Allow for this task')];
  assert.deepEqual(nextStep(bash, thread, new Set(), ok), { step: 'allow' });
  assert.deepEqual(nextStep(other, thread, new Set(), ok), { step: 'ask' });
});

// ADEV-745 (2026-12-10): a card asked at 08:24 went unanswered for 20 minutes. The hook then gave
// the task back to the agent, so "Waiting on you" vanished while the card was still open.
test('ADEV-745 the task goes back to the agent only when the card was answered', () => {
  assert.equal(givesBackAfterWait({ step: 'allow' }), true)
  assert.equal(givesBackAfterWait({ step: 'deny', message: 'no' }), true)
  assert.equal(givesBackAfterWait({ step: 'wait' }), false)
})

test('ADEV-745 the card is a marked hand-back, so a later answer resumes the task', () => {
  const lines = decisionComment(bash).trimEnd().split('\n')
  assert.equal(lines.at(-1), `AGENT-HANDBACK: claude`)
})

test('ADEV-745 a timed-out run is told the task is already with its owner, and stops', () => {
  const kept = timeoutMessage('abc123', 20, true)
  assert.match(kept, /already handed back/i)
  assert.match(kept, /stop working this task/i)
  assert.doesNotMatch(kept, /assign-task/)
  // When the hand-over itself failed, the run still hands back the old way.
  assert.match(timeoutMessage('abc123', 20, false), /assign-task\.ts --handback/)
})

// Jon, 2026-12-19: "It should never block on waiting on user. It should just pick up new tasks
// until ready is empty." On 2026-12-18 a run sat 20 minutes on an unanswered card for ADEV-956,
// then reported FAILED, which ended the chain with three tasks still in Ready.
test('2026-12-19 an unanswered card is a hand-back, not a failure: take the next Ready task', () => {
  for (const handedBack of [true, false]) {
    const message = timeoutMessage('abc123', 2, handedBack)
    assert.match(message, /not a failure/i)
    assert.match(message, /next Ready task/i)
    assert.match(message, /does not count toward ASTRID_FIXALL_MAX_TASKS/)
    assert.match(message, /RESULT: OK/)
  }
})

test('2026-12-19 the hook waits a short grace for a quick tap, not 20 minutes', () => {
  assert.ok(APPROVAL_WAIT_DEFAULT_SECONDS <= 120, `waits ${APPROVAL_WAIT_DEFAULT_SECONDS}s`)
  assert.ok(APPROVAL_WAIT_DEFAULT_SECONDS > 0)
})

// 2026-12-19: Jon tapped "4" on a card for ADEV-963. The server took his answer to the hand-back
// and put the task in Ready, assigned to the agent. The give-back saw Ready, read it as a person
// moving the task on, and left it there: the run went on working a task the board showed in Ready,
// with no claim, while "nothing in Doing" — and any other loop could have claimed it.
test('2026-12-19 an answered card that the server moved to Ready goes back to Doing', () => {
  const back = { assigneeId: AGENT_ID, statusRole: 'doing', aiAgentId: AGENT_ID };
  const task = (over) => ({ completed: false, statusRole: 'ready', assigneeId: AGENT_ID, ...over });
  assert.deepEqual(resumeAfterWait(task(), 'jon'), back);
  // Ready but given to someone else is still a person's move.
  assert.equal(resumeAfterWait(task({ assigneeId: 'amy' }), 'jon'), null);
  assert.equal(resumeAfterWait(task({ assigneeId: 'jon' }), 'jon'), null);
});
