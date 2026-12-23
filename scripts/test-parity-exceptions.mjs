// test-parity-exceptions.mjs — which agreed exceptions `npm run parity:check` lists under its
// scores (ADEV-1018, eighth slice). Run by test-parity-check.sh.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { capturedScreens, exceptionRows, section } from './parity-exceptions.mjs';

const REGISTER = `# Client behaviour register

## Recorded exceptions (the whole list, by design short)

| # | Client | What differs | Why the platform forces it | Agreed |
|---|---|---|---|---|
| X2 | web (iOS WebKit) | Keyboard-open detection (W12) | The browser shoves the page | agent |
| X9 | Mac | Scrolling closes a \\| pop-out | A pointer | agent |
| X21 | web | A bottom sheet is a card (W27) | No sheet presentation | agent |

## Rows by client — astrid-web

| # | Group | Where | What | iOS | Verdict |
|---|---|---|---|---|---|
| W12 | Keyboard | \`a.ts\` | State | n/a | **EXC** X2 |
| X99 | not in the exceptions section | a | b | c | d |
`;

const SUMMARY = `| Family | Screen | Pixels matching | Side by side (app, web, difference) |
|---|---|---|---|
| iphone | quickadd-dark | 50.1% | \`iphone-quickadd-dark.png\` |
| iphone | options | 25.2% | \`iphone-options.png\` |
| ipad | options-landscape | 40.3% | \`ipad-options-landscape.png\` |
| mac | list | one side only | |
`;

const PLACES = {
  X2: { shows: ['iphone-quickadd*', 'ipad-quickadd*'] },
  X9: { shows: [], why: 'a gesture' },
  X21: { shows: ['ipad-options*', 'iphone-options*-landscape'] },
};

test('ADEV-1018: reads only the recorded-exceptions table, escaped pipes included', () => {
  const rows = exceptionRows(REGISTER);
  assert.deepEqual(rows.map(r => r.id), ['X2', 'X9', 'X21']);
  assert.equal(rows[0].client, 'web (iOS WebKit)');
  assert.equal(rows[1].differs, 'Scrolling closes a | pop-out');
});

test('ADEV-1018: the screens are the pairs the summary scored', () => {
  assert.deepEqual(capturedScreens(SUMMARY), ['iphone-quickadd-dark', 'iphone-options', 'ipad-options-landscape']);
});

test('ADEV-1018: an exception is listed with only the captured screens it shows on', () => {
  const { text, gone, unplaced } = section({ register: REGISTER, summary: SUMMARY, places: PLACES, sha: 'abc1234' });
  assert.match(text, /\| X2 \| web \(iOS WebKit\) \| Keyboard-open detection \(W12\) \| iphone-quickadd-dark \|/);
  assert.match(text, /\| X21 \| web \| A bottom sheet is a card \(W27\) \| ipad-options-landscape \|/);
  assert.doesNotMatch(text, /X9/);
  assert.match(text, /abc1234/);
  // The iPhone's options sheet has no agreed exception, and the summary says so by name.
  assert.match(text, /No agreed exception covers: iphone-options\./);
  assert.deepEqual([gone, unplaced], [[], []]);
});

test('ADEV-1018: a row the register dropped is named, not listed as agreed', () => {
  const places = { ...PLACES, X5: { shows: ['iphone-options*'] } };
  const { text, gone } = section({ register: REGISTER, summary: SUMMARY, places, sha: 'abc1234' });
  assert.deepEqual(gone, ['X5']);
  assert.doesNotMatch(text, /\| X5 \|/);
});

test('ADEV-1018: a new register row nobody has placed is named', () => {
  const { X9, ...places } = PLACES;
  const { text, unplaced } = section({ register: REGISTER, summary: SUMMARY, places, sha: 'abc1234' });
  assert.deepEqual(unplaced, ['X9']);
  assert.match(text, /Not placed yet.*X9/);
});

test('ADEV-1018: a register with no table is an error, not an empty list', () => {
  assert.throws(() => section({ register: '# moved', summary: SUMMARY, places: PLACES, sha: 'x' }), /no recorded exceptions/i);
});

test('ADEV-1018: every placed row says where it shows, or why no picture can show it', () => {
  const places = JSON.parse(fs.readFileSync(new URL('./parity-exceptions.json', import.meta.url), 'utf8'));
  assert.ok(Object.keys(places).length > 0);
  for (const [id, place] of Object.entries(places)) {
    assert.match(id, /^X\d+$/);
    assert.ok(Array.isArray(place.shows), `${id} has no shows`);
    assert.ok(place.shows.length > 0 || place.why, `${id} shows nowhere and does not say why`);
    for (const glob of place.shows) assert.match(glob, /^(iphone|ipad|mac)-[a-z*-]+$/, `${id}: ${glob}`);
  }
});
