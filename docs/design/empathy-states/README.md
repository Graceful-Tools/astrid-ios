# Empathy board states — the octopus at work (ADEV-127, ADEV-604)

The art a board column shows: the Astrid octopus acting out the column's state, in one of five
metaphors. **One metaphor per board** (Jon, 2026-11-19): every column of a view speaks the same
metaphor, and the server rotates each list through all five daily.

## What ships: the hi-fi set

`hifi/webp/<metaphor>-<state>.webp`, 1024², transparent, about 100 KB each. These are the frames
on the boards. astrid-web imports them from this folder (`scripts/import-empathy-art.ts`) into
`public/images/empathy-art/` and serves them at `GET /api/v1/empathy-art`. The web board draws them
from there, and iOS and Mac download them when idle. They are not in any app bundle.

![hi-fi contact sheet](hifi/contact-sheet.jpg)

Every frame has a **state marker** top right, the same whatever the metaphor, so the state reads
first:

| State | Column | Marker |
|---|---|---|
| inbox | Inbox (Ideas) | lit light bulb (blinks) |
| ready | Ready | traffic light on green |
| doing | Doing | gear (turns) |
| waiting | Waiting | hourglass (sand runs) |
| done | Done | ticked checkbox (the icon's check) |
| deciding | a **custom** column someone adds ("Testing", "Experimenting") | arrow forking into a blue and an orange branch |

**Deciding** (ADEV-604) is never a built-in column. Jon, 2026-12-06: "only if the user creates a
new custom board, eg 'testing' 'experimenting' etc. the existing board images are great. don't
change them!!!" Each deciding scene is an A/B choice.

| Metaphor | Costume | Inbox | Ready | Doing | Waiting | Done | Deciding |
|---|---|---|---|---|---|---|---|
| race | striped headband, running shoes | reading the flyer | at the start line | mid-sprint | water break | podium, medal | which lane? |
| wall | yellow hard hat | blueprint | trowel, bricks | laying a brick | coffee while the mortar sets | finished wall | brick or stone? |
| chef | chef hat, apron | recipe | mise en place | stirring | kitchen timer | plated | tomato or lemon? |
| garden | straw sun hat | seed packet | watering can, soil | watering | sprout coming | bloom | which seeds? |
| hike | boots, blue backpack, pole | postcard of the mountain | trailhead sign | climbing | resting on a rock | summit, flag | fork in the trail |

### The markers that move

Inbox, Doing and Waiting share one set of marker sprites, `hifi/markers/*.webp`, rendered by
`markers.mjs` (paid): `bulb-lit`/`bulb-off`, `gear`, and `hourglass-full`/`-half`/`-empty`.
Variants of one marker are drawn in a single image so they match, then cut onto one shared square.
`paint.mjs` (free) clears each of those frames' original marker (the bulb, a progress bar, a
clock) and paints the sprite into the same box in every frame (`markers/markers.json`: left 0.73,
top 0.025, side 0.23 of the frame). It also writes each of those frames with no marker,
`hifi/bare/<metaphor>-<state>.webp`, which is what an animating app draws under the moving sprite. The apps draw the same sprite in that box over the still frame and
animate it: the gear turns, the hourglass steps through its sand, the bulb blinks between lit and
off. The moving marker then lands exactly on the painted one. Only the markers' own pixels change:
the characters and props are untouched.

## Making frames

`hifi/render.mjs` renders frames with an OpenAI image model (`OPENAI_API_KEY` from the paired
astrid-web `.env.local`; `sharp` from that checkout, so set `ASTRID_WEB_DIR` in a worktree). It
is paid, so ask first. Name the frames to render; it never redraws the others.

```bash
node docs/design/empathy-states/hifi/render.mjs race-deciding hike-deciding
node docs/design/empathy-states/hifi/contact.mjs
```

- The first 25 frames were drawn by `gpt-image-1.5` (2026-11-19), each from the app icon plus that
  frame's vector pose sketch. That model is gone from the account.
- A state added later (`LATER_STATES`, now just `deciding`) is drawn by `gpt-image-2.6-sunburst`
  (the default; `IMAGE_MODEL` overrides it). The newest model that still renders a transparent
  background (`gpt-image-2` refuses one). Its references are the app icon and the metaphor's
  **finished Ready frame**, not a sketch, so it copies the set's look and costume. The script then
  scales the result to the Ready frame's size and place (`fitToReady`), since the model draws the
  character larger. `--refit` redoes that step from the saved originals without calling the API.

## History: the vector sketches

`svg/` and `generate.mjs` are the flat pose sketches the first 25 hi-fi frames were rendered from,
with the older `contact-sheet.png`. They are not shown anywhere and do not match the shipped look.
Edit them only to re-render one of those 25 frames.
