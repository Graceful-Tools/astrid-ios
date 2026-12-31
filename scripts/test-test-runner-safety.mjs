import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  chmodSync,
  copyFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';

function fixture(t) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'aitd-447-test-runner-')));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const scripts = join(root, 'scripts');
  const bin = join(root, 'bin');
  mkdirSync(join(scripts, 'lib'), { recursive: true });
  mkdirSync(join(root, 'Astrid AppUITests'));
  mkdirSync(bin);
  copyFileSync(resolve('scripts/run-tests.sh'), join(scripts, 'run-tests.sh'));
  chmodSync(join(scripts, 'run-tests.sh'), 0o755);
  for (const name of ['ios-destination.sh', 'uitest-session.sh', 'heavy-step.sh']) {
    copyFileSync(resolve('scripts/lib', name), join(scripts, 'lib', name));
  }
  const session = join(root, 'Astrid AppUITests/UITestSession.plist');
  const marker = join(root, 'find-called');
  const teeMarker = join(root, 'tee-target');
  const logDir = join(root, 'logs');
  mkdirSync(logDir);
  writeFileSync(session, 'existing user session\n');
  writeFileSync(join(bin, 'find'), '#!/bin/bash\nprintf called > "$FIND_MARKER"\n');
  writeFileSync(join(bin, 'tee'), '#!/bin/bash\nprintf "%s" "$1" > "$TEE_MARKER"\n/usr/bin/tee "$@"\n');
  writeFileSync(join(bin, 'xcodebuild'), '#!/bin/bash\necho fixture-unit-output\n');
  writeFileSync(join(bin, 'node'), '#!/bin/bash\nexit 0\n');
  writeFileSync(join(scripts, 'xcresult-summary.sh'), '#!/bin/bash\necho "1 passed"\n');
  for (const name of ['find', 'tee', 'xcodebuild', 'node']) chmodSync(join(bin, name), 0o755);
  chmodSync(join(scripts, 'xcresult-summary.sh'), 0o755);
  return { root, bin, session, marker, teeMarker, logDir };
}

function run(f, preserve, unit = false) {
  const env = {
    ...process.env,
    PATH: `${f.bin}:${process.env.PATH}`,
    FIND_MARKER: f.marker,
    TEE_MARKER: f.teeMarker,
    ASTRID_UNIT_TEST_LOG_DIR: f.logDir,
  };
  if (preserve) env.ASTRID_PRESERVE_TEST_RESULTS = '1';
  else delete env.ASTRID_PRESERVE_TEST_RESULTS;
  return spawnSync(join(f.root, 'scripts/run-tests.sh'), unit ? [] : ['--no-unit'], { encoding: 'utf8', env });
}

test('AITD-447: preserving results prevents the runner from pruning existing bundles', t => {
  const f = fixture(t);
  const result = run(f, true);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(existsSync(f.marker), false);
});

test('AITD-447: a non-UI run leaves an existing UI test session alone', t => {
  const f = fixture(t);
  const result = run(f, true);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(readFileSync(f.session, 'utf8'), 'existing user session\n');
});

test('AITD-447: the normal runner still performs its existing results retention', t => {
  const f = fixture(t);
  const result = run(f, false);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(readFileSync(f.marker, 'utf8'), 'called');
});

test('AITD-447: the unit log can be placed in a private run-owned directory', t => {
  const f = fixture(t);
  const result = run(f, true, true);
  assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
  assert.equal(readFileSync(f.teeMarker, 'utf8'), join(f.logDir, 'unit_tests.log'));
});

// 2026-12-06: predeploy failed when the simulator could not clone a device, and passed after
// `xcrun simctl shutdown all`. The runner now does that itself, once, for that failure only.
function flakyXcodebuild(f, firstOutput) {
  const count = join(f.root, 'xcodebuild-count');
  writeFileSync(join(f.bin, 'xcodebuild'), `#!/bin/bash
n=$(cat "${count}" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "${count}"
if [ $n -eq 1 ]; then echo "${firstOutput}"; exit 65; fi
echo fixture-unit-output
`);
  writeFileSync(join(f.bin, 'xcrun'), `#!/bin/bash\necho "$*" >> "${join(f.root, 'xcrun-calls')}"\n`);
  chmodSync(join(f.bin, 'xcodebuild'), 0o755);
  chmodSync(join(f.bin, 'xcrun'), 0o755);
  return () => Number(readFileSync(count, 'utf8'));
}

test('a simulator that fails to clone is shut down and the unit run retried once', t => {
  const f = fixture(t);
  const runs = flakyXcodebuild(f, "Failed to clone device 'iPhone 17' (Clone 1)");
  const result = run(f, true, true);
  assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
  assert.equal(runs(), 2);
  assert.match(readFileSync(join(f.root, 'xcrun-calls'), 'utf8'), /simctl shutdown all/);
});

test('a real test failure is not retried', t => {
  const f = fixture(t);
  const runs = flakyXcodebuild(f, "Test case 'FooTests.testBar()' failed on 'Clone 1 of iPhone 17' (0.1 seconds)");
  const result = run(f, true, true);
  assert.notEqual(result.status, 0);
  assert.equal(runs(), 1);
});

// ADEV-1577: the UI job was cut off during the monkey, before the suite's failures were written,
// so the board heard "no test failure recorded" nine main runs in a row.
function uiFixture(t) {
  const f = fixture(t);
  const lib = join(f.root, 'scripts/lib');
  writeFileSync(join(lib, 'uitest-session.sh'), 'cleanup_uitest_session() { :; }\nwrite_uitest_session() { :; }\n');
  writeFileSync(join(lib, 'sim-keyboard.sh'), 'ensure_software_keyboard() { :; }\nsim_udid_for_destination() { :; }\n');
  const calls = join(f.root, 'calls');
  const failures = join(f.root, 'test-results/ui-failures.txt');
  // The monkey notes whether the suite's failures were already on disk when it began.
  writeFileSync(join(f.bin, 'xcodebuild'), `#!/bin/bash
echo "$*" >> "${calls}"
case "$*" in
  *"-only-testing:Astrid AppUITests/MonkeyUITests"*)
    [ -s "${failures}" ] && echo "monkey: failures written" >> "${calls}"
    exit "\${MONKEY_RC:-0}" ;;
esac
exit "\${SUITE_RC:-0}"
`);
  writeFileSync(join(f.root, 'scripts/xcresult-summary.sh'),
    '#!/bin/bash\nif [ "$1" = failures ]; then echo "FooUITests/testBar() — why"; else echo "1 passed"; fi\n');
  const go = (args, codes = {}) => spawnSync(join(f.root, 'scripts/run-tests.sh'), ['--no-unit', ...args], {
    encoding: 'utf8',
    env: { ...process.env, PATH: `${f.bin}:${process.env.PATH}`, FIND_MARKER: f.marker, TEE_MARKER: f.teeMarker,
      ASTRID_PRESERVE_TEST_RESULTS: '1', ...codes },
  });
  return { go, failures, calls: () => readFileSync(calls, 'utf8') };
}

test('ADEV-1577: the suite says what failed before the monkey starts', t => {
  const ui = uiFixture(t);
  const result = ui.go(['--ui'], { SUITE_RC: '65' });
  assert.equal(result.status, 1, `${result.stdout}\n${result.stderr}`);
  assert.match(ui.calls(), /monkey: failures written/);
  assert.match(readFileSync(ui.failures, 'utf8'), /FooUITests\/testBar\(\) — why/);
});

test('ADEV-1577: --no-monkey runs the suite alone, without the measuring tools', t => {
  const ui = uiFixture(t);
  assert.equal(ui.go(['--ui', '--no-monkey']).status, 0);
  const calls = ui.calls().trim().split('\n');
  assert.equal(calls.length, 1);
  assert.match(calls[0], /-skip-testing:Astrid AppUITests\/MonkeyUITests/);
  assert.match(calls[0], /-skip-testing:Astrid AppUITests\/UIKitMotionMeasurementUITests/);
});

test('ADEV-1577: --monkey runs the monkey alone and reports its result', t => {
  const ui = uiFixture(t);
  assert.equal(ui.go(['--monkey']).status, 0);
  assert.equal(ui.go(['--monkey'], { MONKEY_RC: '65' }).status, 1);
  assert.doesNotMatch(ui.calls(), /-skip-testing/);
  assert.equal(existsSync(ui.failures), false);
});

test('ADEV-1577: a monkey that fails after the suite does not fail the run', t => {
  assert.equal(uiFixture(t).go(['--ui'], { MONKEY_RC: '65' }).status, 0);
});

test('ADEV-1577: in CI the monkey is its own step, with its own limit, and gates nothing', () => {
  const workflow = readFileSync(resolve('.github/workflows/ios-tests.yml'), 'utf8');
  const step = name => workflow.split(/\n(?=      - name: )/).find(part => part.includes(`- name: ${name}\n`)) ?? '';
  assert.match(step('Run UI tests'), /--no-monkey/);
  const monkey = step('Run the monkey');
  assert.match(monkey, /--monkey/);
  assert.match(monkey, /continue-on-error: true/);
  assert.match(monkey, /timeout-minutes: \d+/);
  assert.ok(workflow.indexOf('- name: Tell the board the UI job is red') < workflow.indexOf('- name: Run the monkey'));
});
