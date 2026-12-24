import { readFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import { docs, installer, repository, to } from './site';

const folder = new URL('../../docs/', import.meta.url);
/** Links that work on GitHub, turned into ones that work here. */
function relink(text: string) {
  const link = (url: string) => {
    if (/^(https?:|#|mailto:)/.test(url)) return url;
    const page = url.match(/^([a-z-]+)\.md(#.*)?$/);
    if (page && page[1]! in docs) return to(`docs/${page[1]}/`) + (page[2] || '');
    if (url.startsWith('images/')) return to(`docs/${url}`);
    return `${repository}/blob/main/${new URL(url, 'file:///docs/').pathname.slice(1)}`;
  };
  return text.replace(/\]\(([^)\s]+)\)/g, (_, url) => `](${link(url)})`).replace(/(src|srcset)="([^"]+)"/g, (_, name, url) => `${name}="${link(url)}"`)
    .replaceAll('https://github.com/OWNER/REPO/releases/latest/download/install.sh', installer).replaceAll('https://github.com/OWNER/REPO', repository);
}
export const collections = {
  docs: defineCollection({
    schema: z.object({ title: z.string() }),
    loader: {
      name: 'repository-docs',
      async load({ store, renderMarkdown, parseData, watcher, logger }) {
        const read = async () => {
          store.clear();
          for (const file of (await readdir(folder)).filter(name => name.endsWith('.md'))) {
            const id = file.slice(0, -3); if (!(id in docs)) throw new Error(`docs/${file} is not listed in site/src/site.ts.`);
            const text = await readFile(new URL(file, folder), 'utf8'), title = text.match(/^# (.+)$/m)![1]!;
            store.set({ id, data: await parseData({ id, data: { title } }), rendered: await renderMarkdown(relink(text.replace(/^# .+\n/m, ''))) });
          }
        };
        await read(); watcher?.add(fileURLToPath(folder));
        watcher?.on('change', path => { if (path.startsWith(fileURLToPath(folder))) void read().then(() => logger.info('Docs reloaded')); });
      },
    },
  }),
};
