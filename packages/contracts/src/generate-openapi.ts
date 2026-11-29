import fs from 'node:fs';
import { buildOpenApi } from './registry.js';

const out = new URL('../../../openapi/openapi.json', import.meta.url);
fs.mkdirSync(new URL('./', out), { recursive: true });
fs.writeFileSync(out, JSON.stringify(buildOpenApi(), null, 2) + '\n');
console.log('wrote openapi/openapi.json');
