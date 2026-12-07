// test-brand-audit-needed.mjs — pins scripts/lib/brand-audit-needed.mjs (ADEV-685).
//
// The partner brand audit took 20.5 of a predeploy's ~25 minutes on 2026-12-07 for a change that
// touched only scripts/, package.json and CLAUDE.md. It is skipped only when every changed path is
// one no brand build reads, never in CI and never on a tree with no diff (the merged main).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { brandAuditNeeded } from './lib/brand-audit-needed.mjs';

const run = (paths, env = {}) => brandAuditNeeded({ paths, env });

test('ADEV-685 a scripts and docs only change skips the audit, and says why', () => {
  const d = run(['scripts/fixall-loop.sh', 'scripts/test-fixall-loop.sh', 'package.json', 'CLAUDE.md', 'docs/X.md', '.claude/commands/fixall.md']);
  assert.equal(d.needed, false);
  assert.match(d.reason, /no brand-affecting change/);
});

test('ADEV-685 a Swift change runs it', () => {
  assert.equal(run(['scripts/fixall-loop.sh', 'Astrid App/Views/Board.swift']).needed, true);
});

test('ADEV-685 anything not known to be safe runs it', () => {
  for (const p of ['Info.plist', 'Astrid Mac/Info.plist', 'Brands/acme/brand.json', 'Astrid App.xcodeproj/project.pbxproj',
    'core/Cargo.toml', 'Packages/AstridCore/Package.swift', 'Shared/Theme.swift', 'Astrid App/Assets.xcassets/x.png', 'package-lock.json']) {
    assert.equal(run([p]).needed, true, p);
  }
});

test('ADEV-685 the brand scripts and what the audit sources run it', () => {
  for (const p of ['scripts/check-brands.sh', 'scripts/apply-brand.sh', 'scripts/make-brand-variant.sh',
    'scripts/lib/brand-audit-snapshot.sh', 'scripts/lib/find-web-repo.sh', 'scripts/lib/ios-destination.sh', 'scripts/predeploy.sh',
    'scripts/lib/brand-audit-needed.mjs']) {
    assert.equal(run([p]).needed, true, p);
  }
});

test('ADEV-685 no diff (the merged main) runs the full audit', () => {
  const d = run([]);
  assert.equal(d.needed, true);
  assert.match(d.reason, /no change against origin\/main/);
});

test('ADEV-685 CI always runs it', () => {
  assert.equal(run(['docs/X.md'], { CI: 'true' }).needed, true);
});

test('ADEV-685 an unknown diff (git failed) runs it', () => {
  assert.equal(brandAuditNeeded({ paths: null, env: {} }).needed, true);
});
