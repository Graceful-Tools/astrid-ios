#!/usr/bin/env node
// fixall-permission-hook.mjs: Claude Code's PermissionRequest hook for the scheduled loop
// (ADEV-249). A request the allowlist does not cover is asked on the run's claimed task as a
// decision, and this waits briefly for the answer (default 2 minutes) instead of refusing outright.
// scripts/fixall-loop.sh installs it for its own `claude -p` run only; interactive sessions
// keep their normal prompts. The rules are in lib/permission-decision.mjs.
//
// Reads the hook's JSON on stdin and prints the decision JSON. Every failure denies, saying why:
// a broken hook must never turn into an allow.
//
// Env: ASTRID_FIXALL_CLAIMS_FILE (set by the loop), ASTRID_WEB_DIR (astrid-web, for the OAuth
// pair in .env.local or the Keychain; lib/astrid-oauth-credentials.mjs), FIXALL_APPROVAL_WAIT_SECONDS (120), FIXALL_APPROVAL_POLL_SECONDS (15),
// FIXALL_APPROVALS_USED (file of used Allow-once answers), FIXALL_APPROVALS_HINTED (file of
// requests already sent back once with their plain form; default: beside the claims file, so it
// lasts one run), FIXALL_APPROVALS_AUTO (log of requests allowed without asking because they only
// read), ASTRID_API (https://www.astrid.cc).

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { astridOAuthCredentials } from './lib/astrid-oauth-credentials.mjs';
import {
  AGENT_ID, approversOf, waitingHandBack, resumeAfterWait, decisionComment, hookOutput, nextStep, plainForm, requestSignature, safeToAllow, taskFromClaims, worktreeTaskKey,
  timeoutMessage, givesBackAfterWait, APPROVAL_WAIT_DEFAULT_SECONDS,
} from './lib/permission-decision.mjs';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const WEB = process.env.ASTRID_WEB_DIR || process.env.ASTRID_WEB || path.join(REPO, '..', 'astrid-web');
const API = process.env.ASTRID_API || 'https://www.astrid.cc';
const WAIT = Number(process.env.FIXALL_APPROVAL_WAIT_SECONDS || APPROVAL_WAIT_DEFAULT_SECONDS);
const POLL = Number(process.env.FIXALL_APPROVAL_POLL_SECONDS || 15);
const USED = process.env.FIXALL_APPROVALS_USED
  || path.join(os.homedir(), 'Library', 'Application Support', 'Astrid', 'fixall-approvals-used');
const waitMinutes = Math.round(WAIT / 60);

const answer = (behavior, message) => {
  process.stdout.write(JSON.stringify(hookOutput(behavior, message)) + '\n');
  process.exit(0);
};
const refuse = why => answer('deny', `${why} The request was not run.`);
const log = m => process.stderr.write(`fixall-permission: ${m}\n`);

let request;
try {
  request = JSON.parse(fs.readFileSync(0, 'utf8'));
} catch (e) {
  refuse(`The permission hook could not read its input (${e.message}).`);
}
log(`${request.tool_name} ${requestSignature(request)} ${JSON.stringify(request.tool_input ?? {}).slice(0, 200)}`);

// A request that only reads is allowed here, without asking anyone (Jon, 2026-12-06: "give
// claude [the] capability to approve more that are safe"). Each one is logged for review.
const safe = safeToAllow(request);
if (safe) {
  log(`allowed without asking (${safe}): ${requestSignature(request)}`);
  try {
    const AUTO = process.env.FIXALL_APPROVALS_AUTO || `${USED}-auto`;
    fs.mkdirSync(path.dirname(AUTO), { recursive: true });
    const what = String(request.tool_input?.command ?? request.tool_input?.file_path ?? request.tool_input?.path ?? '').slice(0, 300);
    fs.appendFileSync(AUTO, `${new Date().toISOString()}\t${request.tool_name}\t${what.replace(/\s+/g, ' ')}\n`);
  } catch { /* the log is a record, not a gate */ }
  answer('allow');
}

// A request with a plain form is sent back with the rewrite, once, before anyone is asked: the
// 20-minute wait is for decisions, not for a command that was allowed under another spelling.
const claimsFile = process.env.ASTRID_FIXALL_CLAIMS_FILE || '';
const HINTED = process.env.FIXALL_APPROVALS_HINTED
  || (claimsFile ? path.join(path.dirname(claimsFile), 'permission-hinted') : `${USED}-hinted`);
const hint = plainForm(request, { parentDir: path.dirname(REPO) });
if (hint) {
  const sig = requestSignature(request);
  const hinted = (() => { try { return fs.readFileSync(HINTED, 'utf8').split('\n'); } catch { return []; } })();
  if (!hinted.includes(sig)) {
    try {
      fs.mkdirSync(path.dirname(HINTED), { recursive: true });
      fs.appendFileSync(HINTED, `${sig}\n`);
      log(`sent back with its plain form: ${sig}`);
      answer('deny', hint);
    } catch (e) {
      log(`could not record the hint (${e.message}); asking instead`);  // never hint twice blind
    }
  }
}

const claims = (() => {
  try { return fs.readFileSync(claimsFile, 'utf8'); } catch { return ''; }
})();
let claimed = taskFromClaims(claims, request);
if (!claimed) {
  refuse('This is outside the allowlist, and no task is claimed yet to ask on. Do without it, or claim a task first.');
}

try {
  // The secret may be in the Keychain instead of .env.local (ADEV-643). Without this the token
  // call went out with no secret, answered HTTP 400, and every ask was refused (2026-12-07).
  const { clientId, clientSecret, missing } = astridOAuthCredentials({ webDir: WEB });
  if (missing) throw new Error(missing);
  const tokenRes = await fetch(`${API}/api/v1/oauth/token`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ grant_type: 'client_credentials', client_id: clientId, client_secret: clientSecret }),
  });
  if (!tokenRes.ok) throw new Error(`OAuth token HTTP ${tokenRes.status}`);
  const { access_token: token } = await tokenRes.json();
  const astrid = async (p, opts = {}) => {
    const r = await fetch(API + p, {
      ...opts,
      headers: { 'X-OAuth-Token': token, 'Content-Type': 'application/json', ...(opts.headers || {}) },
    });
    if (!r.ok) throw new Error(`${opts.method || 'GET'} ${p.split('?')[0]} → HTTP ${r.status}`);
    return r.json();
  };

  // A batch run's request in a task's worktree is asked on that task, when the run claimed it. The
  // claims file holds uuids, the worktree the task's identifier, so look the identifier up.
  const key = worktreeTaskKey(request);
  if (key && claimed.toUpperCase() !== key) {
    try {
      const byKey = await astrid(`/api/v1/tasks/${encodeURIComponent(key)}`);
      const keyed = byKey.task ?? byKey;
      if (keyed?.id && claims.split('\n').some(l => l.trim() === keyed.id)) claimed = keyed.id;
    } catch (e) {
      log(`could not look up ${key} (${e.message}); asking on the latest claim`);
    }
  }
  // The claims file may name the task by identifier; comments are posted by uuid.
  const fetched = await astrid(`/api/v1/tasks/${encodeURIComponent(claimed)}`);
  const task = fetched.task ?? fetched;
  const taskId = task.id;
  // Only the list's owner and admins answer; another member's reply is ignored.
  const approvers = approversOf(task);
  if (approvers.size === 0) throw new Error('no owner or admin on the task\'s lists to answer');
  const comments = async () => (await astrid(`/api/v1/tasks/${taskId}/comments`)).comments ?? [];
  const used = () => {
    try { return new Set(fs.readFileSync(USED, 'utf8').split('\n').filter(Boolean)); } catch { return new Set(); }
  };

  const deadline = Date.now() + WAIT * 1000;
  let step = nextStep(request, await comments(), used(), approvers);
  if (step.step === 'ask') {
    await astrid(`/api/v1/tasks/${taskId}/comments`, {
      method: 'POST',
      body: JSON.stringify({ content: decisionComment(request, waitMinutes), type: 'MARKDOWN', aiAgentId: AGENT_ID }),
    });
    log(`asked on ${claimed}`);
    step = { step: 'wait' };
  }
  // The card says "Waiting on you" only for a task handed to a person (ADEV-729): hand it over
  // for the wait. An answer gives it back to the agent in Doing; no answer leaves it with the person
  // (ADEV-745), where the card's AGENT-HANDBACK line lets their later reply resume it.
  let handedTo = null;
  if (step.step === 'wait') {
    const handBack = waitingHandBack(task);
    if (handBack) {
      try {
        await astrid(`/api/v1/tasks/${taskId}`, { method: 'PUT', body: JSON.stringify(handBack) });
        handedTo = handBack.assigneeId;
        log(`handed ${claimed} to its owner while waiting`);
      } catch (e) { log(`could not hand ${claimed} over for the wait (${e.message})`); }
    }
  }
  const resume = async () => {
    if (!handedTo) return;
    try {
      const now = await astrid(`/api/v1/tasks/${taskId}`);
      const back = resumeAfterWait(now.task ?? now, handedTo);
      if (back) await astrid(`/api/v1/tasks/${taskId}`, { method: 'PUT', body: JSON.stringify(back) });
      log(back ? `gave ${claimed} back to the agent in Doing` : `left ${claimed} where a person moved it`);
    } catch (e) { log(`could not give ${claimed} back after the wait (${e.message})`); }
  };
  while (step.step === 'wait' && Date.now() < deadline) {
    await new Promise(r => setTimeout(r, POLL * 1000));
    step = nextStep(request, await comments(), used(), approvers);
    if (step.step === 'ask') step = { step: 'wait' };  // our question is not visible yet
  }
  // ADEV-745: unanswered, the task stays with its owner ("Waiting on you"); only an answer gives it back.
  if (givesBackAfterWait(step)) await resume();
  if (step.step === 'allow') {
    if (step.consume) {
      fs.mkdirSync(path.dirname(USED), { recursive: true });
      fs.appendFileSync(USED, `${step.consume}\n`);
    }
    log(`allowed on ${claimed}`);
    answer('allow');
  }
  if (step.step === 'deny') answer('deny', step.message);
  answer('deny', timeoutMessage(requestSignature(request), waitMinutes, Boolean(handedTo)));
} catch (e) {
  refuse(`The permission hook could not ask on ${claimed} (${e.message}).`);
}
