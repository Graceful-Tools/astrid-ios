// permission-decision.mjs: what the scheduled loop does with a command its allowlist does not cover
// (ADEV-249). Instead of being refused, the request is asked on the claimed task as a decision
// (astrid-web docs/DECISIONS.md), so the person answers it with a tap on the phone, web or Mac:
//   1. Allow once   2. Allow for this task   3. Deny   4. Allow everything this task needs
//   (a typed "allow", "allow everything" or "deny" counts too; any
//   other reply in words is a deny, and the agent is sent to read that comment the way it reads
//   any instruction on the task)
// A request that has a plain form the allowlist already covers is not asked at all the first
// time: it is sent straight back with the rewrite (`plainForm`), which costs no one 20 minutes.
// This file is the pure part: the comment, reading the thread, and the hook's answer. The hook
// that calls the API is scripts/fixall-permission-hook.mjs.

import { createHash } from 'node:crypto';

export const AGENT_ID = 'ai-agent-claude';
// Deny stays 3 and the wider grant is 4, after it: a card answered "3" before option 4 existed must
// still read as a deny (ADEV-729).
export const CHOICES = ['Allow once', 'Allow for this task', 'Deny', 'Allow everything this task needs'];
/** The choice that covers every command for the rest of the claimed task (ADEV-729). */
export const ALLOW_TASK = 4;
const MAX_SHOWN = 500;

/** Stable across runs for the same request. The model's `description` is left out: it words
 *  the same command differently each time. */
// Keys that change how a request runs, not what it does (ADEV-640): an approval must survive a
// rerun that only adds a timeout or moves it to the background. Everything else stays in the
// hash, dangerouslyDisableSandbox and an edit's content included.
const NOT_WHAT_RUNS = new Set(['description', 'timeout', 'run_in_background']);

export function requestSignature({ tool_name, tool_input = {} }) {
  const rest = Object.fromEntries(Object.entries(tool_input).filter(([k]) => !NOT_WHAT_RUNS.has(k)));
  const stable = JSON.stringify(rest, Object.keys(rest).sort());
  return createHash('sha256').update(`${tool_name}\0${stable}`).digest('hex').slice(0, 8);
}

/** What is asked for, in one line: the command, the file, or the input. */
function shown({ tool_name, tool_input = {} }) {
  const raw = tool_input.command ?? tool_input.file_path ?? tool_input.url ?? JSON.stringify(tool_input);
  const flat = String(raw).replace(/`/g, "'").replace(/\s+/g, ' ').trim();
  return flat.length > MAX_SHOWN ? `${flat.slice(0, MAX_SHOWN)}…` : flat;
}

export function decisionComment(request, waitMinutes = 20) {
  const why = request.tool_input?.description ? `${String(request.tool_input.description).replace(/`/g, "'")}. ` : '';
  return [
    `**Decision:** The scheduled run wants to use **${request.tool_name}**, which its allowlist does not cover: \`${shown(request)}\`. Allow it?`,
    '',
    // A bold number opens each option, or no client draws the cards (ADEV-336, DECISIONS.md).
    ...CHOICES.map((c, i) => `- **${i + 1}.** ${c}`),
    '',
    `${why}Request \`${requestSignature(request)}\`. **4** covers every command for the rest of this task, not just this one. Typing **allow**, **allow everything** or **deny** works too. Any other reply denies it, and the agent reads your comment on the task instead. ` +
      `With no answer in ${waitMinutes} minutes the run moves on and the task stays with you; answer here whenever you can and the next run picks it up.`,
    '',
    // ADEV-745: the marker makes this card the hand-back question, so a reply after the run has
    // gone still resumes the task (FIXALL_WORKFLOW.md → "A human reply resumes an explicit handback").
    `AGENT-HANDBACK: claude`,
  ].join('\n');
}

/** The option names, typed. Only the whole reply counts: a sentence that starts with "allow"
 *  may go on to say something else (ADEV-328: "Allow." was read as a deny and cost a night). */
const TYPED = {
  allow: 1, 'allow once': 1, 'allow it': 1, yes: 1, ok: 1, approve: 1, approved: 1,
  'allow for this task': 2, 'allow for task': 2,
  'allow everything': 4, 'allow all': 4, 'allow everything this task needs': 4, 'allow everything for this task': 4,
  deny: 3, denied: 3, no: 3,
};

/** A tapped card posts `1 — Allow once`; a typed `2` or `allow` counts too. Anything else is words. */
export function readAnswer(content) {
  const text = String(content ?? '').trim();
  const m = text.match(/^([1-4])\s*(?:[—–\-.:)]|$)/);
  if (m) return { choice: Number(m[1]) };
  const typed = TYPED[text.toLowerCase().replace(/[.!\s]+$/, '').replace(/\s+/g, ' ')];
  return typed ? { choice: typed } : { words: text };
}

/** Shell operators outside quotes: chaining, pipes, redirects, substitution, a second line. */
function hasShellOperator(command) {
  let quote = null;
  for (let i = 0; i < command.length; i++) {
    const ch = command[i];
    if (quote) {
      if (ch === '\\' && quote === '"') i++;
      else if (ch === quote) quote = null;
      else if (quote === '"' && (ch === '`' || (ch === '$' && command[i + 1] === '('))) return true;
      continue;
    }
    if (ch === '\\') { i++; continue; }
    if (ch === '"' || ch === "'") { quote = ch; continue; }
    if (';|&<>`\n'.includes(ch) || (ch === '$' && command[i + 1] === '(')) return true;
  }
  return false;
}

/**
 * The plain form of a Bash request, when it has one: null, or what to tell the agent instead of
 * asking a person. The allowlist matches a command by its first words, so the same work passes
 * when it is one command per call with relative paths, and stalls for 20 minutes when it is not
 * (ADEV-328: `git -C /abs/astrid-core fetch && … | head` was asked twice; `git -C ../astrid-core
 * fetch` was allowed all along). `parentDir` is the folder the checkouts sit in.
 */
export function plainForm({ tool_name, tool_input = {} }, { parentDir } = {}) {
  if (tool_name !== 'Bash') return null;
  const command = String(tool_input.command ?? '').trim();
  const fixes = [];
  const prefix = parentDir ? `${String(parentDir).replace(/\/+$/, '')}/` : null;
  if (prefix && command.includes(prefix)) {
    const sibling = command.slice(command.indexOf(prefix) + prefix.length).split(/[\/\s'"]/)[0];
    fixes.push(`name the sibling checkout by its relative path (../${sibling}), as the allowlist does, not by an absolute one`);
  }
  // The board helpers are allowlisted as `cd ../astrid-web && npx tsx scripts/…`: that one chain
  // is the plain form, so it is not what gets split.
  if (hasShellOperator(command.replace(/^cd \.\.\/astrid-web && /, ''))) {
    fixes.push('send one plain command per call: no &&, ;, pipes, redirects, $( ) or second lines. ' +
      'Use the Read and Grep tools in place of head, tail, sed and grep');
  }
  if (fixes.length === 0) return null;
  return `Not asked: this has a plain form the allowlist most likely covers. ${fixes.join('; and ')}. ` +
    'In astrid-core worktrees use scripts/core/worktree.sh (see .claude/commands/fixall.md). ' +
    'If it truly cannot be written that way, send the identical request again and it will be put to the person.';
}

const isPerson = c => c.authorId !== AGENT_ID && !c.author?.isAIAgent;
const isApprover = approvers => c => isPerson(c) && approvers.has(c.authorId);

/** Who may answer: the task's lists' owners and admins. A list can have other members, and a
 *  member must not be able to approve a command on this Mac. */
export function approversOf(task) {
  const ids = new Set();
  for (const list of task?.lists ?? []) {
    if (list.ownerId) ids.add(list.ownerId);
    for (const m of list.listMembers ?? []) if (m.role === 'admin' || m.role === 'owner') ids.add(m.userId);
  }
  ids.delete(AGENT_ID);
  return ids;
}
const signatureIn = c => (String(c.content ?? '').match(/Request `([0-9a-f]{8})`/) || [])[1];
const time = c => Date.parse(c.createdAt);

/**
 * Given the task's comments, the answers already used up (Allow once is good for one call) and
 * who may answer, what to do with this request: `ask`, `wait` on the question already posted,
 * `allow`, or `deny`. Anyone else's reply is ignored.
 */
export function nextStep(request, comments, consumed, approvers) {
  const sig = requestSignature(request);
  const sorted = [...comments].sort((a, b) => time(a) - time(b));
  const questions = sorted.filter(c => c.authorId === AGENT_ID && signatureIn(c) === sig);
  const answers = isApprover(approvers);
  const answerTo = q => sorted.find(c => answers(c) && time(c) > time(q));

  // Option 4 on ANY of the run's cards on this task covers this request too: one tap for the
  // whole task, instead of a new question for every command (ADEV-729: seven in 21 hours).
  const cards = sorted.filter(c => c.authorId === AGENT_ID && signatureIn(c));
  if (cards.some(q => sorted.some(c => answers(c) && time(c) > time(q) && readAnswer(c.content).choice === ALLOW_TASK))) {
    return { step: 'allow' };
  }
  if (questions.length === 0) return { step: 'ask' };
  if (questions.some(q => { const a = answerTo(q); return a && readAnswer(a.content).choice === 2; })) {
    return { step: 'allow' };
  }
  const latest = questions[questions.length - 1];
  const answer = answerTo(latest);
  if (!answer) return { step: 'wait', commentId: latest.id };
  const read = readAnswer(answer.content);
  if (read.choice === 1) return consumed.has(answer.id) ? { step: 'ask' } : { step: 'allow', consume: answer.id };
  if (read.choice === 3) {
    return { step: 'deny', message: 'Denied on the task by the person who answered. Do not retry it; find another way or say why in your report.' };
  }
  // Not quoted here: text inside a tool result is not the person speaking, and the model is right
  // to distrust it (seen in the ADEV-249 smoke run). The comment itself is read the usual way.
  return {
    step: 'deny',
    message: 'Not allowed: the person replied on the task with a comment instead of choosing. Read the ' +
      "task's latest comments (get_task_comments) and follow them.",
    commentId: answer.id,
  };
}

/**
 * While the run waits on a person, the task is theirs to act on, so the board must say so
 * (2026-12-09, ADEV-729: a 20-minute wait sat in Doing, assigned to Claude, with no "Waiting on
 * you"). This is an agent's hand-back write: Inbox, assigned to the list's owner, signed by the
 * agent, which the server marks `agent_question`. Null when the task is not the agent's in Doing
 * or has no owner to hand it to.
 */
export function waitingHandBack(task) {
  if (!task || task.completed || task.statusRole !== 'doing' || task.assigneeId !== AGENT_ID) return null;
  const owner = (task.lists ?? []).map(list => list.ownerId).find(id => id && id !== AGENT_ID);
  return owner ? { assigneeId: owner, statusRole: null, aiAgentId: AGENT_ID } : null;
}

/**
 * When the wait ends (an answer or the timeout), the task goes back to the agent in Doing: the run
 * is still working it. A tapped card may already have reassigned it to the agent. A person who
 * moved it on meanwhile (another status, completed, given to someone else) is not overridden.
 */
export function resumeAfterWait(task, handedTo) {
  if (!task || task.completed) return null;
  // The server answers a tapped hand-back by putting the task in Ready, assigned to the agent
  // (2026-12-19, ADEV-963). That is the answer, not a person moving it on: the run is working it.
  if ((task.statusRole ?? null) === 'ready' && task.assigneeId === AGENT_ID) {
    return { assigneeId: AGENT_ID, statusRole: 'doing', aiAgentId: AGENT_ID };
  }
  if ((task.statusRole ?? null) !== null) return null;
  if (task.assigneeId !== handedTo && task.assigneeId !== AGENT_ID) return null;
  return { assigneeId: AGENT_ID, statusRole: 'doing', aiAgentId: AGENT_ID };
}

/**
 * ADEV-745: give the task back to the agent only when the card was answered. Unanswered, it stays
 * with its owner, still drawn "Waiting on you" — the card is open, and the owner is who it waits on.
 */
export function givesBackAfterWait(step) {
  return step?.step === 'allow' || step?.step === 'deny';
}

// Jon, 2026-12-19: "It should never block on waiting on user. It should just pick up new tasks
// until ready is empty." The card stays open on the task and its answer resumes it on a later run,
// so the run gives a quick tap this long and then moves on (it was 20 minutes until then).
export const APPROVAL_WAIT_DEFAULT_SECONDS = 120;

// Said to the run whenever a card goes unanswered: the stop is a hand-back, so the run reports
// OK and keeps working the queue. On 2026-12-18 a run reported FAILED here, which ended the chain.
const KEEP_GOING = 'This is not a failure: the task waits on the person, not on you. It does not count toward ' +
  'ASTRID_FIXALL_MAX_TASKS, so take the next Ready task now and keep going until Ready is empty or the clock ' +
  'says stop. End with RESULT: OK, naming this task as handed back on its card.';

export function timeoutMessage(sig, waitMinutes, handedBack = false) {
  if (handedBack) {
    return `No answer on the task within ${waitMinutes} minutes to request ${sig}. Do not retry it. ` +
      'The task is already handed back to its owner, waiting on the request card (it ends AGENT-HANDBACK: claude), ' +
      'so do not post another Decision or hand it back again. Stop working this task: commit any work in progress ' +
      'on its branch, say in your report that it waits on that card (option 4 there allows every command the task ' +
      'still needs). The answer resumes it on a later run. ' + KEEP_GOING;
  }
  // ADEV-729: runs posted a new Decision of their own here ("1. Allow request X for this task"),
  // whose answer covered that one command, so every later command came back to Jon again.
  return `No answer on the task within ${waitMinutes} minutes to request ${sig}. Do not retry it now. ` +
    'Hand the task back as .claude/commands/fixall.md describes (a comment ending AGENT-HANDBACK: claude, then ' +
    'assign-task.ts --handback). Do NOT post a Decision of your own: the request card above is the decision. ' +
    'Point at it, list the other commands this task still needs that the allowlist does not cover, and say ' +
    'that option 4 there allows all of them at once. When it is answered, the resumed run is allowed or told why not. ' +
    KEEP_GOING;
}

/** The JSON a PermissionRequest hook prints (code.claude.com/docs/en/hooks). */
export function hookOutput(behavior, message) {
  return {
    hookSpecificOutput: {
      hookEventName: 'PermissionRequest',
      decision: behavior === 'deny' ? { behavior, message } : { behavior },
    },
  };
}

/** The claims file holds one task id per claim, newest last. */
export function taskFromClaims(text, request) {
  const lines = String(text ?? '').split('\n').map(s => s.trim()).filter(Boolean);
  const key = worktreeTaskKey(request);
  const named = key && lines.find(l => l.toUpperCase() === key);
  if (named) return named;
  return lines.length ? lines[lines.length - 1] : null;
}

/**
 * The task a request's worktree is named for: `../astrid-ios-worktrees/ADEV-984`, or
 * `…-worktrees/adev-1024-two-view`, gives ADEV-984 / ADEV-1024. A batch run builds each task in its
 * own worktree (2026-12-20), so this says which of the run's claims the request belongs to.
 */
export function worktreeTaskKey(request) {
  const input = request?.tool_input ?? {};
  const text = String(input.command ?? input.file_path ?? input.path ?? '');
  const m = /astrid-(?:ios|web|core)-worktrees\/(?:[a-z]+-)?([a-z]+)-(\d+)\b/i.exec(text);
  return m ? `${m[1].toUpperCase()}-${m[2]}` : null;
}

// ── Allowed without asking ─────────────────────────────────────────────────────────────────────
// Jon, 2026-12-06: "we can also give claude [the] capability to approve more that are safe." A
// request that can only READ this Mac or a public API is allowed by the hook itself: nobody
// should wait 20 minutes on `ls ..` or `gh pr view`. Everything else is still asked. The test is
// deliberately narrow: a known read-only command, every segment of a chain or pipe read-only, no
// output redirect, no command substitution, and no word that points at a secret.

/** A word that names or leads to a credential. Such a request is always asked. */
const SECRET = /(\.env\b|\.pem\b|\.p8\b|\.p12\b|\.key\b|\bid_(rsa|ed25519|ecdsa)\b|\.ssh\b|keychain|credential|secret|passw|private[-_ ]?key|api[-_]?key|token|\bsecurity\b|\bauth\.json\b)/i;

const READ_ONLY = new Set(['ls', 'cat', 'head', 'tail', 'wc', 'grep', 'egrep', 'fgrep', 'rg', 'ugrep', 'file', 'stat',
  'du', 'df', 'pwd', 'which', 'whoami', 'date', 'uname', 'sw_vers', 'ps', 'pgrep', 'jq', 'diff', 'cmp', 'basename',
  'dirname', 'realpath', 'readlink', 'cut', 'tr', 'column', 'nl', 'echo', 'printf', 'true', 'otool',
  'nm', 'mdls', 'cd', 'shasum', 'md5', 'cksum', 'lsof', 'uptime', 'type']);
const GIT_READ = new Set(['status', 'log', 'show', 'diff', 'rev-parse', 'rev-list', 'ls-files', 'ls-tree', 'grep',
  'blame', 'merge-base', 'describe', 'cat-file', 'shortlog', 'fetch', 'for-each-ref', 'name-rev', 'show-ref',
  'count-objects', 'version', 'whatchanged', 'cherry', 'range-diff']);
const GH_READ = { pr: ['view', 'list', 'checks', 'diff', 'status'], run: ['view', 'list', 'watch'], issue: ['view', 'list'],
  repo: ['view'], release: ['view', 'list'], workflow: ['list', 'view'], auth: ['status'], search: ['prs', 'issues', 'code', 'commits'] };
const NPM_READ = /^(fixall:status|design:metrics|check:(contracts|localizations|design|version))$/;

/** Words and operators, or null when the command substitutes, redirects output, or backgrounds. */
function shellSegments(command) {
  const segments = [[]];
  let word = null;
  let quote = null;
  const end = () => { if (word !== null) segments[segments.length - 1].push(word); word = null; };
  for (let i = 0; i < command.length; i++) {
    const ch = command[i];
    if (quote) {
      if (ch === quote) { quote = null; continue; }
      if (quote === '"' && (ch === '`' || (ch === '$' && command[i + 1] === '('))) return null;
      if (quote === '"' && ch === '\\') { word = (word ?? '') + (command[++i] ?? ''); continue; }
      word = (word ?? '') + ch;
      continue;
    }
    if (ch === "'" || ch === '"') { quote = ch; word = word ?? ''; continue; }
    if (ch === '\\') { word = (word ?? '') + (command[++i] ?? ''); continue; }
    if (ch === '`' || ch === '\n' || (ch === '$' && command[i + 1] === '(')) return null;
    if (ch === ' ' || ch === '\t') { end(); continue; }
    if (ch === '>' || ch === '<') {
      // Only throwing output away, or merging stderr into stdout, is fine: `2>/dev/null`, `2>&1`.
      const fd = word;
      if (ch === '<' || (fd !== '2' && fd !== '1' && fd !== null)) return null;
      word = null;
      const rest = command.slice(i + 1).replace(/^\s*/, '');
      const target = rest.match(/^(&[12]|\/dev\/null)(?=\s|$|[;&|])/);
      if (!target) return null;
      i = command.length - rest.length + target[0].length;
      continue;
    }
    if (ch === ';' || ch === '|' || ch === '&') {
      if (ch === '&' && command[i + 1] !== '&') return null;  // backgrounding
      end();
      if ((ch === '|' || ch === '&') && command[i + 1] === ch) i++;
      segments.push([]);
      continue;
    }
    word = (word ?? '') + ch;
  }
  if (quote) return null;
  end();
  return segments.filter(s => s.length);
}

function readOnlySegment([cmd, ...args]) {
  const has = (...names) => args.some(a => names.some(n => a === n || a.startsWith(`${n}=`)));
  if (cmd === 'rg' && has('--pre')) return false;  // runs a preprocessor command
  if (READ_ONLY.has(cmd)) return true;
  switch (cmd) {
    case 'tree': return !args.some(a => a === '-o' || a.startsWith('--output'));
    case 'uniq': return args.filter(a => !a.startsWith('-')).length < 2;  // a second file is its output
    case 'sysctl': return !args.some(a => a === '-w' || a.includes('='));
    case 'sort': return !args.some(a => a === '-o' || a.startsWith('--output') || /^-[a-zA-Z]*o/.test(a));
    case 'find': return !has('-exec', '-execdir', '-ok', '-okdir', '-delete', '-fprint', '-fprint0', '-fprintf', '-fls');
    case 'sed': return args.includes('-n') && !args.some(a => /^-[a-zA-Z]*i/.test(a) || a.startsWith('--in-place'))
      && args.some(a => /^(\d+|\$)(,(\d+|\$))?p$/.test(a));
    case 'git': {
      let rest = args;
      while (rest[0] === '-C') rest = rest.slice(2);
      const [sub, ...more] = rest;
      if (more.some(a => a.startsWith('--upload-pack') || a.startsWith('--receive-pack') || a.startsWith('--exec') ||
        a.startsWith('--output') || a.startsWith('-O') || a.startsWith('--open-files-in-pager') || a === '--ext-diff')) return false;
      if (GIT_READ.has(sub)) return true;
      if (sub === 'branch') {
        return !more.some(a => ['-d', '-D', '-m', '-M', '-c', '-C', '-f', '-u', '--delete', '--move', '--copy', '--force',
          '--set-upstream-to', '--unset-upstream', '--edit-description'].includes(a.split('=')[0]))
          && (more.every(a => a.startsWith('-')) || more.some(a => ['--list', '-l', '--contains', '--merged', '--no-merged', '--points-at'].includes(a)));
      }
      if (sub === 'stash' || sub === 'worktree') return more[0] === 'list';
      if (sub === 'remote') return more.length === 0 || more[0] === '-v' || more[0] === 'get-url' || more[0] === 'show';
      if (sub === 'config') return ['--get', '--list', '-l', '--get-regexp', '--get-all'].includes(more[0]);
      if (sub === 'tag') return more.length === 0 || ['-l', '--list', '--contains', '--points-at'].includes(more[0]);
      if (sub === 'reflog') return more.length === 0 || more[0] === 'show' || more[0].startsWith('-');
      return false;
    }
    case 'gh': {
      const [group, action] = args;
      if (group === 'api') return !has('-X', '--method', '-f', '-F', '--field', '--raw-field', '--input')
        && !args.some(a => /^-[XfF]./.test(a));
      return (GH_READ[group] ?? []).includes(action);
    }
    case 'xcrun': {
      const [tool, action] = args;
      if (tool === 'simctl') return action === 'list';
      if (tool === 'xcresulttool') return action === 'get' || action === 'formatDescription';
      return tool === '--find' || tool === '--show-sdk-path' || tool === '--show-sdk-version';
    }
    case 'xcodebuild':
      return has('-list', '-showBuildSettings', '-version', '-showsdks', '-showdestinations')
        && !args.some(a => ['build', 'test', 'archive', 'clean', 'analyze', 'install', 'build-for-testing',
          'test-without-building', '-exportArchive', 'docbuild'].includes(a));
    case 'launchctl': return ['list', 'print', 'blame', 'print-disabled'].includes(args[0]);
    case 'pmset': return args[0] === '-g';
    case 'plutil': return args[0] === '-p' || args[0] === '-lint';
    case 'defaults': return args[0] === 'read';
    case 'codesign': return args.some(a => /^-(d|dv+|v+|-display|-verify)$/.test(a)) && !has('-s', '--sign', '-f', '--force', '--remove-signature');
    case 'npm': return args[0] === 'run' && NPM_READ.test(args[1] ?? '') && !args.includes('--update');
    case 'node': return args.length === 1 && (args[0] === '--version' || args[0] === '-v');
    default: return false;
  }
}

/**
 * Why this request can be allowed without asking, or null to ask as usual. Read-only file tools
 * (Read, Grep, Glob) pass unless the path names a secret; Bash passes only when every segment of
 * the command is a known read-only command.
 */
export function safeToAllow({ tool_name, tool_input = {} }) {
  if (['Read', 'Grep', 'Glob', 'LS'].includes(tool_name)) {
    const where = [tool_input.file_path, tool_input.path, tool_input.pattern, tool_input.glob].filter(Boolean).join(' ');
    return SECRET.test(where) ? null : `${tool_name} only reads`;
  }
  if (tool_name !== 'Bash') return null;
  const command = String(tool_input.command ?? '').trim();
  if (!command || SECRET.test(command) || /^\s*(env|printenv|set|export)\b/.test(command)) return null;
  const segments = shellSegments(command);
  if (!segments || segments.length === 0) return null;
  return segments.every(readOnlySegment) ? 'every command in it only reads' : null;
}
