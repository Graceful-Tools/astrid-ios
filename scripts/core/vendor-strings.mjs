#!/usr/bin/env node
// Copy shared words from the pinned astrid-core into Localizable.strings, in all twelve languages
// (ADEV-1396).
//
//   node scripts/core/vendor-strings.mjs <key or prefix.> [more…] [--remove <key>]…
//
// `chat.computer.agent_note` names one word; `agents.personal.` (with the final dot) names every
// word under it. A word the app has is overwritten where it stands; a new one goes in key order
// beside its neighbours. Core is read by revision from ../astrid-core, never from its checkout.

import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { LANGUAGES } from '../check-source-contracts.mjs'

const KEY = /^"((?:[^"\\]|\\.)+)"\s*=/

/** `text` with each `[key, whole line]` of `words` set and each key of `remove` gone. */
export function vendored(text, words, remove = []) {
  const lines = text.split('\n').filter((line) => !remove.includes(KEY.exec(line)?.[1]))
  for (const [key, whole] of words) {
    const keys = lines.map((line) => KEY.exec(line)?.[1])
    const at = keys.indexOf(key)
    if (at >= 0) {
      lines[at] = whole
      continue
    }
    // The neighbours are the words that share the longest dotted start.
    let near = []
    for (let parts = key.split('.').slice(0, -1); parts.length && !near.length; parts = parts.slice(0, -1)) {
      const start = `${parts.join('.')}.`
      near = keys.flatMap((other, i) => (other?.startsWith(start) ? [i] : []))
    }
    const before = near.filter((i) => keys[i] < key).at(-1)
    const last = lines.at(-1) === '' ? lines.length - 1 : lines.length
    lines.splice(before !== undefined ? before + 1 : near[0] ?? last, 0, whole)
  }
  return lines.join('\n')
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..')
  const wanted = []
  const remove = []
  const args = process.argv.slice(2)
  while (args.length) {
    const arg = args.shift()
    if (arg === '--remove') remove.push(args.shift())
    else wanted.push(arg)
  }
  if (!wanted.length && !remove.length) {
    console.error('usage: vendor-strings.mjs <key or prefix.> [more…] [--remove <key>]…')
    process.exit(2)
  }
  const rev = /astrid-core = \{[^}]*rev = "([0-9a-f]+)"/.exec(readFileSync(path.join(root, 'core/Cargo.toml'), 'utf8'))[1]
  for (const lang of LANGUAGES) {
    const core = execFileSync('git', ['-C', path.resolve(root, '..', 'astrid-core'), 'show',
      `${rev}:strings/generated/apple/${lang === 'pt' ? 'pt-PT' : lang}.lproj/Localizable.strings`], { encoding: 'utf8' })
    const words = core.split('\n').flatMap((line) => {
      const key = KEY.exec(line)?.[1]
      return key && !remove.includes(key) && wanted.some((want) => (want.endsWith('.') ? key.startsWith(want) : key === want)) ? [[key, line]] : []
    })
    const missing = wanted.filter((want) => !words.some(([key]) => key.startsWith(want)))
    if (missing.length) {
      console.error(`RESULT: FAILED — core ${rev.slice(0, 7)} has no ${missing.join(', ')} in ${lang}`)
      process.exit(1)
    }
    const file = path.join(root, `Astrid App/Resources/Localizations/${lang}.lproj/Localizable.strings`)
    writeFileSync(file, vendored(readFileSync(file, 'utf8'), words, remove))
  }
  console.log(`RESULT: OK — words from core ${rev.slice(0, 7)} in ${LANGUAGES.length} languages`)
}
