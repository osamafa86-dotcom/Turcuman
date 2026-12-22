/** PCM s16le, 16 kHz, mono. A frame is 20 ms. */
const FRAME_BYTES = 640;
/** −40 dBFS: nothing below it is speech. */
const MIN_LEVEL = 328;
/** A frame is voiced from this share of the loudest frame's level. */
const VOICED_SHARE = 0.1;
/** 700 ms of unvoiced frames in a row end the stretch. */
const GAP_FRAMES = 35;
/** A stretch with fewer voiced frames than this (100 ms) is a click, not speech. */
const MIN_VOICED_FRAMES = 5;
/** 1.5 s of audio before the stretch goes with it. */
const LEAD_BYTES = 48_000;

/** A frame's level: its largest absolute sample. */
function frameLevel(pcm: Buffer, at: number): number {
  let level = 0;
  for (let i = at; i < at + FRAME_BYTES; i += 2) level = Math.max(level, Math.abs(pcm.readInt16LE(i)));
  return level;
}

/**
 * The part of `pcm` (16 kHz, 16-bit little-endian, mono) to hear again: from 1.5 s before the last stretch of
 * speech to the end of `pcm`. Null when `pcm` holds no speech.
 */
export function speechSpan(pcm: Buffer): Buffer | null {
  const levels: number[] = [];
  for (let at = 0; at + FRAME_BYTES <= pcm.length; at += FRAME_BYTES) levels.push(frameLevel(pcm, at));
  const top = levels.reduce((a, b) => Math.max(a, b), 0);
  if (top < MIN_LEVEL) return null;
  const threshold = Math.max(MIN_LEVEL, VOICED_SHARE * top);
  // Back from the last voiced frame; the loudest frame is voiced, so there is one.
  let start = levels.findLastIndex(l => l >= threshold);
  let voiced = 0;
  for (let i = start; i >= 0 && start - i <= GAP_FRAMES; i--) {
    if (levels[i]! < threshold) continue;
    start = i;
    voiced++;
  }
  if (voiced < MIN_VOICED_FRAMES) return null;
  return pcm.subarray(Math.max(0, start * FRAME_BYTES - LEAD_BYTES));
}
