// brand-audit-needed.mjs — does this change need the partner brand audit? (ADEV-685)
//
// The audit (check-brands.sh: four partner brands, iOS and Mac) took 20.5 of a ~25-minute
// predeploy on 2026-12-07 for a change that touched only scripts/, package.json and CLAUDE.md.
// It is skipped only when EVERY changed path is one no brand build reads. An allowlist, not a
// denylist: a path nobody thought about runs the audit. Never skipped in CI, on a tree with no
// diff against origin/main (the merged main is always audited in full), or when git can't say.
//
// CLI: node scripts/lib/brand-audit-needed.mjs  → prints one line; exit 0 = run it, 3 = skip.
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// Paths no brand build reads.
const SAFE = [
  /^docs\//,
  /\.md$/,
  /^\.claude\//,
  /^\.github\//,
  /^package\.json$/,
  /^scripts\//,
];
// Inside scripts/, what the audit runs or sources, and the gate itself.
const UNSAFE_SCRIPTS = [
  /brand/i,
  /^scripts\/lib\/find-web-repo\.sh$/,
  /^scripts\/lib\/ios-destination\.sh$/,
  /^scripts\/predeploy\.sh$/,
];

const safe = p => SAFE.some(r => r.test(p)) && !UNSAFE_SCRIPTS.some(r => r.test(p));

/**
 * @param {{ paths: string[] | null, env?: Record<string, string|undefined> }} o
 * @returns {{ needed: boolean, reason: string }}
 */
export function brandAuditNeeded({ paths, env = {} }) {
  if (env.CI) return { needed: true, reason: 'CI runs the full audit' };
  if (!paths) return { needed: true, reason: 'could not list the change, so it runs' };
  if (paths.length === 0) return { needed: true, reason: 'no change against origin/main, so the merged tree gets the full audit' };
  const first = paths.find(p => !safe(p));
  if (first) return { needed: true, reason: `${first} can affect a brand` };
  return { needed: false, reason: `skipped — no brand-affecting change (${paths.length} file(s): scripts, docs, config)` };
}

/** Everything that differs from origin/main: commits since the merge base, plus uncommitted and untracked files. */
export function changedPaths(git = args => execFileSync('git', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })) {
  try {
    const base = git(['merge-base', 'origin/main', 'HEAD']).trim();
    const lines = [
      git(['diff', '--name-only', base]),
      git(['ls-files', '--others', '--exclude-standard']),
    ].join('\n').split('\n').map(s => s.trim()).filter(Boolean);
    return [...new Set(lines)];
  } catch {
    return null;
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const d = brandAuditNeeded({ paths: changedPaths(), env: process.env });
  console.log(d.reason);
  process.exit(d.needed ? 0 : 3);
}
