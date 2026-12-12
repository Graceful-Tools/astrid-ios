#!/usr/bin/env node
// ADEV-856: has a resumed task's work already landed on main since its question was asked?
//
//   npm run check:landed -- <TASK-ID> --since <hand-back comment createdAt>
//
// A /fixall run resuming a task after a person's reply runs this before touching any code.
// On 2026-12-10 an interactive session finished ADEV-806 by hand while Jon's answer on its
// card resumed it in a loop run, which made the same pin bump again. The interactive session
// had neither the tree lock nor the claim, so nothing on the board said the work was taken.
//
// It lists the commits on origin/main (after a fetch) committed after --since whose message
// names the task by its whole identifier (`ADEV-806`, `fix/adev-806-…`, never `ADEV-8061`).
// Commits from before the question was asked are the run's own earlier work and do not count.
//
// Exit 0 + NOT-LANDED: nothing landed, work the task.
// Exit 3 + LANDED: commits listed; read them, and if they did the work, do not redo it.
// Exit 1: bad arguments or git failed.
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const escape = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

export function mentionsTask(message, taskId) {
  return new RegExp(`(?<![A-Za-z0-9])${escape(taskId)}(?![0-9])`, 'i').test(message);
}

// `log` is `git log --format=%H%x09%cI%x09%s` output.
export function landedSince(log, taskId, since) {
  const after = Date.parse(since);
  return log
    .split('\n')
    .filter(Boolean)
    .map((line) => {
      const [sha, date, ...subject] = line.split('\t');
      return { sha, date, subject: subject.join('\t') };
    })
    .filter((c) => Date.parse(c.date) > after && mentionsTask(c.subject, taskId));
}

function main(argv) {
  const args = { ref: 'origin/main', fetch: true };
  const rest = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--since') args.since = argv[++i];
    else if (a === '--ref') args.ref = argv[++i];
    else if (a === '--no-fetch') args.fetch = false;
    else rest.push(a);
  }
  args.taskId = rest[0];
  if (!args.taskId || !args.since || Number.isNaN(Date.parse(args.since))) {
    console.error('usage: landed-since-handback.mjs <TASK-ID> --since <ISO time> [--ref origin/main] [--no-fetch]');
    return 1;
  }
  try {
    if (args.fetch) execFileSync('git', ['fetch', '-q', 'origin', 'main'], { stdio: ['ignore', 'ignore', 'inherit'] });
    const log = execFileSync(
      'git',
      ['log', args.ref, `--since=${args.since}`, '--format=%H%x09%cI%x09%s'],
      { encoding: 'utf8' },
    );
    const hits = landedSince(log, args.taskId, args.since);
    if (hits.length === 0) {
      console.log(`NOT-LANDED ${args.taskId}: no commit on ${args.ref} names it since ${args.since}`);
      return 0;
    }
    console.log(`LANDED ${args.taskId}: ${hits.length} commit(s) on ${args.ref} name it since ${args.since}`);
    for (const c of hits) console.log(`${c.sha.slice(0, 10)} ${c.date} ${c.subject}`);
    return 3;
  } catch (error) {
    console.error(`landed-since-handback: ${error.message}`);
    return 1;
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
