import { execFileSync } from 'node:child_process';
import fs from 'node:fs';

const PATTERNS = [
  ['private key', /-----BEGIN (?:RSA |EC |OPENSSH |PGP )?PRIVATE KEY-----/],
  ['OpenAI/Stripe style key', /\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}\b|\bsk-[A-Za-z0-9]{32,}\b/],
  ['AWS access key', /\bAKIA[0-9A-Z]{16}\b/],
  ['GitHub token', /\bgh[pousr]_[A-Za-z0-9]{36,}\b/],
  ['Google API key', /\bAIza[0-9A-Za-z_-]{35}\b/],
  ['JWT', /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/],
];
const ALLOWED_PATHS = [/^supabase\/config\.toml$/, /pnpm-lock\.yaml$/, /^tools\/security\//];
const BLOCKED_FILES = [/(^|\/)\.env(\..+)?$/, /\.(pem|p12|keystore|jks)$/, /google-services\.json$/, /GoogleService-Info\.plist$/];

const files = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard'], { encoding: 'utf8' }).split('\0').filter(Boolean);
const findings = [];
for (const f of files) {
  if (!fs.existsSync(f)) continue;
  if (BLOCKED_FILES.some((r) => r.test(f)) && !/\.env\.example$/.test(f)) findings.push(`${f}: forbidden file type`);
  if (ALLOWED_PATHS.some((r) => r.test(f)) || /\.(png|jpg|jpeg|webp|ico|woff2?)$/i.test(f)) continue;
  const text = fs.readFileSync(f, 'utf8');
  for (const [name, re] of PATTERNS) if (re.test(text)) findings.push(`${f}: possible ${name}`);
}
if (findings.length) {
  console.error(findings.join('\n'));
  process.exit(1);
}
console.log(`secret scan ok (${files.length} files)`);
