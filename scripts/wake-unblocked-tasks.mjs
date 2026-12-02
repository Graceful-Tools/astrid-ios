// wake-unblocked-tasks.mjs — move Waiting tasks back to Ready once everything they wait on is done.
//
// The server should do this itself (when the last blocker completes, and in a scheduled settle
// job), but a task was found still in Waiting after its blockers were all done (Jon, 2026-12-02),
// and the settle job ships as a dry run. So the loop runs this on every tick, like
// close-built-tasks.mjs: no session, no tokens, never the working tree. The rules live in
// lib/unblocked-waker.mjs and are pinned by test-wake-unblocked-tasks.mjs.
//
// Boards: the iOS board and the Web board /fixall spills onto (WAKE_LIST_IDS overrides, comma
// separated). The move is a plain status write through the v1 API, so the server's own Waiting
// rules decide the assignee (a task that kept one keeps it; one that was cleared goes back to
// whoever handed it off).
//
// Usage: node scripts/wake-unblocked-tasks.mjs [--dry-run]
// Needs ASTRID_OAUTH_CLIENT_ID / _SECRET in astrid-web/.env.local (ASTRID_WEB overrides the
// path). Exit 0 unless something could not be asked.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { wakeDecision, wakeComment } from './lib/unblocked-waker.mjs';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const WEB = process.env.ASTRID_WEB || process.env.ASTRID_WEB_DIR || path.join(REPO, '..', 'astrid-web');
const API = 'https://www.astrid.cc';
const LISTS = (process.env.WAKE_LIST_IDS || 'aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36,a623f322-4c3c-49b5-8a94-d2d9f00c82ba')
  .split(',').map(s => s.trim()).filter(Boolean);
const DRY = process.argv.includes('--dry-run');

const fail = m => { console.log(`wake-unblocked: could not check — ${m}`); process.exit(1); };

const webEnv = (() => { try { return fs.readFileSync(path.join(WEB, '.env.local'), 'utf8'); } catch { return ''; } })();
const webVar = k => (webEnv.match(new RegExp('^' + k + '=(.*)$', 'm')) || [])[1]?.replace(/^["']|["']$/g, '');
const clientId = webVar('ASTRID_OAUTH_CLIENT_ID');
const clientSecret = webVar('ASTRID_OAUTH_CLIENT_SECRET');
if (!clientId || !clientSecret) fail(`no ASTRID_OAUTH_CLIENT_ID/_SECRET in ${WEB}/.env.local`);

const tokenRes = await fetch(`${API}/api/v1/oauth/token`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ grant_type: 'client_credentials', client_id: clientId, client_secret: clientSecret }),
}).catch(e => fail(e.message));
if (!tokenRes.ok) fail(`OAuth token HTTP ${tokenRes.status}`);
const { access_token: token } = await tokenRes.json();

const astrid = async (p, opts = {}) => {
  const r = await fetch(API + p, {
    ...opts,
    headers: { 'X-OAuth-Token': token, 'Content-Type': 'application/json', ...(opts.headers || {}) },
  });
  if (!r.ok) throw new Error(`${opts.method || 'GET'} ${p.split('?')[0]} → HTTP ${r.status}`);
  return r.json();
};

const seen = new Set();
let waiting = 0;
let woken = 0;
let failed = 0;
for (const listId of LISTS) {
  const { tasks = [] } = await astrid(`/api/v1/tasks?listId=${listId}&statusRole=waiting&completed=false&limit=500`)
    .catch(e => fail(e.message));
  for (const task of tasks) {
    if (seen.has(task.id) || task.completed || task.statusRole !== 'waiting') continue;
    seen.add(task.id);
    waiting++;
    const name = task.identifier || task.id.slice(0, 8);
    try {
      const { blockedBy: blockers = [] } = await astrid(`/api/v1/tasks/${task.id}/blockers`);
      const { comments = [] } = await astrid(`/api/v1/tasks/${task.id}/comments`);
      const decision = wakeDecision({ task, blockers, comments });
      if (!decision.wake) continue;
      if (DRY) { console.log(`wake-unblocked: ${name} — would wake: ${decision.reason}`); woken++; continue; }
      await astrid(`/api/v1/tasks/${task.id}`, { method: 'PUT', body: JSON.stringify({ statusRole: 'ready' }) });
      await astrid(`/api/v1/tasks/${task.id}/comments`, {
        method: 'POST', body: JSON.stringify({ content: wakeComment(decision.reason), type: 'MARKDOWN' }),
      }).catch(e => console.log(`wake-unblocked: ${name} — woke, but the comment failed: ${e.message}`));
      console.log(`wake-unblocked: ${name} — back to Ready: ${decision.reason}`);
      woken++;
    } catch (e) {
      console.log(`wake-unblocked: ${name} — could not wake: ${e.message}`);
      failed++;
    }
  }
}
console.log(`wake-unblocked: ${woken} ${DRY ? 'would wake' : 'woken'}, ${waiting - woken - failed} still waiting${failed ? `, ${failed} failed` : ''}`);
process.exit(failed ? 1 : 0);
