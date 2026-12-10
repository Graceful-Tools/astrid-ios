// built-task-closer.mjs — the decisions behind scripts/close-built-tasks.mjs, kept free of
// network and git so scripts/test-close-built-tasks.mjs can pin them.
//
// Since ADEV-781 a landed task waits in Testing, and a VALID build carrying its commit is reported
// there; only a person completes it. Before that it stayed in Doing until the build (2026-09-21).
// Closing it used to be a step inside a session, and the scheduled loop only starts a session
// when the queue has work — so on a quiet board nothing ever came back to close them, and Doing
// filled up until a person noticed (Jon, 2026-09-27: "Make sure the fixall script resolves the
// doing tasks"). The loop now does it on every tick, without a session, from these rules.

/** The line a session ends its "merged and pushed" comment with. The sha is the fix commit. */
// The backticks are optional: ADEV-635's report wrote the sha bare and sat in Doing for six hours
// after builds 1608/1609 carried it (2026-12-06). `\b` keeps a longer word from passing as a sha.
export const AWAITING_BUILD = /\*\*Awaiting build:\*\*\s*`?([0-9a-f]{7,40})\b`?/i;

/**
 * The fix commit this task is waiting on, or null when it should be left alone.
 *
 * Only the NEWEST marker counts, and only when it is newer than the task's last completion: a
 * reopened task still carries the marker for the fix that missed, and closing it on that build
 * would undo the reopen before anyone had worked it.
 *
 * A person's comment newer than the marker that no agent has answered holds the close (ADEV-360):
 * the run that answers it either posts a new marker or replies, and the replied-to marker counts.
 *
 * Any author's marker counts unless `authorId` is given. Interactive sessions post through the
 * astrid MCP or the OAuth comment script, and both write as Jon, so an agent-only rule left
 * their tasks in Doing after the build was VALID (AITD-454/458/459, 2026-10-04).
 */
export function awaitingSha(comments, authorId) {
  const at = c => Date.parse(c.createdAt) || 0;
  const lastCompleted = Math.max(0, ...comments
    .filter(c => c.systemEventType === 'COMPLETED')
    .map(at));
  const markers = comments
    .filter(c => (authorId == null || c.authorId === authorId) && AWAITING_BUILD.test(c.content ?? ''))
    .sort((a, b) => at(b) - at(a));
  const newest = markers[0];
  if (!newest || at(newest) <= lastCompleted) return null;
  // A person spoke after the marker and no agent has answered yet: they may be asking for more
  // than the build carries (ADEV-360, "we want a button on all platforms"). Leave it for a session.
  const lastSpoken = comments
    .filter(c => c.authorId && !c.systemEventType && at(c) > at(newest) && !BUILD_WATCH.test(c.content ?? ''))
    .sort((a, b) => at(b) - at(a))[0];
  if (lastSpoken && !String(lastSpoken.authorId).startsWith('ai-agent-')) return null;
  return newest.content.match(AWAITING_BUILD)[1].toLowerCase();
}

/**
 * The lowest-numbered VALID build that contains `sha`, or null.
 *
 * `builds` is [{ number, state, sha }]: the sha comes from the Xcode Cloud run of the same
 * number (a build number IS its run number). `contains(fix, runSha)` is
 * `git merge-base --is-ancestor` — never a subject-line match, since one build carries several
 * tasks and its own message usually names a different one.
 */
export function buildCarrying(sha, builds, contains) {
  return builds
    .filter(b => b.state === 'VALID' && b.sha)
    .sort((a, b) => Number(a.number) - Number(b.number))
    .find(b => contains(sha, b.sha)) ?? null;
}

/** The completion comment — names the build, never says it shipped. */
export function closingComment({ sha, ios, mac }) {
  const builds = [ios && `iOS build **${ios.number}**`, mac && `Mac build **${mac.number}**`]
    .filter(Boolean).join(' and ');
  return `## In TestFlight: ${builds} (scheduled /fixall)\n\n` +
    `${builds} ${ios && mac ? 'are' : 'is'} **VALID** and contain${ios && mac ? '' : 's'} ` +
    `\`${sha.slice(0, 7)}\` (checked with \`git merge-base --is-ancestor\`). Closing.\n\n` +
    `If it doesn't look right in the build, reopen this and say what you saw.`;
}

// ── The build watch ───────────────────────────────────────────────────────────────────────────
// Jon, 2026-12-05: "what is up? why stuck in doing for so long?" Xcode Cloud can start no run for
// a push (memory: it skipped a workflow on 2026-11-24) or fail one, and the closer used to wait
// in silence. So a task whose fix has no VALID build says why on the task, once per commit and
// reason, and a push that started no run gets its Internal workflows started.

/**
 * How long after the marker a missing run counts as skipped rather than queued. 40, not 90 (Jon,
 * 2026-12-08, after cf811bd9 sat unbuilt for an hour): a normal push starts its run within a
 * minute, and the slowest webhook seen took ~36 minutes, so 40 still avoids starting a duplicate.
 */
// ── Testing (ADEV-781; the shared rule is astrid-web docs/FIXALL_WORKFLOW.md → "Work on main
// moves to Testing; only a person moves it to Done", ADEV-783) ─────────────────────────────────
// Landed work moves to Testing, and the tasks waiting on it wake, because its code is on main. A
// VALID build is reported once, and the task stays in Testing: Done is a person's move.

/** A repeating task (it rolls to its next date only when completed) or one closed as not done. */
export function agentMayComplete(task) {
  return Boolean(task?.closedReason) || (task?.repeating != null && task.repeating !== 'never');
}

/** The line a "live in TestFlight" comment carries, so the same fix is reported once. */
export const LIVE_IN_TESTFLIGHT = /\*\*Live in TestFlight:\*\*\s*`([0-9a-f]{7,40})`/i;

/** Whether a comment already reported a build carrying `sha`. */
export function alreadyLive(comments, sha) {
  return comments.some(c => (c.content ?? '').match(LIVE_IN_TESTFLIGHT)?.[1]?.toLowerCase() === sha.toLowerCase());
}

/** The report for a task that stays in Testing: which build to try, and that Done is a person's call. */
export function liveComment({ sha, ios, mac }) {
  const builds = [ios && `iOS build **${ios.number}**`, mac && `Mac build **${mac.number}**`]
    .filter(Boolean).join(' and ');
  return `## In TestFlight: ${builds} (scheduled /fixall)\n\n` +
    `${builds} ${ios && mac ? 'are' : 'is'} **VALID** and contain${ios && mac ? '' : 's'} ` +
    `\`${sha.slice(0, 7)}\` (checked with \`git merge-base --is-ancestor\`). Ready to try.\n\n` +
    `This stays in Testing: move it to Done when it's right, or reopen it and say what you saw.\n\n` +
    `**Live in TestFlight:** \`${sha}\``;
}

/**
 * Move a landed task to Testing and wake what it blocks: one signed status write, then the task
 * removed as a blocker from each open task waiting on it (the server wakes a task when its last
 * blocker goes). `task.blocks` is the task detail's `[{ id, completed }]`.
 */
export function testingRequests({ task, agentId }) {
  return [
    { path: `/api/v1/tasks/${task.id}`, method: 'PUT', body: JSON.stringify({ statusRole: 'testing', aiAgentId: agentId }) },
    ...(task.blocks ?? []).filter(b => !b.completed).map(b => (
      { path: `/api/v1/tasks/${b.id}/blockers/${task.id}`, method: 'DELETE' })),
  ];
}

/**
 * What a VALID build carrying the fix writes, signed as the agent (ADEV-772). With `complete` (a
 * task the agent may still complete, see agentMayComplete) the old closing comment and the
 * completion; otherwise one "live in TestFlight" comment, and the task stays in Testing (ADEV-781).
 */
export function closeRequests({ taskId, sha, ios, mac, agentId, complete }) {
  if (!complete) {
    return [{ path: `/api/v1/tasks/${taskId}/comments`, method: 'POST',
      body: JSON.stringify({ content: liveComment({ sha, ios, mac }), type: 'MARKDOWN', aiAgentId: agentId }) }];
  }
  return [
    { path: `/api/v1/tasks/${taskId}/comments`, method: 'POST',
      body: JSON.stringify({ content: closingComment({ sha, ios, mac }), type: 'MARKDOWN', aiAgentId: agentId }) },
    { path: `/api/v1/tasks/${taskId}`, method: 'PUT',
      body: JSON.stringify({ completed: true, aiAgentId: agentId }) },
  ];
}

export const BUILD_WATCH_MINUTES = 40;

/** The watch's own line: `**Build watch:** \`<sha>\` <kind>`. The next tick reads it back. */
export const BUILD_WATCH = /\*\*Build watch:\*\*\s*`([0-9a-f]{7,40})`\s*(\w+)/i;

/** The reasons already said on this task for this fix commit. */
export function watchSaid(comments, sha) {
  const said = new Set();
  for (const c of comments) {
    const m = String(c.content ?? '').match(BUILD_WATCH);
    if (!m) continue;
    const [a, b] = [m[1].toLowerCase(), String(sha).toLowerCase()];
    if (a.startsWith(b) || b.startsWith(a)) said.add(m[2].toLowerCase());
  }
  return said;
}

/**
 * What to do about a fix with no VALID build yet.
 * `runs`: Xcode Cloud runs of the Internal workflows, [{ workflow, number, sha, progress, completion }].
 * `contains(fix, runSha)` is the same ancestry test the closer uses. `onDevBranch`: iosdev or
 * macdev contains the fix. `said`: watchSaid(). `internal`: the workflow names to start.
 * Returns { action: 'wait' } | { action: 'say', kind, runs? } | { action: 'trigger', workflows }.
 */
export function buildWatch({ sha, markerAt, now, runs, contains, onDevBranch, said, internal }) {
  const wait = { action: 'wait' };
  const carrying = runs.filter(r => r.sha && contains(sha, r.sha));
  // Running, or succeeded and still processing in App Store Connect: the closer will see it.
  if (carrying.some(r => r.progress !== 'COMPLETE' || r.completion === 'SUCCEEDED')) return wait;
  if (carrying.length) return said.has('failed') ? wait : { action: 'say', kind: 'failed', runs: carrying };
  if (now - markerAt < BUILD_WATCH_MINUTES * 60_000) return wait;
  if (!onDevBranch) return said.has('unpushed') ? wait : { action: 'say', kind: 'unpushed' };
  if (said.has('triggered')) return wait;
  return { action: 'trigger', workflows: internal };
}

/** The task comment for a watch verdict. Its first line is the marker watchSaid() reads. */
export function watchComment({ sha, kind, runs = [], workflows = [], error }) {
  const head = `**Build watch:** \`${String(sha).slice(0, 7)}\` ${kind}`;
  if (kind === 'failed') {
    const list = runs.map(r => `- ${r.workflow} run **${r.number}**: ${String(r.completion ?? 'unknown').toLowerCase()}`).join('\n');
    return `${head}\n\nNo TestFlight build carries this fix yet: every Xcode Cloud run that contains it ended without one.\n\n${list}\n\n` +
      'A cancelled run usually means the monthly compute allotment is spent (a local `release:*:upload` is the fallback); ' +
      'a failed one needs the run\'s log. This task stays in Doing until a VALID build carries the commit.';
  }
  if (kind === 'unpushed') {
    return `${head}\n\nThis fix is not on \`iosdev\` or \`macdev\` ${BUILD_WATCH_MINUTES} minutes after it was marked, so no build will carry it. ` +
      'It was probably landed with `--no-build`; the next `npm run land` pushes it.';
  }
  if (kind === 'triggered') {
    return `${head}\n\nNo Xcode Cloud run picked this fix up within ${BUILD_WATCH_MINUTES} minutes of being pushed, so the scheduled loop started ` +
      `${workflows.join(' and ')}. The task closes when that build is VALID.`;
  }
  return `${head}\n\n${error ?? ''}`.trim();
}
