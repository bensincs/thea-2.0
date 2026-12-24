import { readFile } from 'node:fs/promises';
import { repository } from '../site';

/** The same installer that comes with each release, which finds the latest one. */
export const GET = async () => new Response((await readFile('../deploy/install.sh', 'utf8')).replace('@RELEASES@', `${repository}/releases`));
