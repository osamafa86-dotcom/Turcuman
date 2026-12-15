import type { Tts, TtsRequest } from "./types.js";

const CHUNK_BYTES = 4800; // 100 ms at 24 kHz s16le mono

/** Test speech: deterministic zero-filled audio, `msPerChar` of audio per character. */
export class SilentTts implements Tts {
  constructor(private readonly msPerChar = 60) {}

  async *synthesize(req: TtsRequest, signal: AbortSignal): AsyncGenerator<Buffer> {
    let left = Math.round(req.text.length * this.msPerChar * 24) * 2;
    while (left > 0) {
      await Promise.resolve();
      if (signal.aborted) return;
      const n = Math.min(CHUNK_BYTES, left);
      left -= n;
      yield Buffer.alloc(n);
    }
  }
}
