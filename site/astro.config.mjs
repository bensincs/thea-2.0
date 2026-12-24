import { defineConfig } from 'astro/config';

// GitHub Pages says where the site lives. A custom domain needs no change here.
export default defineConfig({
  // GitHub says http until a new domain has its certificate. The install command must never use that.
  site: process.env.SITE_ORIGIN?.replace(/^http:/, 'https:') || 'http://localhost:4321',
  base: process.env.SITE_BASE || '/',
  trailingSlash: 'always',
  devToolbar: { enabled: false },
  markdown: { shikiConfig: { theme: 'github-dark-default' } },
});
