import { readFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import { repository, to } from './site';

const folder = new URL('../docs/', import.meta.url);
/** Links in the docs point at files, so they work on GitHub too. Here they become pages. */
function relink(text: string, pages: string[]) {
  const link = (url: string) => {
    if (/^(https?:|#|mailto:)/.test(url)) return url;
    if (url === '../src/pages/install.astro') return to('install/');
    const page = url.match(/^([a-z-]+)\.md(#.*)?$/);
    if (page && pages.includes(page[1]!)) return to(`docs/${page[1]}/`) + (page[2] || '');
    if (url.startsWith('images/')) return to(`docs/${url}`);
    return `${repository}/blob/main/${new URL(url, 'file:///site/docs/').pathname.slice(1)}`;
  };
  return text.replaceAll('https://github.com/OWNER/REPO', repository).replace(/\]\(([^)\s]+)\)/g, (_, url) => `](${link(url)})`).replace(/(src|srcset)="([^"]+)"/g, (_, name, url) => `${name}="${link(url)}"`);
}
export const collections = {
  docs: defineCollection({
    schema: z.object({ title: z.string(), about: z.string(), order: z.coerce.number() }),
    loader: {
      name: 'docs',
      async load({ store, renderMarkdown, parseData, watcher }) {
        const read = async () => {
          const pages = (await readdir(folder)).filter(name => name.endsWith('.md')).map(name => name.slice(0, -3)); store.clear();
          for (const id of pages) {
            const [, top, text] = (await readFile(new URL(id + '.md', folder), 'utf8')).match(/^---\n([\s\S]*?)\n---\n([\s\S]*)$/) || []; if (!top || !text) throw new Error(`site/docs/${id}.md needs a title, about and order at the top.`);
            const data = Object.fromEntries(top.split('\n').map(line => [line.slice(0, line.indexOf(':')), line.slice(line.indexOf(':') + 1).trim()]));
            store.set({ id, data: await parseData({ id, data }), rendered: await renderMarkdown(relink(text, pages)) });
          }
        };
        await read(); watcher?.add(fileURLToPath(folder)); watcher?.on('change', path => { if (path.startsWith(fileURLToPath(folder))) void read(); });
      },
    },
  }),
};
