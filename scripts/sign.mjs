// Describes and signs everything in a release folder. Servers and the supervisor refuse a release without it.
//   node scripts/sign.mjs FOLDER KEY_FILE     KEY_FILE holds the private half of KEY in apps/server/src/version.ts
import { createHash, createPrivateKey, createPublicKey, sign } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
const [folder, keyFile] = process.argv.slice(2), root = resolve(import.meta.dirname, '..'), file = name => join(folder, name);
const seed = Buffer.from(readFileSync(keyFile, 'utf8').trim(), 'base64'); if (seed.length !== 32) throw Error('That is not a signing key.');
const key = createPrivateKey({ key: Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), seed]), format: 'der', type: 'pkcs8' });
const code = readFileSync(join(root, 'apps/server/src/version.ts'), 'utf8'), known = process.env.THEA_UPDATE_KEY || code.match(/KEY = "(.+?)"/)[1];
if (Buffer.from(createPublicKey(key).export({ format: 'jwk' }).x, 'base64url').toString('base64') !== known) throw Error('That key is not the one servers trust.');
const version = process.env.THEA_VERSION || JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')).version, commit = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: root, encoding: 'utf8' }).trim();
writeFileSync(file('update.json'), JSON.stringify({ version, commit, api: Number(code.match(/API = (\d+)/)[1]), date: new Date().toISOString() }) + '\n');
const sums = readdirSync(folder).filter(name => !name.startsWith('SHA256SUMS')).sort().map(name => `${createHash('sha256').update(readFileSync(file(name))).digest('hex')}  ${name}\n`).join('');
writeFileSync(file('SHA256SUMS'), sums); writeFileSync(file('SHA256SUMS.sig'), sign(null, Buffer.from(sums), key).toString('base64') + '\n'); console.log(`Signed ${version}`);
