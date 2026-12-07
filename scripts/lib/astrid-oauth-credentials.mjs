// astrid-oauth-credentials.mjs — the Astrid OAuth client pair for the loop's no-session helpers
// (close-built-tasks.mjs, wake-unblocked-tasks.mjs).
//
// Same order as astrid-web's scripts/lib/load-env.ts: an environment variable, then
// astrid-web/.env.local, then — for the secret only — the macOS Keychain item
// astrid-oauth-client-secret (ADEV-643). The Keychain read is astrid-web's own
// scripts/lib/keychain-secret.js, so there is one lookup to keep right. Nothing here prints a
// value: a miss is reported by name and by where it looked.
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const ID = 'ASTRID_OAUTH_CLIENT_ID';
const SECRET = 'ASTRID_OAUTH_CLIENT_SECRET';
const KEYCHAIN_ITEM = 'astrid-oauth-client-secret';

const webKeychain = webDir => () =>
  createRequire(import.meta.url)(path.join(webDir, 'scripts', 'lib', 'keychain-secret.js')).readKeychainSecret(KEYCHAIN_ITEM);

/**
 * @param {{ webDir: string, env?: Record<string, string|undefined>, readFile?: (p: string) => string, readKeychain?: () => string|null }} o
 * @returns {{ clientId?: string, clientSecret?: string, secretSource?: 'env'|'env.local'|'keychain', missing?: string }}
 */
export function astridOAuthCredentials({ webDir, env = process.env, readFile = p => fs.readFileSync(p, 'utf8'), readKeychain = webKeychain(webDir) }) {
  const envPath = path.join(webDir, '.env.local');
  let text = '';
  try { text = readFile(envPath); } catch { /* no file: fall through to the Keychain */ }
  const fromFile = k => (text.match(new RegExp('^' + k + '=(.*)$', 'm')) || [])[1]?.trim().replace(/^["']|["']$/g, '') || undefined;

  const clientId = env[ID] || fromFile(ID);
  let clientSecret = env[SECRET] || undefined;
  let secretSource = clientSecret ? 'env' : undefined;
  if (!clientSecret) { clientSecret = fromFile(SECRET); if (clientSecret) secretSource = 'env.local'; }
  if (!clientSecret) {
    try { clientSecret = readKeychain() || undefined; } catch { clientSecret = undefined; }
    if (clientSecret) secretSource = 'keychain';
  }

  const lacking = [!clientId && ID, !clientSecret && SECRET].filter(Boolean);
  if (lacking.length) {
    return { clientId, clientSecret, missing: `no ${lacking.join(', ')} in the environment, ${envPath} or the Keychain item ${KEYCHAIN_ITEM}` };
  }
  return { clientId, clientSecret, secretSource };
}
