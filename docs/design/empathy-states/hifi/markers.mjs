#!/usr/bin/env node
// Render the state-marker sprites (ADEV-604 follow-up): the small 3D icons in a frame's top-right
// corner, drawn once and shared. paint.mjs puts them into the frames, and the apps animate the
// same sprites over the frame: Doing's gear turns, Waiting's sand runs, Inbox's bulb blinks.
//
//   node docs/design/empathy-states/hifi/markers.mjs [gear hourglass bulb]
//
// Paid (image model): ask first. Needs OPENAI_API_KEY (from the paired astrid-web/.env.local) and
// `sharp` from that checkout (ASTRID_WEB_DIR in a worktree). Variants of one marker are drawn in a
// single image, side by side, so they match each other, then cut apart. Writes
// hifi/markers/<name>.webp (committed) and .png (gitignored), 512², transparent, on a common square.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const ROOT = resolve(HERE, '../../../..')
const webDir = process.env.ASTRID_WEB_DIR || resolve(ROOT, '../astrid-web')
const sharp = createRequire(join(webDir, 'package.json'))('sharp')

function apiKey() {
  if (process.env.OPENAI_API_KEY) return process.env.OPENAI_API_KEY
  const m = readFileSync(join(webDir, '.env.local'), 'utf8').match(/^OPENAI_API_KEY=["']?([^"'\n]+)/m)
  if (!m) throw new Error('OPENAI_API_KEY not set and not in astrid-web/.env.local')
  return m[1].trim()
}

const STYLE = `Match exactly the small corner icons in the reference images (the light bulb, the traffic light, the checkbox in their top-right corners): the same soft glossy clay-like 3D rendering, lighting, rounded chunky shapes, saturated colours and level of detail. Each icon stands alone: no tile, badge, rounded square, ground or shadow box behind it. Transparent background. No text, letters or numbers.`

// name: [variant names left to right, prompt]
const MARKERS = {
  gear: [['gear'], `One single icon, centred, filling most of the image: a chunky 3D gear (cog) with eight rounded teeth and a round hole in the middle, in a warm medium grey metal with a soft sheen, seen straight on so it can spin in place around its centre.`],
  hourglass: [['hourglass-full', 'hourglass-half', 'hourglass-empty'], `Three identical icons in one row, evenly spaced with clear gaps, the same size and the same straight-on angle: a chunky 3D hourglass with a rounded wooden frame (top and bottom caps joined by two posts) and clear glass bulbs holding golden sand. Left: all the sand in the top bulb. Middle: half the sand in the top bulb, half in the bottom, a thin stream falling through the neck. Right: all the sand in the bottom bulb. Only the sand differs between the three.`],
  bulb: [['bulb-lit', 'bulb-off'], `Two identical icons in one row, evenly spaced with a clear gap, the same size and angle: the light bulb from the reference images' top-right corner. Left: lit exactly like the reference, glowing warm yellow with short yellow rays around it. Right: the same bulb switched off: clear pale glass with a grey filament, no glow and no rays. Only the light differs.`],
}

const args = process.argv.slice(2)
const only = new Set(args.length ? args : Object.keys(MARKERS))
const outDir = join(HERE, 'markers')
mkdirSync(outDir, { recursive: true })
const key = apiKey()
const ref = f => sharp(join(HERE, 'webp', f)).png().toBuffer()
const refs = [await ref('chef-inbox.webp'), await ref('race-ready.webp'), await ref('hike-done.webp')]

/** The committed, served copy is the webp (~20 KB); the png beside it is the gitignored working copy. */
const save = (name, png) => {
  writeFileSync(join(outDir, `${name}.png`), png)
  return sharp(png).webp({ quality: 90, alphaQuality: 100, effort: 6 }).toFile(join(outDir, `${name}.webp`))
}

/** Split a row of icons on the transparent columns between them. */
async function splitRow(png, count) {
  const { data, info } = await sharp(png).ensureAlpha().extractChannel(3).raw().toBuffer({ resolveWithObject: true })
  const W = info.width, H = info.height
  const filled = Array.from({ length: W }, (_, x) => { for (let y = 0; y < H; y++) if (data[y * W + x] > 24) return true; return false })
  const runs = []
  for (let x = 0; x < W; x++) {
    if (filled[x] && (x === 0 || !filled[x - 1])) runs.push([x, x])
    if (filled[x]) runs[runs.length - 1][1] = x
  }
  // merge slivers into their neighbours until there are `count` runs: drop the narrowest gaps
  while (runs.length > count) {
    let best = 1
    for (let i = 1; i < runs.length; i++) if (runs[i][0] - runs[i - 1][1] < runs[best][0] - runs[best - 1][1]) best = i
    runs[best - 1][1] = runs[best][1]; runs.splice(best, 1)
  }
  if (runs.length !== count) throw new Error(`expected ${count} icons, found ${runs.length}`)
  return Promise.all(runs.map(([x0, x1]) => sharp(png).extract({ left: x0, top: 0, width: x1 - x0 + 1, height: H }).png().toBuffer()))
}

/** Trim each variant onto one shared square, centred across and standing on the same base, so
 * variants overlay exactly: a lit bulb's rays reach above its glass, never below its screw. */
async function squares(parts) {
  const trimmed = await Promise.all(parts.map(p => sharp(p).trim({ threshold: 1 }).png().toBuffer({ resolveWithObject: true })))
  const side = Math.max(...trimmed.map(t => Math.max(t.info.width, t.info.height)))
  return Promise.all(trimmed.map(t => sharp({ create: { width: side, height: side, channels: 4, background: { r: 0, g: 0, b: 0, alpha: 0 } } })
    .composite([{ input: t.data, left: Math.round((side - t.info.width) / 2), top: side - t.info.height - Math.round((side - Math.max(...trimmed.map(u => u.info.height))) / 2) }])
    .png().toBuffer()
    // sharp resizes before it composites, so the resize is its own pass
    .then(square => sharp(square).resize(512, 512).png().toBuffer())))
}

for (const [name, [variants, prompt]] of Object.entries(MARKERS)) {
  if (!only.has(name)) continue
  const sheet = join(outDir, `${name}.sheet.png`)
  if (existsSync(sheet) && !args.length) {
    const parts = variants.length > 1 ? await splitRow(readFileSync(sheet), variants.length) : [readFileSync(sheet)]
    ;(await squares(parts)).forEach((p, i) => save(variants[i], p))
    console.log(`cut ${name} from its saved sheet`)
    continue
  }
  const form = new FormData()
  form.append('model', process.env.IMAGE_MODEL || 'gpt-image-2.6-sunburst')
  refs.forEach((r, i) => form.append('image[]', new Blob([r], { type: 'image/png' }), `ref${i}.png`))
  form.append('prompt', `${prompt}\n\n${STYLE}`)
  form.append('size', variants.length > 1 ? '1536x1024' : '1024x1024')
  form.append('quality', 'high')
  form.append('background', 'transparent')
  const res = await fetch('https://api.openai.com/v1/images/edits', { method: 'POST', headers: { Authorization: `Bearer ${key}` }, body: form })
  const body = await res.json()
  if (!res.ok) throw new Error(`${name}: ${res.status} ${JSON.stringify(body.error ?? body)}`)
  const png = Buffer.from(body.data[0].b64_json, 'base64')
  writeFileSync(join(outDir, `${name}.sheet.png`), png)
  const parts = variants.length > 1 ? await splitRow(png, variants.length) : [png]
  const out = await squares(parts)
  out.forEach((p, i) => save(variants[i], p))
  console.log(`ok ${name}: ${variants.join(', ')}`)
}
