// node demos/use-voices.mjs FOLDER: puts Thea's own recorded answers where the narrator tool looks for them.
import path from 'node:path'; import spec from './thea.demo.mjs'; import { use } from './voices.mjs';
const named = { 'her-hello': 'hello', 'room-captions': 'hello', 'her-glaze': 'glaze', 'room-her': 'named' };
for (const step of spec.steps.filter(step => step.speaker === 'thea')) { const shot = path.basename(step.clip.file, '.mp4'), name = named[shot] ?? shot.replace('pop-', ''); use(name, step.say); console.log(name, '→', step.say.slice(0, 60)); }
