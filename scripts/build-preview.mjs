import { cp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const output = path.join(root, 'dist');
const authorizedUrl = 'https://hysbhtdjasgpcieutyeg.supabase.co';

function fail(message) {
  console.error(`Preview build failed: ${message}`);
  process.exit(1);
}

const url = process.env.SUPABASE_URL?.trim();
const publishableKey = process.env.SUPABASE_PUBLISHABLE_KEY?.trim();

if (!url) fail('SUPABASE_URL is required.');
if (url !== authorizedUrl) fail('SUPABASE_URL must target the authorized test project.');
if (!publishableKey) fail('SUPABASE_PUBLISHABLE_KEY is required.');
if (/^sb_secret_/i.test(publishableKey)) fail('SUPABASE_PUBLISHABLE_KEY must be a public key.');

// Older Supabase anon keys are JWTs. Reject service-role JWTs if one is supplied by mistake.
if (publishableKey.split('.').length === 3) {
  try {
    const payload = JSON.parse(Buffer.from(publishableKey.split('.')[1], 'base64url').toString('utf8'));
    if (payload.role === 'service_role') fail('SUPABASE_PUBLISHABLE_KEY must be a public key.');
  } catch (error) {
    if (error?.message?.startsWith('Preview build failed:')) throw error;
    fail('SUPABASE_PUBLISHABLE_KEY is not a valid public key.');
  }
}

const html = await readFile(path.join(root, 'index.html'), 'utf8');
const configScript = '<script src="./fk-supabase-config.js"></script>';
if (!html.includes(configScript)) fail('index.html is missing the Supabase config script before its bootstrap.');
if (html.indexOf(configScript) > html.indexOf('<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"></script>')) {
  fail('Supabase config must load before the Supabase bootstrap.');
}

await rm(output, { recursive: true, force: true });
await mkdir(output, { recursive: true });
await cp(path.join(root, 'index.html'), path.join(output, 'index.html'));
await cp(path.join(root, 'assets'), path.join(output, 'assets'), { recursive: true });
await writeFile(
  path.join(output, 'fk-supabase-config.js'),
  `window.FK_SUPABASE_CONFIG=Object.freeze(${JSON.stringify({ url, anonKey: publishableKey })});\n`,
  { encoding: 'utf8', flag: 'wx' },
);
