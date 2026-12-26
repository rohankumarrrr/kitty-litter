import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const recording = path.join(path.dirname(fileURLToPath(import.meta.url)), 'fixtures/snapshot-frames.json');

export const recorded = JSON.parse(fs.readFileSync(recording, 'utf8'));
export const scenes = recorded.whole.map((scene) => scene.name);
export const TOLD = 'everything is said';
export const LESS = 'the same rows say less';

export function wholeFrame(scene, epoch = 'recorded') {
  return { ...recorded.whole.find((frame) => frame.name === scene).frame, epoch };
}

export function deltaFrame(from, to, epoch = 'recorded', base = 0) {
  return { ...recorded.deltas.find((frame) => frame.from === from && frame.to === to).frame, epoch, base, revision: base + 1 };
}
