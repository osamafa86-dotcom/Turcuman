import type { Lang, Who } from "../protocol.js";

/** One earlier utterance and its translation; context may run in either direction. */
export interface Exchange { who: Who; source: string; target: string }

/** `source` may mark an uncertain word as ⟦word⟧; the translation then marks its rendering the same way. */
export interface TranslateRequest { from: Lang; to: Lang; source: string; context: Exchange[] }

export type TranslationErrorCode = "translation_failed" | "translation_declined";

export class TranslationError extends Error {
  constructor(readonly code: TranslationErrorCode, options?: ErrorOptions) {
    super(code, options);
    this.name = "TranslationError";
  }
}

export interface Translator {
  /** Yields translation text deltas. Ends quietly when `signal` aborts; throws TranslationError otherwise. */
  translate(req: TranslateRequest, signal: AbortSignal): AsyncIterable<string>;
}
