// Builds the server downloads for Linux, x64 and arm64, into .local/release. Nothing is published.
//   node scripts/release.mjs [--arch x64|arm64] [--draft: uncommitted changes too]
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const NODE = '26.13.0', VIKUNJA = '2.9.1';
// From nodejs.org's SHASUMS256.txt and Vikunja's own GitHub release.
const SUMS = {
  x64: { node: '5848553868b402d3fabb5b09270649977780a390f832155721025a08b5104455', vikunja: '9c937b7dc63fcf2edecd1ca5ef95cfa70655580e98228205e16c17f9f4019186' },
  arm64: { node: '439e9c438acdf6a6ffe47418da709153d66c4bed812e30a473faacb107dd2791', vikunja: 'de992579d02043d9500ea6b1b330fc2b2e63ee73646e683b2785e8bee25c7689' },
};
const root = resolve(import.meta.dirname, '..'), out = join(root, '.local/release'), cache = join(root, '.local/cache/release'), draft = process.argv.includes('--draft');
const only = process.argv.includes('--arch') ? [process.argv[process.argv.indexOf('--arch') + 1]] : Object.keys(SUMS);
const run = (cwd, command, args, env = {}) => { const done = spawnSync(command, args, { cwd, stdio: ['ignore', 'pipe', 'inherit'], encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: { ...process.env, ...env } }); if (done.status !== 0) throw Error(`${command} ${args.slice(0, 3).join(' ')} failed.\n${(done.stdout || '').slice(-3000)}`); return done.stdout; };
const sha256 = file => createHash('sha256').update(readFileSync(file)).digest('hex');
async function fetched(url, sum) {
  mkdirSync(cache, { recursive: true }); const file = join(cache, url.split('/').pop());
  if (!existsSync(file) || sha256(file) !== sum) { console.log('Downloading ' + url); const response = await fetch(url); if (!response.ok) throw Error(`${url}: ${response.status}`); writeFileSync(file, Buffer.from(await response.arrayBuffer())); }
  if (sha256(file) !== sum) { rmSync(file); throw Error(`${url} is not the file that was expected.`); } return file;
}
if (!draft && run(root, 'git', ['status', '--porcelain']).trim()) throw Error('Commit first, or use --draft.');
const { version } = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')), commit = run(root, 'git', ['rev-parse', 'HEAD']).trim(), date = run(root, 'git', ['show', '-s', '--format=%cI', 'HEAD']).trim();
if (process.env.GITHUB_REF_TYPE === 'tag' && process.env.GITHUB_REF_NAME !== 'v' + version) throw Error(`The tag is ${process.env.GITHUB_REF_NAME}, but package.json says ${version}.`);
const downloads = process.env.THEA_RELEASES || (process.env.GITHUB_REPOSITORY ? `https://github.com/${process.env.GITHUB_REPOSITORY}/releases` : '');

const work = mkdtempSync(join(tmpdir(), 'thea-release-')), source = join(work, 'source'), yarn = args => run(source, 'npx', ['--yes', '@yarnpkg/cli-dist@4.19.0', ...args]);
try {
  mkdirSync(source); const files = run(root, 'git', ['ls-files', '-z', ...(draft ? ['--cached', '--others', '--exclude-standard'] : [])]).split('\0').filter(name => name && existsSync(join(root, name)));
  for (const name of files) cpSync(join(root, name), join(source, name));
  console.log(`Building ${version}…`); yarn(['install', '--immutable']); yarn(['build']); yarn(['workspaces', 'focus', '--production', '@thea/server', '@thea/worker-extension']);
  for (const name of ['voice', 'backup']) run(source, 'az', ['bicep', 'build', '--file', `deploy/azure/${name}.bicep`, '--outfile', `deploy/azure/${name}.json`]);
  const modules = join(source, 'node_modules');
  for (const name of readdirSync(modules, { recursive: true })) if (/\.(map|d\.[cm]?ts)$/.test(name) || /\/prebuilds\/(win32|darwin)-/.test(name)) rmSync(join(modules, name), { force: true, recursive: true });
  rmSync(out, { recursive: true, force: true }); mkdirSync(out, { recursive: true });
  for (const arch of only) {
    const name = `thea-server-${version}-linux-${arch}`, app = join(work, name), take = path => cpSync(join(source, path), join(app, path), { recursive: true, verbatimSymlinks: true });
    mkdirSync(app); for (const path of ['LICENSE', 'node_modules', 'deploy/azure/voice.json', 'deploy/azure/backup.json', 'apps/server/assets']) take(path);
    for (const part of ['apps/server', 'pi-extensions/worker', ...readdirSync(join(source, 'packages')).map(part => 'packages/' + part)]) { take(part + '/package.json'); if (part !== 'packages/tailnet') take(part + '/dist'); }
    run(join(source, 'packages/tailnet'), 'go', ['build', '-trimpath', '-ldflags=-s -w', '-o', join(app, 'packages/tailnet/dist/thea-tunnel'), './tunnel'], { CGO_ENABLED: '0', GOOS: 'linux', GOARCH: arch === 'x64' ? 'amd64' : arch });
    const node = `node-v${NODE}-linux-${arch}`; mkdirSync(join(app, 'node'));
    run(join(app, 'node'), 'tar', ['-xzf', await fetched(`https://nodejs.org/dist/v${NODE}/${node}.tar.gz`, SUMS[arch].node), '--strip-components=1', `${node}/bin/node`, `${node}/LICENSE`]);
    const board = `vikunja-v${VIKUNJA}-linux-${arch === 'x64' ? 'amd64' : arch}`; mkdirSync(join(app, 'tools'));
    run(join(app, 'tools'), 'unzip', ['-q', await fetched(`https://github.com/go-vikunja/vikunja/releases/download/v${VIKUNJA}/${board}-full.zip`, SUMS[arch].vikunja), board]); renameSync(join(app, 'tools', board), join(app, 'tools/vikunja'));
    const { workspaces: _, scripts: __, devDependencies: ___, ...about } = JSON.parse(readFileSync(join(source, 'package.json'), 'utf8')); writeFileSync(join(app, 'package.json'), JSON.stringify(about, null, 2) + '\n');
    writeFileSync(join(app, 'release.json'), JSON.stringify({ version, commit, ...(downloads ? { downloads } : {}) }, null, 2) + '\n');
    writeFileSync(join(app, 'THIRD-PARTY.md'), `# Other people's software in this download\n\n- Node.js ${NODE}: \`node/LICENSE\`. https://nodejs.org\n- Vikunja ${VIKUNJA}, unchanged, a separate program under AGPL-3.0. Source: https://github.com/go-vikunja/vikunja/tree/v${VIKUNJA}\n- Tailscale, inside \`packages/tailnet/dist/thea-tunnel\`, under BSD-3-Clause. https://github.com/tailscale/tailscale\n- Everything in \`node_modules\`, each with its own licence file.\n`);
    mkdirSync(join(app, 'bin')); const here = '#!/bin/sh\nroot=$(dirname "$(dirname "$(readlink -f "$0")")")\n';
    writeFileSync(join(app, 'bin/thea'), here + 'exec "$root/node/bin/node" "$root/apps/server/dist/cli.js" "$@"\n', { mode: 0o755 });
    writeFileSync(join(app, 'bin/pi'), here + 'exec "$root/node/bin/node" "$root/node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js" "$@"\n', { mode: 0o755 });
    run(work, 'tar', ['--sort=name', '--owner=0', '--group=0', '--numeric-owner', '--mode=u+rwX,go+rX,go-w', `--mtime=${date}`, '-I', 'gzip -9n', '-cf', join(out, name + '.tar.gz'), name]); rmSync(app, { recursive: true });
    console.log(`${name}.tar.gz ${(statSync(join(out, name + '.tar.gz')).size / 1e6).toFixed(0)} MB`);
  }
  writeFileSync(join(out, 'install.sh'), readFileSync(join(root, 'deploy/install.sh'), 'utf8').replace('@RELEASES@', downloads || 'http://127.0.0.1:8099'), { mode: 0o755 });
  writeFileSync(join(out, 'SHA256SUMS'), readdirSync(out).filter(name => name !== 'SHA256SUMS').sort().map(name => `${sha256(join(out, name))}  ${name}\n`).join(''));
} finally { rmSync(work, { recursive: true, force: true }); }
