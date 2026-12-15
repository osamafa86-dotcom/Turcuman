import { TtsError, type Tts, type TtsRequest } from "./types.js";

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

/**
 * Test speech with scripted failures: SilentTts audio, but a request whose text is a key of `failures`
 * throws TtsError("tts http 500") after that many chunks (0: before any audio; a number beyond the
 * text's chunk count: once its audio has run out). Every request is recorded in `requests`.
 * `failures` is read at call time, so a test may add entries after construction.
 */
export class ScriptedTts implements Tts {
  readonly requests: TtsRequest[] = [];
  private readonly silent: SilentTts;

  constructor(readonly failures: Record<string, number> = {}, msPerChar = 60) {
    this.silent = new SilentTts(msPerChar);
  }

  async *synthesize(req: TtsRequest, signal: AbortSignal): AsyncGenerator<Buffer> {
    this.requests.push({ ...req });
    const failAt = Object.hasOwn(this.failures, req.text) ? this.failures[req.text] : undefined;
    const fail = (): TtsError => new TtsError("tts http 500", { status: 500 });
    if (failAt !== undefined && failAt <= 0) {
      await Promise.resolve();
      if (signal.aborted) return;
      throw fail();
    }
    let sent = 0;
    for await (const chunk of this.silent.synthesize(req, signal)) {
      yield chunk;
      sent++;
      if (failAt !== undefined && sent >= failAt) throw fail();
    }
    if (failAt !== undefined && !signal.aborted) throw fail();
  }
}
