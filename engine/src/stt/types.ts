import type { Lang } from "../protocol.js";

export interface SttToken { text: string; isFinal: boolean; language?: string; confidence?: number; endpoint?: boolean }
export interface SttStream {
  sendAudio(pcm: Buffer): void; finalize(): void; keepAlive(): void; close(): Promise<void>;
  onTokens(cb: (tokens: SttToken[]) => void): void; onError(cb: (e: Error) => void): void;
}
export type SttFactory = (cfg: { languages: [Lang, Lang] }) => Promise<SttStream>;

/** Speech-to-text vendor failure. The message never carries the key, the vendor's error text or a transcript. */
export class SttError extends Error {
  status?: number;
  code?: string;
  detail?: string;
  constructor(message: string, opts: { status?: number; code?: string; detail?: string; cause?: unknown } = {}) {
    super(message, opts.cause === undefined ? undefined : { cause: opts.cause });
    this.name = "SttError";
    if (opts.status !== undefined) this.status = opts.status;
    if (opts.code !== undefined) this.code = opts.code;
    if (opts.detail !== undefined) this.detail = opts.detail;
  }
}
