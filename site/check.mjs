// Every link, picture and #section inside the built site must exist. Links to this repository must be real files.
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
const dist = join(import.meta.dirname, 'dist'), base = (process.env.SITE_BASE || '').replace(/\/$/, ''), repository = `https://github.com/${process.env.GITHUB_REPOSITORY || 'OWNER/REPO'}/`, bad = [];
const pages = readdirSync(dist, { recursive: true }).filter(name => name.endsWith('.html')), html = name => readFileSync(join(dist, name), 'utf8');
for (const page of pages) for (const [, url] of html(page).matchAll(/(?:href|src|srcset|poster)="([^"]+)"/g)) {
  if (url.startsWith(repository)) { const file = url.slice(repository.length).match(/^(?:blob|edit)\/main\/([^#]+)/)?.[1]; if (file && !existsSync(join(import.meta.dirname, '..', file))) bad.push(`${page}: ${url}`); continue; }
  if (/^(https?:|mailto:|data:)/.test(url)) continue;
  const [path, part] = url.split('#'), inside = path ? path.startsWith(base + '/') && path.slice(base.length) : '/' + page; let file = inside && join(dist, inside);
  if (file && existsSync(file) && statSync(file).isDirectory()) file = join(file, 'index.html');
  if (!file || !existsSync(file)) bad.push(`${page}: ${url}`); else if (part && !readFileSync(file, 'utf8').includes(`id="${part}"`)) bad.push(`${page}: no section ${url}`);
}
if (bad.length) { console.error('Broken links:\n' + bad.join('\n')); process.exit(1); }
console.log(`${pages.length} pages, every link works.`);
