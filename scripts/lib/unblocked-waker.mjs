// unblocked-waker.mjs — the decisions behind scripts/wake-unblocked-tasks.mjs, kept free of
// network so scripts/test-wake-unblocked-tasks.mjs can pin them.
//
// Waiting means waiting on a date or on other tasks (Jon, 2026-11-12). The server is meant to
// move a Waiting task back to Ready when that is over: at once when its last blocker completes,
// and through a scheduled settle job for anything that event missed. On 2026-12-02 Jon found a
// task still in Waiting after everything it waited on was done, and asked that /fixall make sure
// of it: "Make sure the fixall promotes all tasks to ready if all of what they are waiting on is
// complete". The settle job ships as a dry run until someone switches it on, so the loop does
// this itself on every tick and does not rely on the server.

/** Marker comments that keep a task where it is: it waits on its own deploy, not on a condition. */
const AWAITING_DEPLOY = /awaiting-deploy:/i;

/**
 * Whether a Waiting task's wait is over, and why. `blockers` are ALL its blockers with their
 * completion (GET /api/v1/tasks/:id/blockers; the task itself lists only the open ones), and
 * `comments` its comments, read only for an AWAITING-DEPLOY marker.
 *
 * Returns `{ wake: true, reason }` or `{ wake: false, reason }`. Wakes only when there WAS a
 * condition and all of it is met: every blocker done, and its date (if any) passed. A Waiting task
 * with neither a blocker nor a date is left alone: nothing it waited on has happened, and it is
 * someone's to sort out, not the loop's to guess.
 */
export function wakeDecision({ task, blockers = [], comments = [], now = new Date() }) {
  if (task.completed) return { wake: false, reason: 'completed' };
  if ((task.statusRole ?? '').toLowerCase() !== 'waiting') return { wake: false, reason: 'not in Waiting' };
  if (comments.some(c => AWAITING_DEPLOY.test(c.content ?? ''))) {
    return { wake: false, reason: 'waits on its own deploy (AWAITING-DEPLOY)' };
  }

  const due = task.dueDateTime ? Date.parse(task.dueDateTime) : null;
  const hasDate = Number.isFinite(due);
  if (blockers.length === 0 && !hasDate) return { wake: false, reason: 'no condition to wait on' };

  const open = blockers.filter(b => !b.completed);
  if (open.length > 0) return { wake: false, reason: `still waiting on ${open.map(name).join(', ')}` };
  if (hasDate && due > now.getTime()) return { wake: false, reason: `waits until ${task.dueDateTime}` };

  const parts = [];
  if (blockers.length > 0) parts.push(`${blockers.map(name).join(', ')} ${blockers.length === 1 ? 'is' : 'are'} done`);
  if (hasDate) parts.push(`its date (${task.dueDateTime}) has passed`);
  return { wake: true, reason: parts.join(' and ') };
}

/** The comment posted with the move, so whoever looks at the card sees why it came back. */
export function wakeComment(reason) {
  return `Back to **Ready**: ${reason}, so nothing it was waiting on is left. (scheduled /fixall)`;
}

const name = b => b.identifier || String(b.id ?? '').slice(0, 8);
