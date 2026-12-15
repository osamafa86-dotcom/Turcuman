import type { Lang } from "../protocol.js";

export interface SttToken { text: string; isFinal: boolean; language?: string; confidence?: number; endpoint?: boolean }
export interface SttStream {
  sendAudio(pcm: Buffer): void; finalize(): void; keepAlive(): void; close(): Promise<void>;
  onTokens(cb: (tokens: SttToken[]) => void): void;
  /**
   * R96: A failure that happens before a listener is registered is kept and delivered once when
   * `onError` is called — on a microtask, never from inside the `onError` call itself, and never after `close()`.
   */
  onError(cb: (e: Error) => void): void;
}
export type SttFactory = (cfg: { languages: [Lang, Lang] }) => Promise<SttStream>;

/** Speech-to-text vendor failure. The message never carries the key, the vendor's error text or a transcript. */
export class SttError extends Error {
  /** HTTP status of a refused handshake. */
  status?: number;
  code?: string;
  /** WebSocket close code of a stream that closed unexpectedly. */
  closeCode?: number;
  detail?: string;
  constructor(message: string, opts: { status?: number; code?: string; closeCode?: number; detail?: string; cause?: unknown } = {}) {
    super(message, opts.cause === undefined ? undefined : { cause: opts.cause });
    this.name = "SttError";
    if (opts.status !== undefined) this.status = opts.status;
    if (opts.code !== undefined) this.code = opts.code;
    if (opts.closeCode !== undefined) this.closeCode = opts.closeCode;
    if (opts.detail !== undefined) this.detail = opts.detail;
  }
}
