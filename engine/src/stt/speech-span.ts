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
/** 300 ms before newer speech go with that speech. */
const NEXT_LEAD_BYTES = 9_600;

/** A frame's level: its largest absolute sample. */
function frameLevel(pcm: Buffer, at: number): number {
  let level = 0;
  for (let i = at; i < at + FRAME_BYTES; i += 2) level = Math.max(level, Math.abs(pcm.readInt16LE(i)));
  return level;
}

/** A stretch of speech, in frames: from its first voiced frame to its last. */
interface Stretch { first: number; last: number }

/** Every stretch in order. A run of too few voiced frames is a click and gives none. */
function stretches(voiced: boolean[]): Stretch[] {
  const out: Stretch[] = [];
  let run: (Stretch & { count: number }) | undefined;
  const close = (): void => { if (run !== undefined && run.count >= MIN_VOICED_FRAMES) out.push({ first: run.first, last: run.last }); };
  voiced.forEach((v, i) => {
    if (!v) return;
    if (run !== undefined && i - run.last <= GAP_FRAMES) {
      run.last = i;
      run.count++;
    } else {
      close();
      run = { first: i, last: i, count: 1 };
    }
  });
  close();
  return out;
}

/**
 * What to do with `pcm` (16 kHz, 16-bit little-endian, mono) after an empty commit. `again` is the part to
 * hear again: the last stretch of speech that has ended, from 1.5 s before it. When speech has started again
 * since, `again` stops 300 ms before that newer speech, and `later` is the rest: it belongs to the next
 * utterance. When there is nothing to hear again, why: `pcm` holds no speech, or only speech that is still running.
 */
export function speechSpan(pcm: Buffer): { again: Buffer; later: Buffer } | "no_speech" | "still_running" {
  const levels: number[] = [];
  for (let at = 0; at + FRAME_BYTES <= pcm.length; at += FRAME_BYTES) levels.push(frameLevel(pcm, at));
  const threshold = Math.max(MIN_LEVEL, VOICED_SHARE * levels.reduce((a, b) => Math.max(a, b), 0));
  const found = stretches(levels.map(l => l >= threshold));
  const last = found.at(-1);
  if (last === undefined) return "no_speech";
  const ended = levels.length - 1 - last.last >= GAP_FRAMES;
  const lost = ended ? last : found.at(-2);
  if (lost === undefined) return "still_running";
  const from = Math.max(0, lost.first * FRAME_BYTES - LEAD_BYTES);
  const to = ended ? pcm.length : last.first * FRAME_BYTES - NEXT_LEAD_BYTES;
  return { again: pcm.subarray(from, to), later: pcm.subarray(to) };
}
