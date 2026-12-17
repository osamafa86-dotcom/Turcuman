import type { Lang, VoiceKind } from "../protocol.js";
import type { Tts, TtsRequest } from "../tts/types.js";

/** How the speech ended; a failure carries the vendor's error (for its status number in the log). */
export type SpeechOutcome = { outcome: "done" | "stopped" } | { outcome: "failed"; error: unknown };

/** Wraps an exception thrown by the caller's sink, so it is not mistaken for a speech failure. */
class SinkError {
  constructor(readonly cause: unknown) {}
}

/**
 * Synthesises `sentences` in order, each with the previous one as `previousText`. Voice and rate
 * are read at every call, so a config change applies from the next sentence (rule 14). Only
 * even-length PCM is passed on: a stray byte waits for the next chunk of the same sentence and is
 * dropped at its end. Ends "stopped" once `stopped()` is true, and "failed" with the error on the
 * first vendor failure (the remaining sentences are skipped). An exception from `onPcm` propagates as is.
 */
export async function speakInOrder(o: {
  tts: Tts;
  sentences: string[];
  lang: Lang;
  signal: AbortSignal;
  settings: () => { voice: VoiceKind; rate: number };
  stopped: () => boolean;
  onPcm: (pcm: Buffer) => void;
}): Promise<SpeechOutcome> {
  let previous: string | undefined;
  const stopped: SpeechOutcome = { outcome: "stopped" };
  for (const text of o.sentences) {
    if (o.stopped()) return stopped;
    const req: TtsRequest = { text, lang: o.lang, ...o.settings() };
    if (previous !== undefined) req.previousText = previous;
    try {
      let carry: Buffer = Buffer.alloc(0);
      for await (const chunk of o.tts.synthesize(req, o.signal)) {
        if (o.stopped()) return stopped;
        const data = carry.length === 0 ? chunk : Buffer.concat([carry, chunk]);
        const even = data.length - (data.length % 2);
        carry = data.subarray(even);
        if (even === 0) continue;
        try { o.onPcm(data.subarray(0, even)); } catch (e) { throw new SinkError(e); }
      }
    } catch (e) {
      if (e instanceof SinkError) throw e.cause;
      return o.stopped() ? stopped : { outcome: "failed", error: e };
    }
    previous = text;
  }
  return o.stopped() ? stopped : { outcome: "done" };
}
