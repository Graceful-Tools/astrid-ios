#!/usr/bin/env node
// heavy-step.mjs — one heavy step at a time on this Mac, whoever starts it (ADEV-1142).
//
// On 2026-12-23 a CI job, an interactive session and the scheduled run built and tested here at
// once: load 75 on 8 cores, simulators that would not boot in 60 seconds, a CI job that lost its
// runner. The machine lock (ADEV-471) covers unattended runs only. This is the lock for the work
// itself: predeploy, the test suites, the parity and keyboard checks, web builds and CI jobs take
// turns, first come first served.
//
//   node scripts/heavy-step.mjs run "<label>" -- <command…>   take a turn, run it, give it back
//   node scripts/heavy-step.mjs job "<label>"                 take a turn for the whole CI job
//   node scripts/heavy-step.mjs release                       give back the turn this job took
//   node scripts/heavy-step.mjs held                          exit 0 when already inside a turn
//   node scripts/heavy-step.mjs status                        who has the turn and who is waiting
//
// Shell scripts use lib/heavy-step.sh. By hand, in any folder: `npm run heavy -- "<label>" <command…>`.
//
// How it works. Each contender puts a numbered ticket in LOCK_DIR and the lowest live ticket has
// the turn. A ticket belongs to a process (id and start time, so a reused id is not mistaken for
// it): when the process is gone the ticket counts for nothing, so a crash or a kill gives the turn
// up. A CI job's ticket belongs to its Runner.Worker, which lives exactly as long as the job.
// A step started inside a turn (predeploy's unit tests) sees its ancestor holding it and runs.
//
// A turn also notes which simulators were booted when it began. When it ends, the ones booted
// since are shut down; for a holder that died, the next one to take a turn does it.
//
// A CI job also stops what an earlier step left running in its checkout, when it takes its turn and
// when it gives it back. On 2026-12-23 a UI step hit its time limit, and its run-tests.sh went on
// to start another suite beside the next job: the runner had not stopped it.
//
// Env: ASTRID_HEAVY_STEP=off runs without taking turns (self-tests). ASTRID_HEAVY_STEP_DIR,
// ASTRID_HEAVY_STEP_POLL_SECONDS and XCRUN are seams for scripts/test-heavy-step.mjs.
import { execFileSync, spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdirSync, readdirSync, readFileSync, realpathSync, renameSync, unlinkSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

const LOCK_DIR = process.env.ASTRID_HEAVY_STEP_DIR
  || join(homedir(), 'Library/Application Support/Astrid/heavy-step')
const POLL_MS = Number(process.env.ASTRID_HEAVY_STEP_POLL_SECONDS || 5) * 1000
const REPEAT_MS = 5 * 60 * 1000
const XCRUN = process.env.XCRUN || 'xcrun'
const TICKET = /^(\d{8})-\d+-[0-9a-f]+\.json$/

const sleep = ms => new Promise(done => setTimeout(done, ms))
const say = line => console.error(`[heavy-step] ${line}`)

/** Every process: pid → { ppid, started, command }. Throws rather than reading "nobody is alive". */
function processes() {
  const out = execFileSync('ps', ['-axo', 'pid=,ppid=,lstart=,command='], {
    encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: { ...process.env, LC_ALL: 'C', TZ: 'UTC' },
  })
  const table = new Map()
  for (const line of out.split('\n')) {
    const m = line.match(/^\s*(\d+)\s+(\d+)\s+(\S+\s+\S+\s+\d+\s+[\d:]+\s+\d{4})\s*(.*)$/)
    if (!m || m[4].includes('<defunct>')) continue
    table.set(Number(m[1]), { ppid: Number(m[2]), started: m[3].replace(/\s+/g, ' '), command: m[4] })
  }
  if (!table.has(process.pid)) throw new Error('ps did not list this process; cannot tell who is alive')
  return table
}

function ancestors(table) {
  const pids = []
  for (let pid = process.pid; pid > 1 && table.has(pid) && !pids.includes(pid); pid = table.get(pid).ppid) pids.push(pid)
  return pids
}

function remove(path) {
  try { unlinkSync(path) } catch (error) { if (error.code !== 'ENOENT') throw error }
}

function readJSON(path) {
  try { return JSON.parse(readFileSync(path, 'utf8')) } catch (error) {
    if (error.code === 'ENOENT') return null
    throw error
  }
}

/** Written beside its final name and renamed, so nobody reads half a file. */
function writeJSON(name, value) {
  const temporary = join(LOCK_DIR, `.${name}.tmp`)
  writeFileSync(temporary, JSON.stringify(value))
  renameSync(temporary, join(LOCK_DIR, name))
}

/** Tickets, oldest first, each with `alive` and, once its turn has begun, `turn`. */
function tickets(table) {
  return readdirSync(LOCK_DIR).filter(name => TICKET.test(name)).sort().flatMap(name => {
    const ticket = readJSON(join(LOCK_DIR, name))
    if (!ticket) return []
    return [{
      ...ticket, name, number: Number(name.match(TICKET)[1]),
      alive: table.get(ticket.pid)?.started === ticket.started,
      turn: readJSON(join(LOCK_DIR, `${name}.turn`)),
    }]
  })
}

function drop(ticket) {
  remove(join(LOCK_DIR, ticket.name))
  remove(join(LOCK_DIR, `${ticket.name}.turn`))
}

/** The live turn this process is inside, if any. */
function enclosingTurn(table = processes()) {
  const mine = ancestors(table)
  return tickets(table).find(t => t.alive && t.turn && mine.includes(t.pid))
}

/** Booted simulators, udid → name; null when simctl cannot say. */
function bootedSimulators() {
  try {
    const out = execFileSync(XCRUN, ['simctl', 'list', 'devices', 'booted', '-j'], {
      encoding: 'utf8', timeout: 60_000, stdio: ['ignore', 'pipe', 'ignore'],
    })
    const devices = Object.values(JSON.parse(out).devices).flat().filter(d => d.state === 'Booted')
    return Object.fromEntries(devices.map(d => [d.udid, d.name]))
  } catch { return null }
}

/** Shut down what was booted during a turn. Without a "before" list, touch nothing. */
function shutDownBootedSince(before) {
  if (!before) return
  for (const [udid, name] of Object.entries(bootedSimulators() ?? {})) {
    if (udid in before) continue
    try {
      execFileSync(XCRUN, ['simctl', 'shutdown', udid], { timeout: 60_000, stdio: 'ignore' })
      say(`shut down the simulator ${name}, booted during this turn`)
    } catch { say(`could not shut down the simulator ${name}`) }
  }
}

/**
 * Join the line. Numbers must only grow: a ticket that took its number from an old listing could
 * land in front of a holder that saw itself first. So after writing it, a ticket that finds
 * another at or above its own number gives it up and draws again.
 */
async function drawTicket(owner, label) {
  for (;;) {
    const highest = tickets(processes()).at(-1)?.number ?? 0
    const name = `${String(highest + 1).padStart(8, '0')}-${owner.pid}-${randomBytes(4).toString('hex')}.json`
    writeJSON(name, { ...owner, label, cwd: process.cwd(), since: new Date().toISOString() })
    if (!tickets(processes()).some(t => t.name !== name && t.number >= highest + 1)) return name
    remove(join(LOCK_DIR, name))
    await sleep(20 + Math.random() * 200)
  }
}

const minutesSince = iso => Math.max(0, Math.round((Date.now() - Date.parse(iso)) / 60_000))
const describe = t => `"${t.label}" (pid ${t.pid}, ${minutesSince(t.turn?.since ?? t.since)} min, in ${t.cwd})`

async function takeTurn(owner, label) {
  mkdirSync(LOCK_DIR, { recursive: true })
  const name = await drawTicket(owner, label)
  try {
    let said = '', saidAt = 0
    for (;;) {
      const all = tickets(processes())
      const ahead = all.filter(t => t.alive && t.name < name)
      if (ahead.length === 0) {
        if (said) say(`"${label}" has its turn`)
        // Only the one whose turn it is clears up after the dead: nobody else is using a simulator.
        for (const dead of all.filter(t => !t.alive)) {
          shutDownBootedSince(dead.turn?.booted)
          drop(dead)
        }
        writeJSON(`${name}.turn`, { since: new Date().toISOString(), booted: bootedSimulators() })
        return name
      }
      if (ahead[0].name !== said || Date.now() - saidAt >= REPEAT_MS) {
        const more = ahead.length > 1 ? `, with ${ahead.length - 1} more in line ahead` : ''
        say(`"${label}" is waiting for ${describe(ahead[0])}${more}`)
        said = ahead[0].name
        saidAt = Date.now()
      }
      await sleep(POLL_MS)
    }
  } catch (error) {
    drop({ name })
    throw error
  }
}

function giveBack(ticket) {
  shutDownBootedSince(readJSON(join(LOCK_DIR, `${ticket.name}.turn`))?.booted)
  drop(ticket)
}

/**
 * In CI, stop every process working in this job's checkout, except the job itself. One runner has
 * one checkout and runs one job at a time, so whatever else is in there was left behind.
 */
async function stopLeftovers() {
  if (!process.env.GITHUB_ACTIONS || !process.env.GITHUB_WORKSPACE) return
  const workspace = realpathSync(process.env.GITHUB_WORKSPACE)
  const find = () => {
    const table = processes()
    const mine = ancestors(table)
    let out = ''
    try {
      out = execFileSync('lsof', ['-a', '-w', '-u', String(process.getuid()), '-d', 'cwd', '-Fpn'],
        { encoding: 'utf8', timeout: 60_000, maxBuffer: 64 * 1024 * 1024, stdio: ['ignore', 'pipe', 'ignore'] })
    } catch (error) { out = error.stdout || '' }   // lsof exits 1 when any process could not be read
    const pids = []
    let pid = 0
    for (const line of out.split('\n')) {
      if (line[0] === 'p') pid = Number(line.slice(1))
      const folder = line[0] === 'n' ? line.slice(1) : ''
      if ((folder === workspace || folder.startsWith(`${workspace}/`)) && table.has(pid)
        && !mine.includes(pid) && table.get(pid).ppid !== process.pid) pids.push(pid)
    }
    return pids.map(id => ({ id, command: table.get(id).command }))
  }
  const signal = (list, name) => {
    for (const { id } of list) try { process.kill(id, name) } catch (error) { if (error.code !== 'ESRCH') throw error }
  }
  let left = find()
  if (left.length === 0) return
  for (const { id, command } of left) say(`stopping what an earlier step left running: ${id} ${command.slice(0, 80)}`)
  signal(left, 'SIGTERM')
  for (let i = 0; i < 20 && left.length > 0; i++) { await sleep(500); left = find() }
  signal(left, 'SIGKILL')
}

function spawnCommand(command) {
  const child = spawn(command[0], command.slice(1), { stdio: 'inherit' })
  // Passed on, not acted on: the turn ends when the command has, not before.
  for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => child.kill(signal))
  return new Promise(done => {
    child.on('error', error => { say(`could not run ${command[0]}: ${error.message}`); done(127) })
    child.on('exit', (code, signal) => done(code ?? 128 + ({ SIGHUP: 1, SIGINT: 2, SIGKILL: 9, SIGTERM: 15 }[signal] ?? 0)))
  })
}

async function main([action, ...rest]) {
  const off = process.env.ASTRID_HEAVY_STEP === 'off'
  mkdirSync(LOCK_DIR, { recursive: true })

  if (action === 'run') {
    const [label, ...words] = rest
    const command = words[0] === '--' ? words.slice(1) : words
    if (!label || command.length === 0) throw new Error('usage: heavy-step.mjs run "<label>" -- <command…>')
    if (off || enclosingTurn()) return spawnCommand(command)
    const owner = { pid: process.pid, started: processes().get(process.pid).started }
    const name = await takeTurn(owner, label)
    try { return await spawnCommand(command) } finally { giveBack({ name }) }
  }
  if (action === 'job') {
    if (!rest[0]) throw new Error('usage: heavy-step.mjs job "<label>"')
    if (off || enclosingTurn()) return 0
    const table = processes()
    const pid = ancestors(table).find(p => /Runner\.Worker/.test(table.get(p).command))
    if (!pid) throw new Error('job: no Runner.Worker above this process; outside CI use `run`')
    await stopLeftovers()
    await takeTurn({ pid, started: table.get(pid).started }, rest[0])
    return 0
  }
  if (action === 'release') {
    await stopLeftovers()
    const turn = enclosingTurn()
    if (turn) giveBack(turn)
    return 0
  }
  if (action === 'held') return off || enclosingTurn() ? 0 : 1
  if (action === 'status') {
    const live = tickets(processes()).filter(t => t.alive)
    if (live.length === 0) console.log('heavy steps: none running')
    for (const t of live) console.log(`heavy steps: ${t.turn ? 'running' : 'waiting'} ${describe(t)}`)
    return 0
  }
  throw new Error('usage: heavy-step.mjs run|job|release|held|status')
}

main(process.argv.slice(2)).then(code => process.exit(code), error => {
  say(error.message)
  process.exit(2)
})
