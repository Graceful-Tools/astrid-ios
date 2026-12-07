#!/usr/bin/env node
// Render the high-fidelity empathy-state frames (ADEV-127, fifth pass).
//
// Each frame is an image-model render of the vector pose in ../svg/<metaphor>-<state>.svg, in the
// look of the app icon (Assets.xcassets/AppIcon.appiconset/icon-1024x1024.png). Both go to the
// model as references: the icon fixes the character, the vector fixes the pose, props and marker.
//
//   node docs/design/empathy-states/hifi/render.mjs [race-ready ...] [--quality high|medium]
//
// Needs OPENAI_API_KEY (read from the paired astrid-web/.env.local when not in the environment)
// and `sharp` from that checkout. Writes hifi/png/<metaphor>-<state>.png (1024², transparent,
// gitignored) and the committed hifi/webp/<metaphor>-<state>.webp. Then run contact.mjs.
// Re-running skips frames already on disk; name a frame to redo it.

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
  const env = readFileSync(join(webDir, '.env.local'), 'utf8')
  const m = env.match(/^OPENAI_API_KEY=["']?([^"'\n]+)/m)
  if (!m) throw new Error('OPENAI_API_KEY not set and not in astrid-web/.env.local')
  return m[1].trim()
}

const MARKERS = {
  inbox: 'a small glowing yellow light bulb',
  ready: 'a small traffic light with only the green lamp lit',
  doing: 'a small rounded progress bar about two-thirds filled with green',
  waiting: 'a small round wall clock',
  done: 'a small rounded white checkbox with a bold lime-green tick, the same green check as the icon',
  // ADEV-604: custom columns ("Testing", "Experimenting"): Astrid choosing between A and B
  deciding: 'a small glossy 3D arrow that starts as one stem and forks into two arrowheads, the left branch blue and the right branch orange, standing alone with no tile, badge or rounded square behind it',
}

const SCENES = {
  race: {
    inbox: 'reading a race flyer held in its arms, curious',
    ready: 'wearing running shoes on its front tentacles, crouched in a sprinter start on a short stretch of red running track with a white start line',
    doing: 'wearing running shoes, mid-sprint, leaning forward with determination, a few speed lines',
    waiting: 'wearing running shoes, sitting and calmly sipping from a water bottle, taking a break',
    done: 'wearing running shoes, standing on a gold podium block with a star on it, wearing a gold medal, joyful',
    deciding: 'wearing its white headband with blue stripes and blue running shoes, standing where a short stretch of red running track splits into two lanes, one tentacle pointing down each lane, looking from one to the other, curious, deciding which way to run',
  },
  wall: {
    inbox: 'holding and studying a rolled-out blue blueprint, curious',
    ready: 'wearing a yellow hard hat, holding a trowel up, a small stack of bricks beside it',
    doing: 'wearing a yellow hard hat, laying a brick on a half-built low brick wall with a trowel, focused',
    waiting: 'wearing a yellow hard hat, leaning on the brick wall holding a coffee mug while the mortar sets, calm',
    done: 'wearing a yellow hard hat, proudly beside a finished small brick wall, joyful',
    deciding: 'wearing a yellow hard hat, holding a red brick in one arm and a grey stone block in the other, weighing the two, curious, deciding which to use',
  },
  chef: {
    inbox: 'holding a recipe card, curious, thinking',
    ready: 'wearing a white chef hat and apron, beside a neat mise en place of chopped vegetables in small bowls',
    doing: 'wearing a white chef hat and apron, stirring a steaming pot with a wooden spoon, focused',
    waiting: 'wearing a white chef hat and apron, calmly watching a kitchen egg timer',
    done: 'wearing a white chef hat and apron, presenting a beautifully plated dish, joyful',
    deciding: 'wearing a white chef hat and apron, holding a ripe tomato in one arm and a lemon in the other, looking between them, curious, deciding which ingredient is right',
  },
  garden: {
    inbox: 'holding a seed packet, curious',
    ready: 'wearing a straw sun hat, holding a full watering can beside a small mound of dug soil',
    doing: 'wearing a straw sun hat, watering a patch of soil with a watering can, focused',
    waiting: 'wearing a straw sun hat, sitting calmly beside a pot where a tiny green sprout is coming up',
    done: 'wearing a straw sun hat, holding up a pot with a big bright flower in bloom, joyful',
    deciding: 'wearing a straw sun hat, holding a pink-flower seed packet in one arm and a sunflower seed packet in the other, curious, deciding which to plant',
  },
  hike: {
    inbox: 'holding a postcard showing a mountain, curious, dreaming',
    ready: 'wearing hiking boots and a small backpack, holding a trekking pole, beside a wooden trailhead signpost (no text)',
    doing: 'wearing hiking boots and a backpack, climbing an uphill rocky trail with a trekking pole, focused',
    waiting: 'wearing hiking boots, resting calmly on a rock, holding a thermos cup',
    done: 'wearing hiking boots and backpack, standing on a small mountain summit with a flag planted, joyful',
    deciding: 'wearing brown hiking boots and its blue backpack, holding a trekking pole, beside a wooden signpost with two blank arrow planks pointing opposite ways (no text), looking from one arrow to the other, curious, deciding which way to go',
  },
}

// States added after the first 25 frames (ADEV-604). The model that drew those (gpt-image-1.5) is
// retired, so a later state takes the metaphor's finished Ready frame as its second reference
// instead of the flat vector sketch: the new frame copies the set's look, not the sketch's.
const LATER_STATES = new Set(['deciding'])

const prompt = (m, s) => `A high-fidelity 3D render of the exact same character as the first reference image (the Astrid app icon mascot): a soft, glossy coral-red octopus with a rounded capsule body, big wide-set black eyes with white catchlights, a wide cream zigzag-tooth grin, no eyebrows, no outline, and fat round-ended tentacles that curl outward at the base. Match its face, body shape, proportions, color and soft clay-like 3D lighting precisely.

${LATER_STATES.has(s)
  ? `The second reference image is a finished frame from the same set, for the same board: match its rendering style, lighting, costume, character size and position, and the size and style of its small corner icon exactly, so the two sit side by side as one set. Change only the pose and props: the octopus is ${SCENES[m][s]}. Keep its eyes exactly as in the references: solid black ovals with small white catchlights, no white eyeballs; show where it is looking by tilting its body and head. In the top-right corner, where the reference has its icon, put instead as a separate small icon ${MARKERS[s]}.`
  : `Pose and props follow the second reference image (a flat sketch of the scene): the octopus is ${SCENES[m][s]}. In the top-right corner, as a separate small icon, ${MARKERS[s]}.`}

No extra accessories beyond those named. Only the character, its costume and the props — no background, no ground plane, no scenery, no shadow box. Transparent background. Centered, the whole character visible with margin. No text, letters or numbers anywhere. Cute, friendly, polished app-illustration quality.`

const args = process.argv.slice(2)
const qi = args.indexOf('--quality')
const quality = qi >= 0 ? args.splice(qi, 2)[1] : 'high'
// --refit: re-place already-rendered later-state frames from the model's originals, no API call
const refit = args.includes('--refit') ? args.splice(args.indexOf('--refit'), 1) : null
const only = new Set(args)
const outDir = join(HERE, 'png')
mkdirSync(outDir, { recursive: true })
mkdirSync(join(HERE, 'webp'), { recursive: true })

const icon = await sharp(join(ROOT, 'Astrid App/Assets.xcassets/AppIcon.appiconset/icon-1024x1024.png')).png().toBuffer()
const key = apiKey()

// the committed and served copy: ~100 KB instead of ~1.4 MB
const writeWebp = (png, name) => sharp(png).webp({ quality: 88, alphaQuality: 100, effort: 6 }).toFile(join(HERE, 'webp', `${name}.webp`))

/** The visible extent of a frame: where its alpha is more than faint. */
async function extent(input) {
  const { data, info } = await sharp(input).ensureAlpha().extractChannel(3).raw().toBuffer({ resolveWithObject: true })
  let x0 = info.width, y0 = info.height, x1 = 0, y1 = 0
  for (let y = 0; y < info.height; y++) for (let x = 0; x < info.width; x++) {
    if (data[y * info.width + x] > 24) { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y) }
  }
  return { x0, y0, w: x1 - x0 + 1, h: y1 - y0 + 1 }
}

/** A later state's frame, scaled down to its metaphor's Ready frame's size and placed where it is:
 * the model draws the character larger than the original set, which shows in a column of frames. */
async function fitToReady(png, m) {
  const ready = await extent(join(HERE, 'webp', `${m}-ready.webp`))
  const own = await extent(png)
  const scale = Math.min(1, ready.h / own.h, 1000 / own.w)
  const w = Math.round(own.w * scale), h = Math.round(own.h * scale)
  const body = await sharp(png).extract({ left: own.x0, top: own.y0, width: own.w, height: own.h }).resize(w, h).png().toBuffer()
  const left = Math.max(0, Math.min(1024 - w, Math.round(ready.x0 + ready.w / 2 - w / 2)))
  const top = Math.max(0, Math.min(1024 - h, ready.y0))
  return sharp({ create: { width: 1024, height: 1024, channels: 4, background: { r: 0, g: 0, b: 0, alpha: 0 } } })
    .composite([{ input: body, left, top }]).png().toBuffer()
}

async function render(m, s) {
  const name = `${m}-${s}`
  const out = join(outDir, `${name}.png`)
  if (only.size ? !only.has(name) : existsSync(out)) return
  const sketch = LATER_STATES.has(s)
    ? await sharp(join(HERE, 'webp', `${m}-ready.webp`)).png().toBuffer()
    : await sharp(join(HERE, '../svg', `${name}.svg`)).resize(1024, 1024).flatten({ background: '#ffffff' }).png().toBuffer()
  const form = new FormData()
  // gpt-image-1.5 drew the first 25 and is gone from the account (400 "does not exist", 2026-12-06).
  // gpt-image-2 refuses a transparent background; 2.6-sunburst renders one (ADEV-604).
  form.append('model', process.env.IMAGE_MODEL || 'gpt-image-2.6-sunburst')
  form.append('image[]', new Blob([icon], { type: 'image/png' }), 'icon.png')
  form.append('image[]', new Blob([sketch], { type: 'image/png' }), 'sketch.png')
  form.append('prompt', prompt(m, s))
  form.append('size', '1024x1024')
  form.append('quality', quality)
  form.append('background', 'transparent')
  for (let attempt = 1; ; attempt++) {
    const res = await fetch('https://api.openai.com/v1/images/edits', { method: 'POST', headers: { Authorization: `Bearer ${key}` }, body: form })
    const body = await res.json()
    if (res.ok) {
      const raw = Buffer.from(body.data[0].b64_json, 'base64')
      if (LATER_STATES.has(s)) writeFileSync(join(outDir, `${name}.original.png`), raw)
      const png = LATER_STATES.has(s) ? await fitToReady(raw, m) : raw
      writeFileSync(out, png)
      await writeWebp(png, name)
      console.log(`ok ${name}`, body.usage ? JSON.stringify(body.usage) : '')
      return
    }
    if (attempt >= 3 || res.status < 500 && res.status !== 429) throw new Error(`${name}: ${res.status} ${JSON.stringify(body.error ?? body)}`)
    await new Promise(r => setTimeout(r, 5000 * attempt))
  }
}

if (refit) {
  for (const name of only) {
    const [m, s] = name.split('-')
    const original = join(outDir, `${name}.original.png`)
    const png = await fitToReady(readFileSync(original), m)
    writeFileSync(join(outDir, `${name}.png`), png)
    await writeWebp(png, name)
    console.log(`refit ${name}`)
  }
  process.exit(0)
}

const jobs = Object.keys(SCENES).flatMap(m => Object.keys(MARKERS).map(s => [m, s]))
// four at a time: fast enough, and well under the rate limit
for (let i = 0; i < jobs.length; i += 4) await Promise.all(jobs.slice(i, i + 4).map(([m, s]) => render(m, s)))
