Check the Astrid iOS to-do list and autonomously work every open task to completion. Designed to be safe to re-run on a schedule.

## Goal

**Drive the iOS queue to empty.** Unlike `/fixstuff`,
this does not ask which task to work on — it takes them in the order the queue returns them and
keeps going until nothing is left. It stops on its own when the queue is clear, so a scheduled
re-run that finds an empty queue is a no-op, not busywork.

**Waiting comes back on its own — the server does it, and the loop backs it up** (Jon, 2026-11-12;
astrid-web PR #740, AITD-632). Waiting now means waiting on **a date or a task**, nothing else,
and the rule lives in astrid-core (`astrid_rules::waiting`) with the server enforcing it: its
settle job returns a `Waiting` task to `Ready` when its date arrives or its blockers are all
done, and parks a Ready task with a future date. **Backstop (Jon, 2026-12-02):** every tick the
loop also runs `scripts/wake-unblocked-tasks.mjs`, which moves a Waiting task on the iOS or Web
board to Ready once all its blockers are done and its date (if any) has passed, with a comment
saying why. The server's settle job ships as a dry run, and a task was found still Waiting after
its blockers were done. It is not a sweep a session runs: there are still no
`RECHECK` / `REVIEW` sections: `ready-tasks.ts` is read-only (useful for looking, never needed
for a run), and an external event is waited on as a **recheck date** — explain the event in a
comment; when the server wakes the task, re-verify it and either work it or park it again with
the next date. `--board ios` in `scripts/fixall-loop.sh` now only names the board.

**Inbox work counts even when Ready is empty.** Read `attention.tasks` and list-chat attention
from the same board-scoped queue. A scheduled run respects `ASTRID_FIXALL_MAX_TASKS` (the
launcher defaults to three newly claimed tasks, fewer when the disk is short; see *A batch run*);
that cap is not permission to ignore a question or the reply that woke it.

**Never wait on Jon; work the queue until Ready is empty** (Jon, 2026-12-19: *"It should never
block on waiting on user. It should just pick up new tasks until ready is empty."*). A task that
needs him (a Decision, an unanswered approval card, anything only he can do) is handed back to
his Inbox and stops *that task*, not the run:
- Commit its work in progress on its branch, hand it back, and claim the next Ready task at once.
- A handed-back task does not count toward `ASTRID_FIXALL_MAX_TASKS`. Only a task worked to
  landing (or to a slice landed) counts.
- The run ends `RESULT: OK` and names the task as handed back. `FAILED` is for a broken run.
  A FAILED run ends the chain, so the next task waited for the next tick: on 2026-12-18 a run
  reported FAILED on an unanswered card, and a run that asked a question landed nothing, both
  with Ready tasks left.
- Never stop to wait for an answer. His answer resumes the task on a later run.

**This runs on a schedule.** `cc.astrid.fixall` (see `scripts/launchd/cc.astrid.fixall.plist.template`,
installed with `scripts/launchd/install.sh`)
fires an unattended pass every five minutes except `:15` and `:45`, when the Copilot workflow claims (2026-12-20; it was `:00` and `:30`). A run that did work starts the next at once (up to 24 in a chain), so a Ready task waits at most five minutes. The housekeeping (web tooling update, prod sync, build closer) still runs about every 25 minutes.
Most ticks are no-ops, which is the design — see `scripts/fixall-loop.sh` for the guards and
`~/Library/Logs/astrid-fixall.log` for what they decided.

**A quiet tick must not cost a session.** The runner asks
`GET /api/v1/agent-queue` (via `scripts/agent-queue-status.ts`) *before* starting Claude, and
skips only when the shared helper finds no Ready, inbox, or lane work. Booting a session —
this file, CLAUDE.md, the MCP tool schemas — to call
`get_agent_queue` once and learn there is no work is most of a day's tokens at two ticks an
hour, for an answer one HTTP request already had. Inside a run the MCP tool is still the way to
re-check after every task; the pre-check only decides whether there is a run at all.

### The existing dedicated Apple device

The iOS/Mac Claude Code launcher runs on the dedicated Apple device, **not on the coordinating
Mac**. Upgrade that device's existing checkout/job in place at a quiet moment; do not install a
second launcher or overwrite its credentials, permissions, or working configuration. The job
continues to use Claude Code, the iOS board, and the `claude` mailbox. Other harnesses use their
own shared harness/mailbox mapping and the same atomic claims; never impersonate Claude to
consume another harness's attention.

`ASTRID_WEB_DIR` may name an absolute path to that device's shared `astrid-web` tooling
checkout; otherwise the launcher keeps the sibling-checkout default. It is exported to the
agent too. In the commands below, substitute that path for `../astrid-web` when configured.
**The loop keeps that checkout on `origin/main`** (ADEV-354): every tick,
`scripts/update-web-tooling.sh` fast-forwards it when it is clean, detached or on `main`, and no
live session holds either tree. It runs `npm ci` when the lockfile changed, rebuilds the MCP
server, and puts the checkout back if any of that fails. So do not leave work in progress or a
feature branch in the tooling checkout: it stops the updates, and `npm run fixall:status` will
show it falling behind.

Run the working-tree lock from the **iOS** checkout; run OAuth helpers from the **web tooling**
checkout. Configure the session's existing Astrid MCP connection to use that same tooling;
setting the path does not install dependencies, build MCP, or provision credentials.

The launcher keeps private per-checkout recovery state under
`~/Library/Application Support/Astrid/fixall-ios/<checkout-checksum>/active`
(`FIXALL_RUN_STATE` overrides its parent directory). Claims, exact wake keys, output and
phase receipts survive a wrapper crash/reboot or dependency reinstall. `TERM`/`INT` forwarded
through the node shim stop the agent **and its descendants**, allow a short grace, then
escalate before releasing the tree lock. A pending live child prevents a duplicate run.
After an interrupted run, the next tick saves clean-start WIP on an unverified branch,
then retries PR/claim bookkeeping and the original wake acknowledgement **before** its queue
preflight, even if Ready is empty. A failed helper retains state and reports failure; it does
not report OK or mute the wake. Successful bookkeeping phases are not repeated. The shared
wake helper still owns bounded failed-run strikes, and shared claim recovery owns retry/
handback policy; the Apple launcher does not invent another retry counter or task marker.
Waiting tasks and tasks with an `**Awaiting build:**` report are excluded by shared claim
recovery; they are not abandoned work.

On-device rollout checks (not coordinator checks): pull the merged changes on the existing
Apple host, confirm the configured tooling/MCP and mailbox, then let the existing schedule
run (or deliberately restart that existing job when idle). Verify a Ready task claims only
the iOS board; a question/reply wakes a run with no Ready tasks; interruption saves WIP and
resumes bookkeeping without duplicate agents; and an awaiting-TestFlight task stays Doing
until the existing build closer sees a VALID carrying build. Run `npm run predeploy` on that
host, serializing simulator-sensitive work. These checks do not authorize an App Store
submission or local upload.

**The loop's Claude sign-in** (ADEV-1719). The sign-in `claude auth login` makes ends after some
weeks, and every scheduled run fails from then on. `claude setup-token`, then
`npm run fixall:sign-in` in Terminal on that Mac, saves one that lasts a year. The loop gives it to
the `claude` process only, never to the log or a command line, and says so in the list chat once
when about a month is left. With none saved, or a file other accounts can read, it uses the Mac's
own sign-in. Never read, print or move that file from a run.

## One session per working tree — take the lock first

**Before anything else, including reading the queue:**

```bash
# FROM THE astrid-ios ROOT. Do NOT `cd ../astrid-web` first — see below.
../astrid-web/node_modules/.bin/tsx ../astrid-web/scripts/fixall-session.ts \
  acquire --pid $PPID --harness claude-code
```

Exit `0` means this checkout is yours. **Exit `2` means another live session is already running
`/fixall` here — stop, and do not read the queue.** Start again in your own worktree
(`npm run work:start <task-slug>` in astrid-web), which is what this steers toward rather than
away from: parallel runs are good, sharing one checkout is not.

Release when the run ends — the same command with `release --pid $PPID` — and `status` says who
holds the tree and whether they are still alive.

**Then, still before claiming anything, start the lease sidecar** (ADEV-470). Claims carry a
15-minute lease (web ADEV-449), and the server returns a task to Ready once its lease lapses.
A session that works longer than that without renewing loses its own task mid-run. On
2026-11-29 an interactive run lost ADEV-455 and ADEV-442 this way, twice each:

```bash
cd ../astrid-web && npx tsx scripts/heartbeat-held-claims.ts --loop --agent claude \
  --list aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36 --until-pid $PPID
```

Run it in the background. It exits with the session (`--until-pid`). It renews **only leases
taken after it started**, so a claim made before it started is never renewed. If you claimed
first, claim again once it runs, or restart it with `ASTRID_RUN_STARTED_AT` set to before the
claim. The scheduled loop starts this sidecar itself, so skip it when
`ASTRID_FIXALL_LOCK_HELD=1`.

There is no 180-minute stale-Doing sweep any more. A dead run's claim lapses by lease. Leases
are per claim, so they can't release another device's live task the way the board-wide sweep
could.

**The scheduled loop also takes a per-machine lock** (`acquire --machine`, ADEV-471) before the
tree lock and before reading any queue, so this Mac runs one unattended job at a time. The
weekly monkey waits on the same lock. Interactive sessions take only the tree lock, as above.
`npm run fixall:status` shows both.

**Unless `ASTRID_FIXALL_LOCK_HELD=1` — then the lock is already yours; do not acquire or
release it.** The scheduled runner (`scripts/fixall-loop.sh`) takes the lock with its own pid
*before* starting Claude, so it can skip a busy tree without paying for a session to find out.
Inside `claude -p`, `$PPID` is the claude process — a **different live pid** from the launcher's
— so an acquire here would come back `2` and the run would stop before reading the queue,
blocked by its own launcher. Releasing would be worse: it exits `1` as `held-by-other` and, if
it ever succeeded, would unlock the tree while the run was still editing it.

**Why not `cd ../astrid-web` like every other script here.** The lock is keyed to
`git rev-parse --absolute-git-dir` **of the current directory**, so running it from astrid-web
would lock the *web* checkout and leave this one unguarded — the exact failure the lock exists
to prevent, with a `0` exit that looks like success. Verified 2026-09-09: from astrid-ios the
git dir resolves to `astrid-ios/.git`; after `cd ../astrid-web` it resolves to
`astrid-web/.git`. astrid-ios has no `tsx` of its own, hence invoking astrid-web's binary by
path while staying put.

The OAuth scripts are the opposite case and **do** need `cd ../astrid-web`: `loadScriptEnv()`
looks for `.env.local` in `process.cwd()`, and that file lives in astrid-web. So the lock runs
from here and the claim runs from there — not a style difference, and swapping them breaks
both.

Three details that are easy to get wrong:

- **Pass `$PPID`, not the script's own pid.** In an agent's shell `$PPID` is the harness
  session itself, so the lock lives exactly as long as the run and clears itself if the
  session is killed. `process.pid` would be the `tsx` process, which exits in milliseconds, so
  every lock would read as stale to the next caller.
- **Staleness is process liveness, never an age limit.** A run can legitimately sit on one hard
  task for a long time, and a lock that expires under a working session is worse than no lock.

- **The lock is per working TREE, not per repository.** Two iOS sessions in two worktrees never
  see each other; two in one tree collide immediately. That is the arrangement to aim for.

**Why the board lanes do not already cover this.** `Ready` → `Doing` claims a **task**. It says
nothing about which **checkout** is being edited, and two sessions working two *different* tasks
in one tree corrupt each other just as thoroughly — on 2026-09-09 one moved `HEAD` while the
other had six files uncommitted. The lanes and the lock answer different questions; neither
substitutes for the other.

## Talk to Astrid through the MCP server — never the database

The `astrid` MCP server is the **only** way this loop reads or writes tasks. It runs
**locally over stdio** — `node ../astrid-web/mcp/astrid-mcp-launch.js`, the same entry
astrid-web uses — so it authenticates from the client-credentials pair in
`astrid-web/.env.local` and needs no browser. Its tools:

| Need | Tool |
|------|------|
| The queue | `get_agent_queue` `{ agent: "claude", listId: "aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36", includeUnassigned: true, spillListIds: ["a623f322-4c3c-49b5-8a94-d2d9f00c82ba"], capabilities: ["xcode", "node", "cargo"] }` (drop the last two when `FIXALL_SPILL=0`; see *Web and core work when the iOS queue is empty*) |
| Read a task | `get_task` `{ taskId }` and `get_task_comments` `{ taskId }` |
| Comment (strategy, progress, report) | `add_comment` `{ taskId, content, type: "MARKDOWN" }` |
| Working on it | `update_task` `{ taskId, statusRole: "doing" }` — where a task stays until its build is ready |
| Complete | `update_task` `{ taskId, completed: true }` — **only once a TestFlight build carries it**, see below |
| File the other repo's half | **Not `create_task`** — its `listId` is silently dropped (the API wants `listIds`; verified 2026-09-06, the task lands on no list). Use the OAuth scripts: `cd ../astrid-web && npx tsx scripts/create-task.ts "<title>" "<desc>" -p 2` (web board) or `scripts/file-ios-task.ts` (iOS board). |

If the MCP tools are not loaded, they are deferred — load them with
`ToolSearch "select:mcp__astrid__get_agent_queue,mcp__astrid__get_task,mcp__astrid__get_task_comments,mcp__astrid__add_comment,mcp__astrid__update_task"`.

**If the session reports `astrid` failed to connect,** it is one of two local causes — MCP
servers only attach at startup, so neither is fixable mid-run:

- **`dist/mcp/mcp-server-oauth.js` missing** (build output is gitignored) → in astrid-web,
  `npm run build:mcp:oauth`, then start a new session.
- **`ASTRID_OAUTH_CLIENT_ID` / `_SECRET` missing from `astrid-web/.env.local`** → see
  astrid-web `docs/setup/MCP_OAUTH_SETUP.md`.

The launcher prints which one it is on stderr; reproduce it with
`node ../astrid-web/mcp/astrid-mcp-launch.js < /dev/null`. Say what is broken and stop —
do not fall back to scripts, and never to the database.

**This used to be the hosted endpoint `https://www.astrid.cc/mcp`, which is why it kept
failing here.** That transport is OAuth-authorization-code: it answers `401` with a
`www-authenticate` challenge until a browser flow has run, and a scheduled `/fixall` has no
browser, so every unattended run reported `ConnectionRefused` (2026-09-13). stdio carries its
own credentials, which is the property this loop actually needs.

**Direct database access (`DATABASE_URL_PROD`, `ios-tasks-direct.ts`, `create-ios-tasks.ts`,
Prisma) is for deep repair only** — Jon, 2026-08-29 — and never part of this loop. It bypasses
visibility, the assignee handshake and the due-date gate, and a queue read that way hands back
work that was deliberately scoped out.

**What the MCP cannot do yet:** claim a task, move one to `Waiting`, or hand one back. For
those board-etiquette steps only, use the OAuth scripts in astrid-web (not the DB):

```bash
# CLAIMING — atomic. Requires Ready and writes Doing in one conditional update.
cd ../astrid-web && npx tsx scripts/claim-fixall-task.ts <taskId> ready --agent claude

# Blocked on time or another task → Waiting, WITH its condition (the server refuses Waiting
# without one, 422 WAITING_NEEDS_CONDITION). Entering Waiting unassigns unless --keep-assignee;
# keep it when the loop owns the recheck.
cd ../astrid-web && npx tsx scripts/set-task-status.ts <taskId> Waiting --until 2026-12-01T09:00:00Z --keep-assignee --agent claude
cd ../astrid-web && npx tsx scripts/set-task-status.ts <taskId> Waiting --blocked-by AITD-123 --keep-assignee --agent claude

# Blocked on a PERSON → not Waiting: back to the Inbox, assigned to them, in one write.
cd ../astrid-web && npx tsx scripts/assign-task.ts <taskId> jonparis@gmail.com --handback --agent claude
```

**Exit `2` from the claim (`CLAIM_CONFLICT`) is not a failure — move to the next task
silently.** It means a peer session claimed it first, which is the ordinary outcome of two
loops sharing a board. Exit `0` is yours.

**Pass `--agent claude`.** Omitted, the claim assigns to **Copilot** — the GitHub Actions
worker calls the script positionally and that default has to keep meaning what it always did.
A Claude Code loop that omits it hands its own work to another harness.

Reading the queue and then writing `Doing` as two steps is what this replaces: the window
between them is how two sessions came to work AWTD-865 at the same time on 2026-09-09.
`set-task-status.ts` is still right for `Waiting` (with its condition) and `assign-task.ts
--handback` for handing a task back — only the *claim* has to be atomic.

If the atomic claim fails (other than a conflict), report it and **do not execute that task**.
Never substitute a status update or database write for a successful claim. Failures of the
other status/assignment helpers must also be reported on the task; they do not prove that a
transition happened.

### Questions and ordinary task-comment replies

This adapter depends on the shared web handback/resume API **and** its matching
`claim-fixall-task.ts` deployment. Until both are deployed, report missing resume support;
do not simulate it with a manual status change, reassignment, or a fresh Ready claim.

When the agent needs an answer, post the question as the actual agent mailbox in the Decision
format (astrid-web `docs/DECISIONS.md`), with the exact line `AGENT-HANDBACK: claude` last:

```markdown
**Decision:** Should iOS and Mac get the editor now?

- **1.** Leave it web-only and close this (recommended)
- **2.** Build only the trade-off and autonomy parts
- **3.** Build the full editor to match web

Why 1: the people who edit it are on web, and Apple already reads the effective policy.

AGENT-HANDBACK: claude
```

**Every option opens with a bold number, `- **1.** …`.** A plain list number before bold text
(`1. **Leave it web-only.**`) is not a Decision: no client draws cards for it, and Jon has to type
the answer (ADEV-336). Keep each option a short phrase — a tapped card posts it back verbatim —
and put the reasoning in prose after the list, not inside the options. `(recommended)` goes at the
end of exactly one option. `scripts/test-decision-format.mjs` holds this example to the shared
contract fixture.

Then hand it back with `assign-task.ts <taskId> <email> --handback --agent claude`: the **Inbox**,
assigned to that human. Waiting on a person is not Waiting. The hand-back is what puts the
**"New question"** pill on the card and floats it to the top of Jon's Inbox
(`attentionReason: agent_question`, web ADEV-505); a task merely created and assigned to him
gets neither, so always hand back rather than assign.

**Every blocker on Jon has this home, and only this one** (Jon, 2026-12-06: "the home on the
board is on the inbox with the 'new question' tag"). Something only he can do — a credential, a
file to delete, an Apple agreement, a choice — becomes a task in his Inbox with the pill. If no
task owns it yet, create one (`create_task` with `listIds: ["aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36"]`),
post the Decision on it, then hand it back as above. A "Jon needs to…" sentence in chat, a list
message or a closing comment is not a home: before a run ends, check that every such sentence
it wrote names its Inbox task. Jon can answer in that task's
ordinary comments; he need not issue a
command or reassign the task. The marker is mailbox attribution, **not approval** for a
submission, upload, or other privileged action.

A qualifying human reply appears in `attention.tasks` with a `resume` object containing
`listId`, `assigneeId`, `handbackCommentId`, `replyCommentId`, and `commentWatermark`. Read the
task and its comments first; pass that **unchanged** resume object and watermark to the
shared helper from the configured web tooling checkout:

```bash
npx tsx scripts/claim-fixall-task.ts <taskId> resume <commentWatermark> \
  --agent claude --resume-context '<JSON resume object>'
```

Proceed only on exit 0. Exit 2 / `CLAIM_CONFLICT` means the task, reply or assignment changed;
re-fetch rather than overriding it. The server checks board membership, mailbox/marker
authorship, human assignee, Inbox state, due date and exact reply/watermark atomically.
Never resume another board or another agent's question. Re-check the queue after responding,
and use the usual strategy/progress/completion comments for the resumed work.

**Before touching code on a resumed task, check that nobody finished it meanwhile** (ADEV-856).
This applies to any task that comes back after a hand-back: a `resume` claim, and a Ready task
whose comments end in an answered `AGENT-HANDBACK` card. Pass the hand-back comment's
`createdAt`:

```bash
npm run check:landed -- <TASK-ID> --since <hand-back comment createdAt>
```

- **Exit 0, `NOT-LANDED`:** no commit on `origin/main` names the task since the question. Work it.
- **Exit 3, `LANDED`:** it lists the commits. Read them. If they already did the work, do not
  redo it: say so on the task with the shas, and close or move it as the landed work implies
  (Testing, with an `**Awaiting build:**` marker naming the landed sha). If they did only part
  of it, work the rest from there.
- **Exit 1:** the check itself failed. Say so on the task and work it with care.

On 2026-12-10 an interactive session finished ADEV-806 by hand while Jon's answer on its card
resumed it in a loop run, which made the same pin bump again and needed a card to throw it
away. The interactive session held neither the tree lock nor the claim, so the board did not
show the work as taken. Jon chose this check over making interactive sessions claim or lock.

### A command outside the allowlist is asked, not refused (ADEV-249)

In the scheduled run, a tool call that `.claude/settings.json` does not allow is no longer
simply refused. `scripts/fixall-loop.sh` installs a `PermissionRequest` hook
(`scripts/fixall-permission-hook.mjs`, rules in `scripts/lib/permission-decision.mjs`). The hook
posts the request on the run's claimed task as a decision signed by Claude: **1. Allow once / 2.
Allow for this task / 3. Deny**. It then waits up to 2 minutes (`FIXALL_APPROVAL_WAIT_SECONDS`; 20 until 2026-12-19)
for Jon to tap an answer on the phone, web or Mac.
For that wait the task is handed to the list's owner in the Inbox, so the card says **Waiting on
you**. When the wait ends the hook gives it back to Claude in Doing, unless Jon moved it elsewhere
in the meantime (2026-12-09, ADEV-729: a 20-minute wait sat in Doing with no label).

**Most requests never need to be asked, so write commands the allowlist can match.** It matches a
command by its first words. The same work passes or stalls depending on how it is spelled:

- **One plain command per call.** No `&&`, `;`, pipes, redirects, `$( )` or second lines. Use the
  Read and Grep tools in place of `head`, `tail`, `sed` and `grep`. The one chain that is allowed
  is the board helpers' own `cd ../astrid-web && npx tsx scripts/<helper>.ts …`.
- **Relative paths to the sibling checkouts** (`../astrid-web`, `../astrid-core`), never absolute
  ones. `git -C ../astrid-core fetch origin` is allowed; the same command with the absolute path
  is not.
- **In a core or web worktree, go through `scripts/core/worktree.sh` or
  `scripts/web/worktree.sh`.** Never `cd` into one.
- **Return to your own checkout after every `cd ../astrid-web && …` helper**: `cd ../astrid-ios-loop`
  in a scheduled run (ADEV-681), `cd ../astrid-ios` interactively. The directory persists
  between calls, and the next command would otherwise need a form that is not allowed
  (`npm --prefix`, `git -C ../astrid-ios`). ADEV-489 waited 20 minutes on each.

A request that breaks the first two rules is not put to Jon the first time. The hook sends it
straight back with the rewrite, and the run re-issues it in the plain form. Sending the identical
request a second time does ask. ADEV-328 is why: two requests waited 20 minutes each on
`git -C <absolute path> fetch && … | head`, the task was handed back twice, and it sat 13 hours
on commands that were allowed all along.

What the run sees:

- **Sent back with its plain form:** re-issue it as the message says. Nobody was asked.
- **Allowed:** the call runs.
- **Denied:** the call fails with a reason. Do not retry it; find another way, or say why in the
  report.
- **Option 4, "Allow everything this task needs"** (or a typed `allow everything` / `allow all`)
  on any of the run's cards allows every later request on that task without asking again
  (ADEV-729: a four-step chore asked Jon seven times in 21 hours, one command at a time). The
  settings deny list still refuses what it refuses: the hook only sees requests that would be asked.
- **A typed `allow`, `yes`, `allow for this task`, `deny` or `no`** counts as the option it
  names, when it is the whole reply ("Allow." used to be read as a deny).
- **Answered in any other words:** the call is denied and you are told to read the task's latest comments.
  Do that, and treat the comment like any of Jon's instructions on the task.
- **No answer in time:** do not retry it. The hook has already handed the task to its owner, and
  it leaves it there, still drawn "Waiting on you" (ADEV-745). Until 2026-12-10 it gave the task back
  to the agent after the wait, so an open card showed nothing. The card ends `AGENT-HANDBACK: claude`,
  which makes it the hand-back question. Do not post another Decision or hand the task back again.
  Stop working the task: commit any work in progress on its branch, say in the report that it waits
  on the card, and take the next Ready task. It does not count toward `ASTRID_FIXALL_MAX_TASKS`, and
  it is not a failure: the run still ends `RESULT: OK`. The owner's answer resumes it on a later run,
  and the hook then finds the answer and allows or denies without asking again.

**A request that only reads is allowed without asking** (Jon, 2026-12-06: "give claude [the]
capability to approve more that are safe"). `safeToAllow` in `lib/permission-decision.mjs`
passes the file tools that read (Read, Grep, Glob) and a Bash command whose every segment, across
`&&`, `;` and pipes, is a known read-only command: `ls`, `cat`, `grep`, `find` without `-exec` or
`-delete`, `sed -n 'N,Mp'`, `git log/show/diff/status/fetch/…`, `gh pr view` and other `gh` reads,
`gh api` without a method or fields, `xcrun simctl list`, `launchctl list`, `npm run
fixall:status`. Throwing output away (`2>/dev/null`, `2>&1`) is fine. Anything that redirects
output to a file, substitutes a command (`$( )`, backticks), backgrounds, writes, deletes, pushes,
runs a script or reaches the network some other way (`curl`) is still asked, and so is any
request whose words point at a secret (`.env`, `.pem`, `token`, `secret`, `security`, `printenv`
and the like). Each auto-allow is logged with its time and command in
`~/Library/Application Support/Astrid/fixall-approvals-used-auto` (`FIXALL_APPROVALS_AUTO`).
Widening the list is a change to that function and its test, not to the allowlist.

**Routine writes are on the allowlist** (`.claude/settings.json`, pinned by
`scripts/test-loop-allowlist.mjs`; Jon, 2026-12-12: "require less permissions for tasks"). 25 cards
between 2026-12-09 and 12-12 waited 47 hours in total for answers, and almost all were routine.
Without a card, a run may now:
- Use local git: `cherry-pick`, `revert`, `restore`, `stash`, `rebase`, `switch`, `rm`, `mv`,
  `reset --keep` and `--soft`, and `git -C` into the core, web and iOS worktrees.
- Run the repo's own scripts (`./scripts/…`, `scripts/…`) and `node --test` / `node scripts/…`.
- Use `cp`, `mkdir`, `unzip` and `sed`.
- Use the board tools that move tasks: `add_blocker`, `remove_blocker`, `handoff_task`, `claim_task`.
- Fetch task attachments from Astrid's blob store.

Phrase commands so they match:
- **Narrow a Mac UI run with an argument:** `npm run test:mac:ui -- --only "<Class>/<test>"`, not a
  `MAC_UI_ONLY=…` prefix, which matches no rule.
- **Drop commits with `git reset --keep <sha>`.** `--hard` still asks.
- **Reply on a PR thread with `scripts/reply-pr-comment.sh <repo> <pr> <comment id> "<body>"`.**
  `gh api` stays off the list because it can merge and delete.

These still ask: `git reset --hard`, `git clean`, `rm`, `curl` and anything else outside the list.
A force push (`git push --force`, `-f`, `+ref`) is denied outright.

Notes:

- With no task claimed yet, there is nowhere to ask, so the request is denied.
- "Allow for this task" covers the same request again, across runs. "Allow everything this task
  needs" covers every request on the task, across runs. "Allow once" is used up by
  one call; the used answers are listed in `~/Library/Application Support/Astrid/fixall-approvals-used`.
- `FIXALL_APPROVALS=0` turns the hook off.
- Interactive sessions never get the hook.

## The workflow itself is shared

**Read [`../astrid-web/docs/FIXALL_WORKFLOW.md`](../../../astrid-web/docs/FIXALL_WORKFLOW.md)
— it is the canonical description** of the queue, the board etiquette (`Doing` / `Waiting` /
handing back), the per-task loop (strategy comment → branch → RED-GREEN TDD → gates → report),
filing the other repo's half, and re-checking after every task. It is one workflow, not two;
this file holds only what is different about the iOS repo.

### What `get_agent_queue` returns

A task is in the queue only when **all** hold: Ready status, **assigned to `claude` or
unassigned**, on the given list, and due now (a task with a future `dueDateTime` is listed under `held.scheduled`
with when it comes due). It answers `empty: true` when there is nothing to do.

- **Unassigned Ready tasks are yours to claim** (`includeUnassigned: true`; they come back with
  `assigned: false`). On this board Ready is the hand-off. Claim before working — the claim
  assigns the task and moves it to `Doing` atomically, so `CLAIM_CONFLICT` means a peer loop
  took it first. A task assigned to a person or another agent is never in the queue.
- **`Doing` is ignored.** It never queues: another agent or a person is already working it.
- **Inbox ideas come back too, as `inbox.ideas`** (with `includeUnassigned: true`, ADEV-227).
  After the queue and your attention items, clarify them per
  [FIXALL_WORKFLOW.md → *Clarifying Inbox ideas*](../../../astrid-web/docs/FIXALL_WORKFLOW.md):
  promote a clear note to Ready, or post one Decision and hand it back to its creator. The
  scripts run from astrid-web with `--agent claude`, as the claim does.
- **A queue held up by the clock is not an idle one.** If `empty` but `held.scheduled` is
  non-empty, say when the next task comes due rather than just "empty".
- **Re-check after every task with the same call** — never work from the opening snapshot. New
  tasks arrive mid-run and a REOPENED task looks exactly like one never done; a reopened task
  means the previous fix missed, so find a different cause.

### Web and core work when the iOS queue is empty (ADEV-469)

The queue call names the web board as a **spill** board, with this Mac's capabilities
(`xcode`, `node`, `cargo`). iOS work and attention always come first. The server offers a web
task only when this board is idle, the web task has waited long enough, and its declared needs
fit (web ADEV-452; the launcher's preflight asks the same, web ADEV-481). An offered item carries
`board.home: false`, and `spill.boards` says why each board was or wasn't offered.

A spilled web or core task is worked **the way a cloud worker works it**, by astrid-web's
`docs/FIXALL_WORKFLOW.md` and `docs/FIXALL_WEB.md`, never in this checkout or in the shared
`../astrid-web` tooling checkout:

1. Claim it from astrid-web as usual (`claim-fixall-task.ts <id> ready --agent claude`).
2. Work in **its own worktree**, through the helper: `scripts/web/worktree.sh start <KEY>-<slug>`
   then `… run <KEY>-<slug> npm ci` for web (ADEV-489), or `scripts/core/worktree.sh start <slug>`
   for astrid-core. Not web's `npm run work:start`: its folder is one a scheduled run cannot
   edit in, and it copies `.env.local`. Every `npm`, `npx`, `git` and `gh` there goes through
   `scripts/web/worktree.sh run <slug> …`; commit messages and PR bodies are files beside the
   worktree (`../astrid-web-worktrees/<slug>.msg`), passed with `-F` / `--body-file`.
3. Run **that repo's gate** (`worktree.sh gate <slug>` in both), open **one PR**, and hand off with `AWAITING-DEPLOY: <full sha>` (web) or `AWAITING-MERGE` (core), as the web
   workflow says. The ship workflow lands and deploys it. No production credentials are needed.
4. Do **not** run the web board's landing sweep or its stale-Doing sweep. Those stay with the web
   board's own loops.
5. A spilled task is one of the run's `ASTRID_FIXALL_MAX_TASKS`, and a run spills at most one. Name
   the board in the run's `RESULT:` line and in the list-chat summary.

The scheduled loop renews leases on both boards (one heartbeat sidecar per board). Interactively,
start a second sidecar with `--list a623f322-4c3c-49b5-8a94-d2d9f00c82ba` before claiming a web
task.

## A batch run: up to `ASTRID_FIXALL_MAX_TASKS` tasks, one gate (Jon, 2026-12-20)

One task a run gave about one task every one to two hours while five waited in Ready. The gate
(`npm run predeploy`, about an hour) was most of every run. The 2026-12-19 interactive batch did
four tasks in two hours by building them side by side and gating them once. A scheduled run now
does the same. The launcher sets the cap (three by default, fewer when the disk is short) and
grows the bounds with it: a 180-minute watchdog, new work until 120 minutes, $10 a task.

With a cap of 1, work the task in the loop tree as before and skip this section.

1. **Attention first.** Questions, replies and resumes come before new claims, as always, and
   a resumed task counts toward the cap.
2. **Claim, then build.** Run `npm run fixall:clock`, then claim Ready tasks one at a time
   up to the cap. Claim them all before building any of them. If two tasks plainly edit the same
   files, claim one and leave the other for the next run. Post each task's strategy comment.
3. **One worktree per task**, from the loop's main:
   `git worktree add ../astrid-ios-worktrees/<KEY> -b fix/<key>-<slug> $ASTRID_FIXALL_MAIN_BRANCH`.
4. **One subagent per task, all started in one message, in the foreground** (the Agent tool,
   never `run_in_background`). Several Agent calls in one message already run side by side, and
   the turn waits for every one. In `claude -p` the process ends when the main turn does, and a
   background subagent dies with it: on 2026-12-20 a run started three in the background, ended
   13 minutes later, and left all three tasks uncommitted in their worktrees with their leases
   lapsing. If a subagent stops early, resume it with SendMessage before the turn ends.
   **A task whose worktree already exists** (its comments name it) is resumed from there: the
   brief says to commit what is in it first, then carry on.
   A subagent knows only its brief, so the brief says:
   - the task id and uuid, and its worktree's absolute path;
   - work only in that worktree, with Read, Grep, Edit and Write by absolute path; run git as
     `git -C ../astrid-ios-worktrees/<KEY> …`; one plain command per Bash call (see the allowlist
     section above). Every command that is not plain waits 20 minutes for an answer;
   - a RED test named after the task id, then green;
   - build and test only with `-derivedDataPath ../astrid-ios-worktrees/dd-<KEY>`, on its own
     simulator `Fixall-<KEY>` (`xcrun simctl clone "iPhone 17" Fixall-<KEY>`), and only the
     tests it needs (`-only-testing:`). No `npm run predeploy`, no `npm run test:mac`, never
     `git stash`, and never touch another worktree or the loop tree;
   - a core half goes through `scripts/core/worktree.sh`, as in *astrid-core* below;
   - commit on its branch (the message in `../astrid-ios-worktrees/<KEY>.msg`, passed with `-F`)
     and report the sha, the tests it ran, and what is left. A slice that is left goes in the
     report, not in an uncommitted file.
   While they work, the main session starts no build of its own, and **does not end its turn
   until every subagent has reported** and its branch is committed.
5. **Merge each branch as its subagent reports.** Read its diff, then
   `git merge --no-ff fix/<key>-<slug>` in the loop tree. A small conflict is resolved there.
   A large one leaves that task out: push its branch, comment where it stopped, and put it back
   in Ready.
6. **One gate on the merged tree.** Check the clock. Then run `npm run predeploy`, and after it,
   never alongside it, `npm run test:mac` when any change touches `Core/` or Mac. When the gate
   is red, find the task that broke it. Drop that merge with `git reset --keep <sha before it>`,
   put the task back in Ready with the failure, and gate again only if the clock allows.
   Otherwise commit nothing more and end the run with the rest unlanded on their branches.
7. **One `npm run land`.** Each landed task moves to Testing with its own completion comment
   ending in `**Awaiting build:** \`<its sha>\``. A partial slice goes back to Ready with what
   is left.
8. **Clean up before the run ends:** `git worktree remove` each task's worktree, delete its
   `dd-<KEY>` folder and its `Fixall-<KEY>` simulator. Four leftover builds filled this disk on
   2026-12-19.

Do not start a second batch in the same run. End `RESULT: OK — <n> tasks`, and the launcher's
chain starts the next run at once while Ready still holds work.

## What is different here

- **PUSH WHEN THE RUN IS DONE — do not ask** (Jon, 2026-09-06, superseding the 2026-08-18
  ask-first rule). Emptying the queue ends with `main`, `iosdev` and `macdev` pushed, so a
  TestFlight build is already on its way by the time Jon looks. His reason: *"I want to look at
  work when you are done. I don't want to tell you to push it so I can look at it and then
  wait."* Asking made him wait twice — once for the ask, once for the run.

- **ONE push per run, at the end — never per task.** This is what the old ask-first rule was
  actually protecting, and it still holds: **a push per fix burned through the Xcode Cloud
  allotment.** Every ship pushed three branches and started FOUR runs — `iosdev`, `macdev`,
  plus iOS Release and Mac Release on `main` — so one fix cost four runs, and shipping several
  fixes an hour apart exhausted the month. Once it is gone, every run is created and cancelled
  before it starts (`startedDate: null`, `cancelReason: null`) and `POST /v1/ciBuildRuns`
  returns 500, which looks exactly like an Apple outage and cost hours to diagnose. See
  [[xcode-cloud-runs-canceled]]. (The two Release workflows became manual-only on 2026-08-27,
  so a push now starts two runs rather than four — batching still matters.)

- **Landed work moves to Testing; a VALID build is reported there; Done is a person's move**
  (ADEV-781). The rule is the same on every board and is stated once, in astrid-web
  [docs/FIXALL_WORKFLOW.md → *Work on `main` moves to Testing; only a person moves it to
  Done*](../../../astrid-web/docs/FIXALL_WORKFLOW.md) (Jon, 2026-12-10: *"Humans can move to
  done."*). On this board:
  1. **Doing** while the run builds it and until it lands (`npm run land`).
  2. **Testing** once its commit is on `main`. The closer moves it there on the next tick and
     removes it as a blocker from the tasks waiting on it, so they wake. A session may also move
     it at once with `update_task { statusRole: "testing" }`.
  3. **In TestFlight:** when a VALID build carries the commit, the closer comments once ("Ready
     to try", ending with a `**Live in TestFlight:**` line) and **leaves it in Testing**.
  4. **Done** is Jon's move, or an agent's on his say-so on the task. A task behind a feature
     flag or waiting on experiment results stays in Testing as long as needed.

  Only a repeating task (it rolls on only when completed) or one closed as not done is still
  completed by the closer, with the old closing comment. This replaced "a task is DONE when the
  TestFlight build carrying it is ready" (2026-09-21), which kept follow-ups waiting a build
  cycle after the code they needed was on `main`.

  The build report names the build. Nothing on `/v1/builds` carries a commit, so the
  link runs through the Xcode Cloud run number, which is also the build number:

  ```bash
  node scripts/asc-appstore.mjs runs --limit 6   # build number -> status -> commit
  node scripts/asc-appstore.mjs builds ios       # that number's processing state (want VALID)
  git merge-base --is-ancestor <fix-sha> <run-sha> && echo "the build carries the fix"
  ```

  Use `--is-ancestor` rather than eyeballing the subject line: one build carries several tasks,
  so the run's own commit message usually names a *different* task than the one being closed.

  Never say it shipped: an App Store submission is a separate, deliberate act.

- **When a run ends before its build does**, leave the landed tasks to the closer (it moves them
  to Testing) and say so in the run message. The webhook has lagged up to ~36 minutes and a build takes longer still, so the
  last thing a run does is often not the last thing a task needs.

  **Never wait for the build** (Jon, 2026-12-08: *"Don't block on the build step"*). Once the
  task is pushed and its comment ends with the marker below, it is finished as far as this run
  is concerned: take the next Ready task, or end the run so the launchd shim can chain the next
  one. Do not poll Xcode Cloud or App Store Connect for it. The closer moves the task to Testing
  and reports its build when it is VALID, on every tick, without a session.

  **End the pushed task's comment with the marker line** — the fix commit, full or short sha:

  ```
  **Awaiting build:** `<fix-sha>`
  ```

  The loop works from that line itself, on every tick, without a session:
  `scripts/close-built-tasks.mjs` finds each Doing or Testing task assigned to claude and takes
  its newest marker (only if newer than the task's last completion, so a reopened task is never
  reported on the fix that missed). It moves the task to Testing once the commit is on `main`,
  and reports the build once a VALID iOS or Mac build contains it, signed as the agent.
  **Without the marker nothing moves it.** Closing used to be a
  step inside a session, and a quiet queue never starts one, so tasks sat in Doing until
  someone noticed (Jon, 2026-09-27: *"Make sure the fixall script resolves the doing tasks"*).
  A task with no marker is still closed by hand, as below.

  **The closer also says why a task is still waiting** (2026-12-06, after "what is up? why stuck
  in doing for so long?"). For a fix that no VALID build carries yet, it looks at the Internal
  workflows' Xcode Cloud runs and comments on the task once per commit and reason, under a
  `**Build watch:** \`<sha>\` <reason>` line:
  - every run containing the fix ended **failed** or cancelled: it names the runs;
  - the fix is **unpushed**, not on `iosdev`/`macdev` 40 minutes after the marker;
  - no run picked the fix up within 40 minutes: it **triggered** iOS Internal testers and Mac
    app internal testers on their dev branches (`POST /v1/ciBuildRuns`), once per commit.
  These comments are posted as the agent and never count as a reply to a person (ADEV-360).

- **A bug in how something feels is proved in the real app, not only in rule tests** (ADEV-585:
  three TestFlight round trips on a board that would not scroll, each with every paging-rule test
  green). For scrolling, swiping, keys, drag, focus or animation timing, the RED test drives the
  running app: a Mac UI test (`Astrid MacUITests`, signed in with the run's fixture account) or
  an iOS UI test, asserting what the person sees move. Its completion comment says
  **verified in the app**, with the macOS/iOS version it ran on, or says plainly that it could
  not be reproduced on this machine and what was done instead. Jon's Mac and this one have
  behaved differently (macOS 27.2 here). A picture for the task comes from
  `MacWindowEvidence` (the app window only); a full-screen capture shows the desktop and is
  banned in the Mac UI tests by `check:contracts`.

- **Gates:** `npm run predeploy`, plus the Mac suite for anything touching `Core/` or Mac:
  ```bash
  xcodebuild test -scheme "Astrid Mac" -destination "platform=macOS" \
    -only-testing:"Astrid MacTests" -quiet
  ```
  Re-run them on the MERGED tree, not just the branch — a merge can break what neither side
  broke alone.

- **The design counts only go down** (AITD-608). Predeploy fails when a change adds a colour,
  size, duration, dark-scheme ternary or English sentence that should have come from
  `Theme`/`AstridTokens` or `Localizable.strings` (`npm run design:metrics` shows the counts).
  Use the token or key. Never raise `scripts/design-metrics.budget.json` to get a fix through.
  If a change lowers a count, run `npm run design:metrics -- --update` in the same commit, so
  the next change can't quietly spend the gain.

- **A visible change is captured beside the web** (ADEV-1018). When a change moves something a
  person sees on a screen `npm run parity:check` covers, run it for those screens
  (`npm run parity:check -- --screens list,board`), open the pictures, and attach them to the task
  with `upload-task-attachment.ts`. Name each difference that `summary.md` does not list as agreed.
  A bug fix also looks at the other side for the same bug. The loop runs the full set every night
  and files a web-board task for a screen that changed (`npm run parity:nightly`), so a change
  meant to move one side says so on its task.

- **Fix the pattern, not the place** (ADEV-956; the rule is in [ASTRID.md](../../ASTRID.md) §1).
  Before the strategy comment, name the pattern and every surface that shows it, iOS and Mac
  and the share extension. Fix it in core or the one shared view, not in the screen the task
  names. `check:contracts` rule `twins-change-together` fails a change to one side of an iOS ⇄
  Mac twin in `scripts/twin-views.json` unless the other side changes too or the twin's
  `platform` list says why they differ.

- **A running gate is a reason to WAIT, not a reason to end the turn.** On 2026-09-22 the
  17:30 run wrote its fix, started the suite, said *"Fix applied; the green run is going.
  Waiting on it before the full gates"* — and then ended, leaving four modified files
  uncommitted on a branch. The loop saw exit 0 and recorded `RESULT: OK`; the next 25 ticks
  skipped on the tree it left, for 12 hours, with the queue non-empty the whole time
  (AITD-426).

  **Never end a turn with uncommitted changes.** The tree you hand back is either committed
  or it is not finished. If a gate is still running, wait for it — that is what the 120-minute
  watchdog and the budget cap are for, and a run that is killed by one of them is reported
  honestly, which is strictly better than one that exits 0 having left a mess. If you truly
  cannot finish, commit the work in progress on its branch and say so on the task, so the
  next tick starts from a clean tree instead of refusing to start at all.

  The loop now checks `git status --porcelain` after the run as well as before, so this
  fails loudly (`RESULT: FAILED — run left the tree dirty`, a message on the board, and a
  strike against the wake keys) rather than being inferred from the next tick's skip.

- **Check the clock before starting anything new: `npm run fixall:clock`** (ADEV-855). A
  scheduled run has two deadlines. After the soft one (90 minutes, `FIXALL_SOFT_MINUTES`) it
  takes no new work. The 120-minute watchdog is the hard one and kills the run. On 2026-12-10
  the watchdog stopped a run partway through its own predeploy, and the next run had to start
  the gate again. Run the clock before each claim, attention item, Inbox idea or spilled task,
  and before starting a gate (`predeploy`, the Mac suite, a core `gate`).
  - **Exit 0:** go ahead. The line says how many minutes are left to each deadline. Outside a
    scheduled run it says `no deadline`.
  - **Exit 3, past the soft deadline:** start nothing new.
    - If a gate is already running, wait for it, then land as usual.
    - If the next gate has not started, do not start it. Commit the work on its branch, say on
      the task where it stopped, and end the run. The next run gets a full window and picks it
      up from the branch.
  - A gate may first wait its turn behind CI or another session (ADEV-1142), and that wait counts
    against the watchdog. `npm run heavy:status` shows the line before you start one.
  - Never start a gate that will not fit before the watchdog: a full `predeploy` can take over
    an hour.

- **No `CURRENT_PROJECT_VERSION` bump per fix.** It does not name the TestFlight build:
  measured 2026-08-18, TestFlight's numbers are the Xcode Cloud RUN numbers (877, 878, 882…)
  while the repo said 254. Tell Jon the build number or the commit, not the bump.

- **An App Store submission, deleting files, or a significant architecture change still needs
  asking.**

## astrid-core: this loop works it (Jon, 2026-11-15)

> *"Let's have Astrid web and iOS both take over core tasks, so we wait less on Windows. Windows
> can focus on implementing the windows experience. But it is the least used, least mature, so it
> should not hold dependencies for the other interfaces."*

The canonical rule is astrid-web `docs/FIXALL_WORKFLOW.md` → *astrid-core is worked by web and
iOS, never blocked on Windows*. What it means here:

1. **Which board.** A core task whose first consumer is the Apple apps goes on **this** board,
   and this loop works it. Every other core task goes on the web board. **Never file core work on
   the Windows board**, and never park an Apple task waiting on a Windows one.
2. **When an Apple task needs a core change, do the core half here.** Don't file it somewhere else
   and wait. Work the core PR first, then the Apple half against the new pin.
3. **How — in astrid-core, through `scripts/core/worktree.sh`:**

   ```bash
   scripts/core/worktree.sh start  <slug>          # fresh origin/main -> ../astrid-core-worktrees/<slug>, branch fix/<slug>
   scripts/core/worktree.sh run    <slug> cargo test -p astrid-core adev_123
   scripts/core/worktree.sh run    <slug> cargo xtask gen-schema
   scripts/core/worktree.sh gate   <slug>          # the whole local gate, one RESULT: line
   scripts/core/worktree.sh run    <slug> git add -A
   scripts/core/worktree.sh run    <slug> git commit -F ../<slug>.msg
   scripts/core/worktree.sh run    <slug> git push -u origin fix/<slug>
   gh pr create --repo Graceful-Tools/astrid-core --head fix/<slug> --title "…" --body-file ../astrid-core-worktrees/<slug>.pr.md
   gh pr checks <n> --repo Graceful-Tools/astrid-core --watch
   gh pr merge  <n> --repo Graceful-Tools/astrid-core --merge --delete-branch
   scripts/core/worktree.sh finish <slug>
   ```

   - **Why the script.** A scheduled run may only edit and `cd` inside the folders it was started
     with. The loop adds `../astrid-core-worktrees` before the run, and the script is the one
     allowlisted way to run `cargo`, `git` or `gh` inside a worktree there. A worktree anywhere
     else (the old `../astrid-core-<slug>`) costs an approval request per edit and per command.
   - Edit files in the worktree with the Edit and Write tools, by path
     (`scripts/core/worktree.sh path <slug>` prints it).
   - Write a commit message or PR body with the Write tool to `../astrid-core-worktrees/<slug>.msg`
     / `<slug>.pr.md`, beside the worktree and not in it, and pass the file. A multi-line `-m` is
     not a plain command.
   - **Never edit or check out the shared `../astrid-core` checkout.** Other loops read it, and a
     checkout there detaches its HEAD under their local commits. `start` only fetches there.
   - Read astrid-core's `CLAUDE.md`. Its rules apply: `astrid-rules` stays pure, contracts are
     fixtures (web first), and iOS wins a divergence.
   - Write a RED test that names the task id, then make it green.
   - **`gate` runs astrid-core's whole local gate** in its order: fmt, clippy, the tests with and
     without default features, the `cargo xtask check-*` commands and the wasm build. It checks
     contracts against astrid-web's `origin/main`, as CI does, so a stale local web checkout
     cannot fail it. It stops at the first red step and names it.
   - A wire type change means `cargo xtask gen-schema`. Read that diff, because it lists what the
     clients must follow.
   - Open the PR and wait for CI to go green. CI covers the Android NDK and wasm builds, so no
     special toolchain is needed locally.
   - Merge with a **merge commit**, then `finish`.
   - astrid-core has no deploy: merged to `main` is done for the core half. Say so on the task,
     with the PR and the merge sha.
4. **Then bump the Apple pin here, as its own change.** Run
   `scripts/core/release-xcframework.sh <merged core sha>`. It does three things:
   - pins `core/Cargo.toml`
   - builds and publishes the `core-<short>` xcframework release
   - points `Packages/AstridCore/Package.swift` at the release by URL and checksum

   Commit the three files it changes with the Swift side (`docs/CORE_MIGRATION.md`). Run
   `npm run test:core` and the usual gates. Write the commit subject as
   `bump core <old> -> <new>`, the way AITD-676 did.
   - If only `core/Cargo.lock` changes, nothing new is in the binary: close it on the Core supply
     chain CI and push `main` only.
   - Otherwise the pin bump rides this run's single push and closes on its TestFlight build like
     any other task.

Worked example: web did exactly this for AWTD-1673 (core PR #55) and AWTD-1676 (core PR #56).
AITD-676 then took core `6b660db` here and deleted `ProjectBoardRows.swift`.

## The loop's own worktree (ADEV-681)

The scheduled loop runs in its own worktree, `../astrid-ios-loop` (`FIXALL_LOOP_TREE`; empty runs it
in place), never in `~/mycode/astrid-ios`. An interactive session that ended on a feature branch
with uncommitted edits once stalled the loop for a night (2026-12-06/07).

- **Its "main" is the branch `fixall-loop`**, exported as `$ASTRID_FIXALL_MAIN_BRANCH`. Git checks
  a branch out in one tree only, and the interactive checkout usually holds `main`. So in the loop
  tree, branch from `$ASTRID_FIXALL_MAIN_BRANCH`, merge task branches into it, and land with
  `npm run land`, which lands that branch through the same PR to `origin/main`. Never
  `git checkout main` there.
- **The tree lock is per tree**, so an interactive session in `~/mycode/astrid-ios` no longer
  blocks the loop. The machine lock and the yield to a live interactive session still apply.
- **The first build in a fresh loop tree is slow**, and it can hit the SwiftPM artifact lock that
  fresh worktrees hit. A retry clears it.

## Pushing, at the end of the run

Work lands on `main` (`$ASTRID_FIXALL_MAIN_BRANCH` in the loop's worktree; that is where the
per-task branches merge), then both dev branches
fast-forward to it. Push all three so they cannot drift — the `Core/` tree is shared — and
expect one build to carry several tasks. That is the trade for not burning the allotment: a
build no longer maps to a single change, so the completion reports have to carry the detail.

```bash
npm run land            # PR -> required checks -> merge commit -> iosdev + macdev, one RESULT: line
```

- **`main` takes no direct push** since 2026-11-27 (ruleset `socket_gate`: the required check
  `socket / socket-package-gate` runs on pull requests only, so `git push origin main` is GH013).
  `scripts/land-main.sh` does the PR for you and waits only for the required checks. It merges
  with a merge commit, so the sha in an `**Awaiting build:**` line stays an ancestor of the build.
  `npm run land -- --no-build` lands main without a TestFlight build (docs, scripts, a
  lockfile-only core bump).

- Xcode Cloud picks the push up by webhook, which has lagged 0 to ~36 minutes. That is normal —
  do not retrigger on a hunch. A manual `POST /v1/ciBuildRuns` **must** carry
  `relationships.sourceBranchOrTag` (an `scmGitReferences` id) or it defaults to `main` and 409s.
- **If runs are created and cancelled with `startedDate: null`, the allotment is gone.** Say so
  and stop; pushing again only makes more cancelled runs.

**Xcode Cloud is not the only way out.** `npm run release:ios:upload` archives locally and
uploads straight to App Store Connect / TestFlight with the ASC key in `.env.local` — see
`.claude/skills/appstore-release/SKILL.md`. Ask before an `:upload`.

## Reporting: the board, not the terminal

Two channels, and neither of them is chat.

1. **Per task — a completion comment**, as the canonical loop already requires. One build
   carries several tasks, so the comment is the only place the detail for *this* task exists.
2. **Per run — one message in the iOS list chat**, posted after the push:

   ```bash
   cd ../astrid-web && npx tsx scripts/post-list-message.ts \
     aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36 "<summary>"
   ```

   What was done, what was skipped and why, and that a build is on the way. If the queue was
   empty but `held.scheduled` is not, say when the next task comes due — a quiet run and a
   finished one are different things.

Then **one `RESULT:` line** in the terminal and nothing else. `RESULT: OK — <n> tasks`,
`RESULT: SKIPPED — <why>`, `RESULT: FAILED — <why>`.

- **Post only when something happened.** A run that worked no tasks writes no message. At two
  ticks an hour, announcing every quiet one would bury the messages worth reading.
- **Write for the phone.** Block markdown renders — `##` headings, `-` bullets and fenced code
  blocks all draw, since AITD-416 routed the iOS chat bubble and the task-comment bubble
  through the shared block renderer (merged 2026-09-19, confirmed installed 2026-09-20). Write
  normal markdown; the old advice to flatten everything into `**bold**` labels and `•` bullets
  was a workaround for a renderer that no longer has that limit. Two neighbouring rules are
  unchanged, because neither was ever about rendering: image syntax — an exclamation mark, the
  task title in square brackets, the task id in parentheses — still renders as a tappable link
  to that task, which is how to name a task by title and still give Jon a way through to it;
  and no `@`-mentions — a mention is the only thing that fires a push notification, and a
  scheduled run must not notify at an arbitrary hour.
- **This holds interactively too** (Jon, 2026-09-15). The chat wrap-up is gone from every
  `/fixall` run, watched or not: the board is where he looks, and a summary that only exists in
  a terminal is gone as soon as the window is.

## "Status?" is one command

```bash
npm run fixall:status
```

Read-only, no session needed. It prints who holds the tree and what is unpushed, what the queue
holds, each Doing task and whether a VALID build carries it yet, the latest Xcode Cloud runs, how
far the astrid-web tooling checkout is behind `origin/main`, and the loop's last results. Answer
a status question from it; do not rebuild it from five calls.

## Interactive mode (`/fixstuff`, "let's fix stuff")

Same tools, same rules, same per-task loop, same end-of-run push. The only differences:

1. **Ask which task(s) to work on** after pulling the queue, instead of taking them in order.
   To show the whole board rather than the queue (Jon asks "what's on the list"), use
   `get_tasks { listId: "aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36" }` and filter on `completed`.
2. **No working-tree lock** is needed; an interactive session is not one of several.
3. Run `npm run predeploy` **after** implementation, not before.
4. **One interactive `/fixall` per session.** Start a fresh session for the next one rather
   than re-running it in a long conversation. A session that ran for days (2026-12-01 to 12-06)
   was compacted many times, carried stale context into later runs, and, idle between runs,
   held the tree lock the scheduled loop needed. If a scheduled run holds this tree, work in
   your own worktree (`git worktree add ../astrid-ios-worktrees/<slug> origin/main`) and take
   the lock there.

Everything else, including re-checking the queue after every task, pushing without asking when
the run is done, and posting the run summary to the list chat rather than saying it here, is
exactly as above.

See [ASTRID.md](../../ASTRID.md) for architecture and the full coding workflow.
