import { readdir, readFile } from 'node:fs/promises';

/** The pictures the docs use, straight from docs/images. */
export const getStaticPaths = async () => (await readdir('../docs/images')).map(name => ({ params: { name } }));
export const GET = async ({ params }: { params: { name: string } }) => new Response(new Uint8Array(await readFile(`../docs/images/${params.name}`)));
