// test-astrid-oauth-credentials.mjs — pins scripts/lib/astrid-oauth-credentials.mjs.
//
// ADEV-643 moved the client secret out of astrid-web/.env.local into the macOS Keychain. The
// loop's close-built and wake-unblocked helpers read only the file, so every tick after the move
// logged "could not check — no ASTRID_OAUTH_CLIENT_ID/_SECRET" (2026-12-07).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { astridOAuthCredentials } from './lib/astrid-oauth-credentials.mjs';

const file = text => () => text;
const noFile = () => { throw new Error('ENOENT'); };

test('both values from .env.local; the Keychain is not asked', () => {
  let asked = false;
  const c = astridOAuthCredentials({ webDir: '/w', env: {}, readFile: file('ASTRID_OAUTH_CLIENT_ID=id\nASTRID_OAUTH_CLIENT_SECRET="s"\n'), readKeychain: () => { asked = true; return 'k'; } });
  assert.deepEqual(c, { clientId: 'id', clientSecret: 's', secretSource: 'env.local' });
  assert.equal(asked, false);
});

test('secret missing from .env.local comes from the Keychain', () => {
  const c = astridOAuthCredentials({ webDir: '/w', env: {}, readFile: file('ASTRID_OAUTH_CLIENT_ID=id\n'), readKeychain: () => 'k' });
  assert.deepEqual(c, { clientId: 'id', clientSecret: 'k', secretSource: 'keychain' });
});

test('an environment variable beats both', () => {
  const c = astridOAuthCredentials({ webDir: '/w', env: { ASTRID_OAUTH_CLIENT_ID: 'e', ASTRID_OAUTH_CLIENT_SECRET: 'es' }, readFile: file('ASTRID_OAUTH_CLIENT_ID=id\nASTRID_OAUTH_CLIENT_SECRET=s\n'), readKeychain: () => 'k' });
  assert.deepEqual(c, { clientId: 'e', clientSecret: 'es', secretSource: 'env' });
});

test('nothing anywhere names what is missing and where it looked', () => {
  const c = astridOAuthCredentials({ webDir: '/w', env: {}, readFile: noFile, readKeychain: () => null });
  assert.equal(c.clientSecret, undefined);
  assert.match(c.missing, /ASTRID_OAUTH_CLIENT_ID.*ASTRID_OAUTH_CLIENT_SECRET/);
  assert.match(c.missing, /\/w\/\.env\.local/);
  assert.match(c.missing, /Keychain item astrid-oauth-client-secret/);
});

test('a Keychain lookup that throws reads as missing, never crashes the tick', () => {
  const c = astridOAuthCredentials({ webDir: '/w', env: {}, readFile: file('ASTRID_OAUTH_CLIENT_ID=id\n'), readKeychain: () => { throw new Error('locked'); } });
  assert.match(c.missing, /ASTRID_OAUTH_CLIENT_SECRET/);
});
