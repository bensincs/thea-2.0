import { defineConfig } from 'astro/config';

// GitHub Pages says where the site lives. A custom domain needs no change here.
export default defineConfig({
  site: process.env.SITE_ORIGIN || 'http://localhost:4321',
  base: process.env.SITE_BASE || '/',
  trailingSlash: 'always',
  devToolbar: { enabled: false },
  markdown: { shikiConfig: { theme: 'github-dark-default' } },
});
