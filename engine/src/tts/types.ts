import type { Lang, VoiceKind } from "../protocol.js";

export interface TtsRequest {
  text: string;
  lang: Lang;
  voice: VoiceKind;
  rate: number;
  previousText?: string;
}

/** Yields PCM s16le mono 24 kHz audio; every chunk has an even length. */
export interface Tts {
  synthesize(req: TtsRequest, signal: AbortSignal): AsyncIterable<Buffer>;
}

/** Speech vendor failure. The message never carries the response body or the text. */
export class TtsError extends Error {
  readonly status?: number;
  constructor(message: string, opts: { status?: number; cause?: unknown } = {}) {
    super(message, opts.cause === undefined ? undefined : { cause: opts.cause });
    this.name = "TtsError";
    if (opts.status !== undefined) this.status = opts.status;
  }
}
