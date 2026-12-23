// Lines spoken by people in the film. `node demos/voices.mjs ask` voices Maya and Tom for a real call;
// after the call, `use` puts Thea's own recorded answers where the narrator tool looks for them.
import { createHash } from 'node:crypto'; import { execFileSync } from 'node:child_process'; import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path'; import { pathToFileURL } from 'node:url';
const skill = path.join(os.homedir(), '.agents/skills/narrated-demo/scripts/lib/speech.mjs'), dir = process.argv[3] || '/tmp/thea-voices', cache = path.join(os.homedir(), '.cache/narrated-demo/narration');
export const VOICES = { maya: 'en-GB-Ada:DragonHDLatestNeural', tom: 'en-GB-Ollie:DragonHDLatestNeural', thea: 'en-US-Ava:DragonHDLatestNeural' };
export const ASK = {
  hello: ['maya', 'Hi Thea. Could you introduce yourself, in one sentence?'], jobs: ['maya', 'Morning Thea. How are my jobs doing?'], refunds: ['maya', 'Leave the refunds out, please.'], printer: ['maya', 'And remind me to call the printer at four.'],
  glaze: ['maya', 'What would be a good name for a deep blue glaze?'], remember: ['maya', 'Remember that I prefer morning meetings.'], draw: ['maya', 'Can you draw how an order moves through the shop?'],
  chat: ['tom', "I think we should open the shop on the ninth. The photos are nearly done, and I can finish the last ones on Monday."], named: ['tom', 'Thea, how do you say "blue mug" in Italian? We want it for the tourist labels.'],
};
const wav = file => ['-f', 's16le', '-ar', '48000', '-ac', '1', '-i', file];
if (process.argv[2] === 'ask') {
  const { synthesise } = await import(pathToFileURL(skill)); const config = JSON.parse(fs.readFileSync(path.join(os.homedir(), '.config/narrated-demo/config.json'))); fs.mkdirSync(dir, { recursive: true });
  for (const [name, [who, text]] of Object.entries(ASK)) { await synthesise(config, { text, voice: VOICES[who], rate: '0%' }, `${dir}/${name}.mp3`); execFileSync('ffmpeg', ['-y', '-v', 'error', '-i', `${dir}/${name}.mp3`, '-ar', '48000', '-ac', '1', '-f', 's16le', `${dir}/${name}.pcm`]); console.log(name); }
}
/** Trimmed of silence, and as loud as the narrator. */
export function use(name, say) {
  const line = { text: say.trim(), voice: VOICES.thea, rate: '0%' }, file = path.join(cache, createHash('sha256').update(JSON.stringify(line)).digest('hex').slice(0, 16) + '.mp3');
  execFileSync('ffmpeg', ['-y', '-v', 'error', ...wav(`${dir}/${name}.answer.pcm`), '-af', 'silenceremove=start_periods=1:start_threshold=-45dB,areverse,silenceremove=start_periods=1:start_threshold=-45dB,areverse,loudnorm=I=-19:TP=-2', '-ar', '48000', '-b:a', '192k', file]); return file;
}
if (process.argv[2] === 'use') for (const [name, say] of JSON.parse(fs.readFileSync(process.argv[4]))) console.log(name, use(name, say));
