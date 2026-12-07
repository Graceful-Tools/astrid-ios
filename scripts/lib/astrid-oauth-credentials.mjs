// astrid-oauth-credentials.mjs — the Astrid OAuth client pair for the loop's no-session helpers
// (close-built-tasks.mjs, wake-unblocked-tasks.mjs, fixall-permission-hook.mjs).
//
// Same order as astrid-web's scripts/lib/load-env.ts: astrid-web/.env.local first (load-env
// loads it with override: true, because a stale `export` in ~/.zshrc once beat the right value
// and every call failed with invalid_client), then the environment, then — for the secret only —
// the macOS Keychain item astrid-oauth-client-secret (ADEV-643). The Keychain read is
// astrid-web's own scripts/lib/keychain-secret.js, so there is one lookup to keep right. Nothing
// here prints a value: a miss is reported by name and by where it looked.
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const ID = 'ASTRID_OAUTH_CLIENT_ID';
const SECRET = 'ASTRID_OAUTH_CLIENT_SECRET';
const KEYCHAIN_ITEM = 'astrid-oauth-client-secret';

const webKeychain = webDir => () => {
  const helper = path.join(webDir, 'scripts', 'lib', 'keychain-secret.js');
  if (!fs.existsSync(helper)) throw new Error(`astrid-web's Keychain helper is missing (${helper})`);
  return createRequire(import.meta.url)(helper).readKeychainSecret(KEYCHAIN_ITEM);
};

/**
 * @param {{ webDir: string, env?: Record<string, string|undefined>, readFile?: (p: string) => string, readKeychain?: () => string|null }} o
 * @returns {{ clientId?: string, clientSecret?: string, secretSource?: 'env.local'|'env'|'keychain', missing?: string }}
 */
export function astridOAuthCredentials({ webDir: rawWebDir, env = process.env, readFile = p => fs.readFileSync(p, 'utf8'), readKeychain }) {
  // Absolute, so the file read and the require resolve the same folder from any cwd.
  const webDir = path.resolve(rawWebDir);
  const lookupKeychain = readKeychain ?? webKeychain(webDir);
  const envPath = path.join(webDir, '.env.local');
  let text = '';
  try { text = readFile(envPath); } catch { /* no file: fall through */ }
  const fromFile = k => (text.match(new RegExp('^' + k + '=(.*)$', 'm')) || [])[1]?.trim().replace(/^["']|["']$/g, '') || undefined;

  const clientId = fromFile(ID) || env[ID] || undefined;
  let clientSecret = fromFile(SECRET);
  let secretSource = clientSecret ? 'env.local' : undefined;
  if (!clientSecret && env[SECRET]) { clientSecret = env[SECRET]; secretSource = 'env'; }
  let keychainProblem = '';
  if (!clientSecret) {
    try { clientSecret = lookupKeychain() || undefined; } catch (e) { keychainProblem = ` (${e.message})`; }
    if (clientSecret) secretSource = 'keychain';
  }

  const lacking = [!clientId && ID, !clientSecret && SECRET].filter(Boolean);
  if (lacking.length) {
    return {
      clientId, clientSecret,
      missing: `no ${lacking.join(', ')} in ${envPath}, the environment or the Keychain item ${KEYCHAIN_ITEM}${keychainProblem}`,
    };
  }
  return { clientId, clientSecret, secretSource };
}
