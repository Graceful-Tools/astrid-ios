// test-heavy-step.mjs — heavy steps take turns on this Mac (ADEV-1142). Real processes, a private
// ticket folder and a fake xcrun; nothing here builds or boots anything.
import assert from 'node:assert/strict'
import { execFileSync, spawn, spawnSync } from 'node:child_process'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { test } from 'node:test'

const STEP = resolve('scripts/heavy-step.mjs')
const sleep = ms => new Promise(done => setTimeout(done, ms))

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'adev-1142-'))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  const booted = join(root, 'booted')   // one udid per line
  const xcrun = join(root, 'xcrun')
  writeFileSync(booted, '')
  writeFileSync(xcrun, `#!/bin/bash
if [ "$2" = shutdown ]; then grep -vx "$3" "${booted}" > "${booted}.new"; mv "${booted}.new" "${booted}"; exit 0; fi
printf '{"devices":{"iOS":['
sep=
while read -r id; do printf '%s{"udid":"%s","name":"%s","state":"Booted"}' "$sep" "$id" "$id"; sep=,; done < "${booted}"
printf ']}}'
`)
  chmodSync(xcrun, 0o755)
  const env = { ...process.env, ASTRID_HEAVY_STEP_DIR: join(root, 'turns'), ASTRID_HEAVY_STEP_POLL_SECONDS: '0.05', XCRUN: xcrun }
  delete env.ASTRID_HEAVY_STEP
  delete env.GITHUB_ACTIONS   // in real CI these tests must not touch that job's own processes
  const start = (label, script, more = {}) => {
    const child = spawn('node', [STEP, 'run', label, '--', 'bash', '-c', script], { env: { ...env, ...more }, stdio: ['ignore', 'pipe', 'pipe'] })
    child.err = ''
    child.stderr.on('data', data => { child.err += data })
    child.done = new Promise(done => child.on('close', code => done(code)))
    return child
  }
  const until = async (what, check) => {
    for (let i = 0; i < 400; i++) { if (check()) return; await sleep(50) }
    assert.fail(`never happened: ${what}`)
  }
  const list = () => readFileSync(booted, 'utf8').split('\n').filter(Boolean)
  return { root, env, booted, start, until, list }
}

test('ADEV-1142: steps started together run one at a time, and each keeps its exit code', async t => {
  const f = fixture(t)
  const log = join(f.root, 'log')
  const steps = [0, 3, 0, 7, 0].map((code, i) =>
    ({ code, child: f.start(`step ${i}`, `echo in >> "${log}"; sleep 0.2; echo out >> "${log}"; exit ${code}`) }))
  for (const { code, child } of steps) assert.equal(await child.done, code, child.err)
  assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), Array(5).fill(['in', 'out']).flat())
  assert.deepEqual(readdirSync(join(f.root, 'turns')), [])
})

test('ADEV-1142: a waiting step says who it waits for, and a killed holder gives the turn up', async t => {
  const f = fixture(t)
  const holder = f.start('parity check', `echo SIM-LEFT >> "${f.booted}"; touch "${f.root}/holding"; exec sleep 3`)
  await f.until('the holder runs', () => existsSync(join(f.root, 'holding')))
  const waiter = f.start('CI unit-tests', 'exit 0')
  await f.until('the waiter names the holder', () => /"CI unit-tests" is waiting for .*parity check/.test(waiter.err))
  holder.kill('SIGKILL')
  assert.equal(await waiter.done, 0, waiter.err)
  assert.deepEqual(f.list(), [], 'the next step shuts down what the killed one booted')
})

test('ADEV-1142: a turn shuts down the simulators booted during it and no others', async t => {
  const f = fixture(t)
  writeFileSync(f.booted, 'MINE\n')
  assert.equal(await f.start('ui tests', `echo STARTED >> "${f.booted}"`).done, 0)
  assert.deepEqual(f.list(), ['MINE'])
})

test('ADEV-1142: a step inside a turn does not queue behind it', async t => {
  const f = fixture(t)
  const child = f.start('predeploy', `node "${STEP}" held && node "${STEP}" run "unit tests" -- bash -c 'exit 5'`)
  assert.equal(await child.done, 5, child.err)
  assert.equal(spawnSync('node', [STEP, 'held'], { env: f.env }).status, 1, 'and outside one it is not held')
})

test('ADEV-1142: a script using the shell helper restarts inside a turn with its own arguments', t => {
  const f = fixture(t)
  const script = join(f.root, 'a script.sh')
  writeFileSync(script, `#!/bin/bash
set -euo pipefail
source "${resolve('scripts/lib/heavy-step.sh')}"
heavy_step "helper" "$0" "$@"
node "${STEP}" held && printf '<%s>' "$@"
`)
  chmodSync(script, 0o755)
  const run = spawnSync(script, ['--only', 'Two words'], { env: f.env, encoding: 'utf8' })
  assert.equal(run.stdout, '<--only><Two words>', run.stderr)
})

test('ADEV-1142: a CI job keeps its turn across steps, until it releases it', async t => {
  const f = fixture(t)
  // The job is the process whose command line says Runner.Worker, as on the self-hosted runner.
  const worker = join(f.root, 'Runner.Worker')
  writeFileSync(worker, `#!/bin/bash
node "${STEP}" job "CI build" || exit 9
node "${STEP}" held || exit 8
touch "${f.root}/holding"
while [ ! -e "${f.root}/finish" ]; do sleep 0.05; done
node "${STEP}" release
if node "${STEP}" held; then exit 7; fi
`)
  chmodSync(worker, 0o755)
  const job = spawn(worker, [], { env: f.env, stdio: 'ignore' })
  const ended = new Promise(done => job.on('close', done))
  await f.until('the job has its turn', () => existsSync(join(f.root, 'holding')))
  const agent = f.start('predeploy', `touch "${f.root}/agent"`)
  await f.until('the agent waits', () => /waiting for .*CI build/.test(agent.err))
  assert.equal(existsSync(join(f.root, 'agent')), false)
  writeFileSync(join(f.root, 'finish'), '')
  assert.equal(await ended, 0)
  assert.equal(await agent.done, 0)
})

test('ADEV-1142: a CI job stops what a timed-out step left in its checkout, and nothing else', async t => {
  const f = fixture(t)
  const workspace = join(f.root, 'checkout')
  mkdirSync(join(workspace, 'inner'), { recursive: true })
  const stray = cwd => {
    const child = spawn('bash', ['-c', 'trap "" TERM; while :; do sleep 0.2; done'], { cwd, stdio: 'ignore' })
    child.gone = new Promise(done => child.on('close', (code, signal) => done(signal)))
    t.after(() => child.kill('SIGKILL'))
    return child
  }
  const left = stray(join(workspace, 'inner'))
  const other = stray(f.root)
  await sleep(300)
  const release = env => spawn('node', [STEP, 'release'], { cwd: workspace, env, stdio: 'ignore' })
  const ended = child => new Promise(done => child.on('close', done))
  const outside = { ...f.env, GITHUB_WORKSPACE: workspace }
  assert.equal(await ended(release(outside)), 0)
  assert.equal(left.signalCode, null, 'outside CI nothing is stopped')
  assert.equal(await ended(release({ ...outside, GITHUB_ACTIONS: 'true' })), 0)
  assert.equal(await left.gone, 'SIGKILL', 'even one that ignores SIGTERM')
  assert.equal(other.signalCode, null, 'a process outside the checkout is left alone')
})

test('ADEV-1142: every script that builds or tests takes a turn', () => {
  for (const name of ['predeploy', 'run-tests', 'run-mac-tests', 'build-ios', 'parity-check', 'keyboard-check',
    'brand-variant-smoke', 'monkey-test', 'appstore-release', 'test-core', 'core/worktree', 'core/build-xcframework']) {
    const text = readFileSync(`scripts/${name}.sh`, 'utf8')
    const turn = text.search(/^.*\bheavy_step "/m)
    assert.ok(turn > 0, `${name}.sh never takes a turn`)
    assert.ok(text.slice(turn).split('\n')[0].includes(`/${name.split('/').pop()}.sh"`), `${name}.sh restarts another script`)
  }
})

const workflow = file => JSON.parse(execFileSync('ruby', [
  '-ryaml', '-rjson', '-e', 'puts JSON.generate(YAML.safe_load(File.read(ARGV.fetch(0))))', `.github/workflows/${file}`,
], { encoding: 'utf8' }))

test('ADEV-1142: every CI job that builds here holds a turn from before its first install to its end', () => {
  for (const file of ['ios-tests.yml', 'predeploy.yml']) {
    for (const [name, job] of Object.entries(workflow(file).jobs)) {
      if (!JSON.stringify(job['runs-on']).includes('self-hosted')) continue
      const runs = job.steps.map(step => step.run ?? '')
      const take = runs.findIndex(run => run.includes('heavy-step.mjs job '))
      const give = runs.findIndex(run => run.includes('heavy-step.mjs release'))
      const work = runs.findIndex(run => run.includes('npm '))
      assert.ok(take >= 0 && take < work, `${file} ${name} works before its turn`)
      assert.ok(give > runs.findLastIndex(run => run.includes('npm ')), `${file} ${name} keeps its turn`)
      assert.equal(job.steps[give].if, 'always()')
      assert.equal(job.steps[take]['timeout-minutes'], undefined, 'waiting in line must not use up a step\'s time')
    }
  }
})

test('ADEV-1142: closing a PR cancels its own run, never main\'s, and starts no job', () => {
  const ios = workflow('ios-tests.yml')
  const on = ios.on ?? ios.true   // YAML 1.1 reads the key `on` as true
  assert.ok(on.pull_request.types.includes('closed') && on.pull_request.types.includes('synchronize'))
  assert.equal(ios.concurrency.group, 'ios-tests-${{ github.event.pull_request.number || github.ref }}')
  assert.equal(ios.concurrency['cancel-in-progress'], true)
  for (const [name, job] of Object.entries(ios.jobs)) {
    if (name === 'brand-variant') continue   // pushes and dispatches only
    assert.match(job.if ?? '', /github\.event\.action != 'closed'/, `${name} runs when a PR closes`)
  }
})

test('ADEV-1142: a locked screen skips Mac UI Tests instead of passing them', () => {
  const { 'mac-tests': mac, 'mac-ui-tests': ui } = workflow('ios-tests.yml').jobs
  assert.equal(mac.outputs.screen_locked, '${{ steps.screen.outputs.locked }}')
  assert.ok(mac.steps.some(step => step.id === 'screen'))
  assert.match(ui.if, /needs\.mac-tests\.outputs\.screen_locked != 'true'/)
  assert.ok(!ui.steps.some(step => /exit 0/.test(step.run ?? '')), 'a run that tested nothing must not be green')
})
