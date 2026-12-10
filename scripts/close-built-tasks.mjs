// close-built-tasks.mjs — complete the /fixall tasks whose TestFlight build is ready.
//
// A task stays in Doing until a VALID build carries its fix (Jon, 2026-09-21). Closing it used
// to be a step inside a session, and scripts/fixall-loop.sh only starts a session when the queue
// has work, so on a quiet board nothing came back to close them and Doing filled up (Jon,
// 2026-09-27). The loop now runs this on every tick — no session, no tokens.
//
// What it closes: Doing tasks on the iOS board assigned to claude whose newest
// `**Awaiting build:** \`<sha>\`` comment, from any author, (see .claude/commands/fixall.md) names a commit that a
// VALID TestFlight build contains. Everything else it leaves alone and says why in one line.
// The rules live in lib/built-task-closer.mjs and are pinned by test-close-built-tasks.mjs.
//
// Usage: node scripts/close-built-tasks.mjs [--dry-run]
// Needs ASTRID_OAUTH_CLIENT_ID / _SECRET in astrid-web/.env.local, or the secret in the Keychain
// item astrid-oauth-client-secret (ASTRID_WEB overrides the path; lib/astrid-oauth-credentials.mjs),
// and the ASC key in this repo's .env.local or ASC_ENV_FILE. Exit 0 unless something could not be asked.
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { ascRequest, pick } from './lib/asc-jwt.mjs';
import { astridOAuthCredentials } from './lib/astrid-oauth-credentials.mjs';
import {
  AWAITING_BUILD, agentMayComplete, alreadyLive, awaitingSha, buildCarrying, buildWatch, closeRequests, testingRequests, watchComment, watchSaid,
} from './lib/built-task-closer.mjs';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const WEB = process.env.ASTRID_WEB || path.join(REPO, '..', 'astrid-web');
const API = 'https://www.astrid.cc';
const IOS_LIST_ID = 'aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36';
const AGENT_ID = 'ai-agent-claude';
const DRY = process.argv.includes('--dry-run');

const fail = m => { console.log(`close-built: could not check — ${m}`); process.exit(1); };

// ── Astrid (OAuth client credentials, the same pair the astrid-web scripts use) ──────────────
// The secret may be in the Keychain instead of .env.local (ADEV-643).
const { clientId, clientSecret, missing } = astridOAuthCredentials({ webDir: WEB });
if (missing) fail(missing);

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
  const text = await r.text(); // a DELETE answers 204 with no body
  return text ? JSON.parse(text) : {};
};
const send = async requests => { for (const { path: route, method, body } of requests) await astrid(route, { method, body }); };

// Doing (landed work moves on to Testing) and Testing (its build is reported there, ADEV-781).
const lane = async role => (await astrid(`/api/v1/tasks?listId=${IOS_LIST_ID}&statusRole=${role}` +
  `&assigneeId=${AGENT_ID}&completed=false&limit=100`).catch(e => fail(e.message))).tasks ?? [];
const doing = [...await lane('doing'), ...await lane('testing')];
if (doing.length === 0) { console.log('close-built: nothing in Doing or Testing'); process.exit(0); }

// ── Which fix each task is waiting on ─────────────────────────────────────────────────────────
const waiting = [];
for (const t of doing) {
  const name = t.identifier || t.id.slice(0, 8);
  const { comments = [] } = await astrid(`/api/v1/tasks/${t.id}/comments`).catch(e => fail(e.message));
  const sha = awaitingSha(comments);
  if (!sha) { console.log(`close-built: ${name} — no live Awaiting build marker (none, reopened, or a person spoke after it), left for a session`); continue; }
  const markedAt = Math.max(0, ...comments
    .filter(c => (c.content ?? '').match(AWAITING_BUILD)?.[1]?.toLowerCase() === sha)
    .map(c => Date.parse(c.createdAt) || 0));
  waiting.push({ task: t, name, sha, comments, markedAt });
}
if (waiting.length === 0) process.exit(0);

// ── Which builds are VALID, and what each was built from ──────────────────────────────────────
// A build number IS its Xcode Cloud run number, and only the run knows the sha (see
// asc-appstore.mjs `runs`). A locally uploaded build has no run and so never matches here —
// that is a wait, not a wrong answer.
const asc = async p => {
  const { status, body } = await ascRequest(p).catch(e => fail(e.message));
  if (status >= 300) fail(`ASC ${status} on ${p.split('?')[0]}`);
  return body;
};
const APP = pick('APPLE_APP_STORE_APP_ID') || fail('APPLE_APP_STORE_APP_ID missing from .env.local');
const runSha = {};
const products = (await asc('/v1/ciProducts?limit=10')).data ?? [];
for (const prod of products) {
  const runs = await asc(`/v1/ciProducts/${prod.id}/buildRuns?limit=40&sort=-number`);
  for (const r of runs.data ?? []) {
    const a = r.attributes ?? {};
    if (a.number && a.sourceCommit?.commitSha) runSha[String(a.number)] = a.sourceCommit.commitSha;
  }
}
// The Internal (TestFlight) workflows and their recent runs, for the build watch.
const DEV_BRANCH = { 'iOS Internal testers': 'iosdev', 'Mac app internal testers': 'macdev' };
const internal = [];
const internalRuns = [];
for (const prod of products) {
  for (const w of (await asc(`/v1/ciProducts/${prod.id}/workflows?limit=25`)).data ?? []) {
    const name = w.attributes?.name;
    if (!DEV_BRANCH[name] || w.attributes?.isEnabled === false) continue;
    internal.push({ name, id: w.id, product: prod.id });
    for (const r of (await asc(`/v1/ciWorkflows/${w.id}/buildRuns?limit=15&sort=-number`)).data ?? []) {
      const a = r.attributes ?? {};
      internalRuns.push({ workflow: name, number: a.number, sha: a.sourceCommit?.commitSha,
        progress: a.executionProgress, completion: a.completionStatus });
    }
  }
}
const res = await asc(`/v1/builds?filter[app]=${APP}&sort=-version&limit=80&include=preReleaseVersion`);
const platformOf = Object.fromEntries((res.included ?? []).map(i => [i.id, i.attributes?.platform]));
const builds = (res.data ?? []).map(b => ({
  number: b.attributes.version,
  state: b.attributes.processingState,
  platform: platformOf[b.relationships?.preReleaseVersion?.data?.id],
  sha: runSha[b.attributes.version],
}));

// ── Git: fetch once, then ask ancestry locally ────────────────────────────────────────────────
// core.fsmonitor off: a wedged fsmonitor daemon hung plain `git status` here on 2026-09-27, and
// an unattended tick must not hang on it.
const git = (...args) => execFileSync('git', ['-c', 'core.fsmonitor=false', ...args],
  { cwd: REPO, stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
try { git('fetch', '-q', 'origin'); } catch { /* offline: ancestry of what we already have */ }
const known = sha => { try { git('cat-file', '-e', `${sha}^{commit}`); return true; } catch { return false; } };
const contains = (fix, run) => {
  if (!known(run)) return false;
  try { git('merge-base', '--is-ancestor', fix, run); return true; } catch { return false; }
};

const devHead = branch => { try { return git('rev-parse', `origin/${branch}`); } catch { return null; } };
const onDev = sha => ['iosdev', 'macdev'].some(b => { const h = devHead(b); return h && contains(sha, h); });

// Starts one Internal workflow on its dev branch (POST /v1/ciBuildRuns). Once per tick per workflow.
const started = new Map();
const startWorkflow = async wf => {
  if (started.has(wf.name)) return started.get(wf.name);
  const go = (async () => {
    const repos = (await asc(`/v1/ciProducts/${wf.product}/primaryRepositories`)).data ?? [];
    let ref;
    for (const repo of repos) {
      const refs = (await asc(`/v1/scmRepositories/${repo.id}/gitReferences?limit=200`)).data ?? [];
      ref = refs.find(r => r.attributes?.canonicalName === `refs/heads/${DEV_BRANCH[wf.name]}`);
      if (ref) break;
    }
    if (!ref) throw new Error(`no ${DEV_BRANCH[wf.name]} branch in Xcode Cloud`);
    const { status, body } = await ascRequest('/v1/ciBuildRuns', {
      method: 'POST',
      body: JSON.stringify({ data: { type: 'ciBuildRuns', relationships: {
        workflow: { data: { type: 'ciWorkflows', id: wf.id } },
        sourceBranchOrTag: { data: { type: 'scmGitReferences', id: ref.id } },
      } } }),
    });
    if (status >= 300) throw new Error(`ASC ${status} starting ${wf.name}: ${JSON.stringify(body?.errors?.[0]?.detail ?? '')}`);
    return body?.data?.attributes?.number;
  })();
  started.set(wf.name, go);
  return go;
};
const comment = (taskId, content) => astrid(`/api/v1/tasks/${taskId}/comments`, {
  // As the agent: a comment from the OAuth pair otherwise reads as Jon, and would count as a
  // person speaking after the marker (ADEV-360) and hold the close for good.
  method: 'POST', body: JSON.stringify({ content, type: 'MARKDOWN', aiAgentId: AGENT_ID }),
});

// What the build watch does for a fix no VALID build carries yet. Never fails the tick.
const watchFix = async ({ task, name, sha, comments, markedAt }) => {
  const verdict = buildWatch({ sha, markerAt: markedAt, now: Date.now(), runs: internalRuns, contains,
    onDevBranch: onDev(sha), said: watchSaid(comments, sha), internal: internal.map(w => w.name) });
  if (verdict.action === 'wait') return 'waiting';
  if (DRY) return `would ${verdict.action === 'say' ? `say ${verdict.kind}` : `start ${verdict.workflows.join(', ')}`}`;
  try {
    if (verdict.action === 'trigger') {
      const numbers = [];
      for (const wf of internal.filter(w => verdict.workflows.includes(w.name))) numbers.push(`${wf.name} ${await startWorkflow(wf)}`);
      await comment(task.id, watchComment({ sha, kind: 'triggered', workflows: numbers }));
      return `started ${numbers.join(', ')}`;
    }
    await comment(task.id, watchComment({ sha, kind: verdict.kind, runs: verdict.runs }));
    return `said ${verdict.kind}`;
  } catch (e) {
    return `build watch failed: ${e.message}`;
  }
};

// On main means landed: the task moves to Testing and what it blocks wakes (ADEV-781).
const mainHead = (() => { try { return git('rev-parse', 'origin/main'); } catch { return null; } })();
const onMain = sha => Boolean(mainHead) && contains(sha, mainHead);

let closed = 0;
for (const entry of waiting) {
  const { task, name, sha, comments } = entry;
  if (!known(sha)) { console.log(`close-built: ${name} — ${sha} is not a commit here, left alone`); continue; }
  const mayComplete = agentMayComplete(task);
  let stage = String(task.statusRole ?? '').toLowerCase();
  if (stage === 'doing' && !mayComplete && onMain(sha)) {
    if (DRY) {
      console.log(`close-built: ${name} — would move to Testing (${sha.slice(0, 7)} is on main)`);
    } else {
      try {
        const detail = await astrid(`/api/v1/tasks/${task.id}`);
        await send(testingRequests({ task: { id: task.id, blocks: (detail.task ?? detail).blocks }, agentId: AGENT_ID }));
        console.log(`close-built: ${name} — moved to Testing (${sha.slice(0, 7)} is on main)`);
        stage = 'testing';
      } catch (e) {
        console.log(`close-built: ${name} — could not move to Testing: ${e.message}`);
      }
    }
  }
  const ios = buildCarrying(sha, builds.filter(b => b.platform === 'IOS'), contains);
  const mac = buildCarrying(sha, builds.filter(b => b.platform === 'MAC_OS'), contains);
  if (!ios && !mac) {
    console.log(`close-built: ${name} — no VALID build carries ${sha.slice(0, 7)} yet (${await watchFix(entry)})`);
    continue;
  }
  const label = [ios && `iOS ${ios.number}`, mac && `Mac ${mac.number}`].filter(Boolean).join(', ');
  if (!mayComplete && alreadyLive(comments, sha)) { console.log(`close-built: ${name} — ${label} already reported, stays in ${stage}`); continue; }
  if (DRY) { console.log(`close-built: ${name} — would ${mayComplete ? 'close' : 'report'} (${label})`); continue; }
  try {
    await send(closeRequests({ taskId: task.id, sha, ios, mac, agentId: AGENT_ID, complete: mayComplete }));
    console.log(`close-built: ${name} — ${mayComplete ? 'closed' : 'reported, stays in Testing'} (${label})`);
    closed++;
  } catch (e) {
    console.log(`close-built: ${name} — could not ${mayComplete ? 'close' : 'report'}: ${e.message}`);
  }
}
console.log(`close-built: ${closed} closed, ${doing.length - closed} still in Doing`);
