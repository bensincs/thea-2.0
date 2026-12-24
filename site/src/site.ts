/** Set by GitHub when it builds the site, so a fork or a move needs no edits. */
export const repository = `https://github.com/${process.env.GITHUB_REPOSITORY || 'OWNER/REPO'}`;
/** Turn one on when its download is really there. */
export const ready = { mac: true, phone: false };
/** Where people ask to try the iPhone app. */
export const testers = 'testflight@theaagent.app';
const base = import.meta.env.BASE_URL.replace(/\/$/, '');
export const to = (path: string) => `${base}/${path.replace(/^\//, '')}`;
export const installer = new URL(to('install.sh'), import.meta.env.SITE).href;
export const command = `curl -fsSL ${installer} | sh`;
