/** Set by GitHub when it builds the site, so a fork or a move needs no edits. */
export const repository = `https://github.com/${process.env.GITHUB_REPOSITORY || 'OWNER/REPO'}`;
/** Turn one on when its download is really there. */
export const ready = { mac: false, phone: false };
const base = import.meta.env.BASE_URL.replace(/\/$/, '');
export const to = (path: string) => `${base}/${path.replace(/^\//, '')}`;
export const installer = new URL(to('install.sh'), import.meta.env.SITE).href;
export const command = `curl -fsSL ${installer} | sh`;
/** The docs, in reading order. They are the same files GitHub shows, in docs/. */
export const docs: Record<string, { name: string; about: string }> = {
  setup: { name: 'Set her up', about: 'Installing Thea’s server, her voice, Tailscale, WhatsApp, backups and every setting.' },
  apps: { name: 'The apps', about: 'What each page of the Mac app is for, and the iPhone app.' },
  meetings: { name: 'Meetings and camera', about: 'How Thea joins Teams and Zoom, and appears on your webcam.' },
  'how-it-works': { name: 'How she works', about: 'What happens from the moment you speak, and the rules Thea follows.' },
  'self-updates': { name: 'Changing herself', about: 'How Thea can change her own code, and what stops a bad change.' },
  azure: { name: 'Azure', about: 'Everything Thea has in Azure, and how to change it.' },
  development: { name: 'Developing', about: 'Checks, live probes and releases.' },
};
