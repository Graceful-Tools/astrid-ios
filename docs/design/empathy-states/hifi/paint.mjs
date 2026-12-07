#!/usr/bin/env node
// Paint the shared marker sprites into the frames (ADEV-604 follow-up). Free, no image model.
//
//   node docs/design/empathy-states/hifi/paint.mjs
//
// Inbox, Doing and Waiting frames get their marker from hifi/markers/ (markers.mjs): the lit
// bulb, the gear and the half-run hourglass, replacing the bulb, progress bar and clock the
// frames were rendered with. Every frame gets its sprite in the same box, MARKER_BOX, which is
// where the apps draw the same sprite animated on top (the gear turns, the sand runs, the bulb
// blinks), so the still frame and the moving one line up exactly. Nothing else in a frame moves:
// only the old marker's own pixels are cleared.
//
// Each run re-encodes the frames' webp, so paint once from the frames as rendered: to repaint, first
// restore them (`git checkout 703640eb -- docs/design/empathy-states/hifi/webp`).

import { readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const ROOT = resolve(HERE, '../../../..')
const webDir = process.env.ASTRID_WEB_DIR || resolve(ROOT, '../astrid-web')
const sharp = createRequire(join(webDir, 'package.json'))('sharp')

/** The marker's square, as fractions of the frame's side. The apps' animated sprite uses the same
 * numbers: astrid-web `.board-empty-badge`, iOS/Mac `EmptyArtBadgeGeometry`. */
export const MARKER_BOX = { left: 0.73, top: 0.025, size: 0.23 }

const SPRITES = { inbox: 'bulb-lit', doing: 'gear', waiting: 'hourglass-half' }
const METAPHORS = ['race', 'wall', 'chef', 'garden', 'hike']
const SIDE = 1024

/** Clears the corner marker: every blob of pixels that lies wholly in the top-right region, so a
 * hat or arm that reaches into the corner from the character is never touched. */
function clearMarker(rgba) {
  const W = SIDE, H = SIDE, alpha = i => rgba[i * 4 + 3]
  const region = { x: Math.floor(W * 0.55), y: Math.floor(H * 0.42) }
  const seen = new Uint8Array(W * H)
  let cleared = 0
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const start = y * W + x
    if (seen[start] || alpha(start) === 0) continue
    const blob = [], stack = [start]
    seen[start] = 1
    let inside = true
    while (stack.length) {
      const j = stack.pop(); blob.push(j)
      const jx = j % W, jy = (j / W) | 0
      if (jx < region.x || jy > region.y) inside = false
      for (const k of [j - 1, j + 1, j - W, j + W]) {
        if (k < 0 || k >= W * H || seen[k] || alpha(k) === 0) continue
        if ((k === j - 1 && jx === 0) || (k === j + 1 && jx === W - 1)) continue
        seen[k] = 1; stack.push(k)
      }
    }
    if (!inside) continue
    for (const j of blob) rgba[j * 4 + 3] = 0
    cleared += blob.length
  }
  return cleared
}

const box = { left: Math.round(MARKER_BOX.left * SIDE), top: Math.round(MARKER_BOX.top * SIDE), size: Math.round(MARKER_BOX.size * SIDE) }

for (const [state, sprite] of Object.entries(SPRITES)) {
  const glyph = await sharp(join(HERE, 'markers', `${sprite}.webp`)).resize(box.size, box.size).png().toBuffer()
  for (const m of METAPHORS) {
    const name = `${m}-${state}`
    const file = join(HERE, 'webp', `${name}.webp`)
    const { data, info } = await sharp(readFileSync(file)).ensureAlpha().raw().toBuffer({ resolveWithObject: true })
    if (info.width !== SIDE || info.height !== SIDE) throw new Error(`${name}: ${info.width}x${info.height}`)
    const cleared = clearMarker(data)
    const png = await sharp(data, { raw: { width: SIDE, height: SIDE, channels: 4 } })
      .composite([{ input: glyph, left: box.left, top: box.top }]).png().toBuffer()
    writeFileSync(join(HERE, 'png', `${name}.png`), png)
    await sharp(png).webp({ quality: 88, alphaQuality: 100, effort: 6 }).toFile(file)
    console.log(`painted ${name} (${sprite}, cleared ${cleared} px)`)
  }
}
