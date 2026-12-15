import type { Lang } from "../protocol.js";
import { SttError, type SttFactory, type SttStream, type SttToken } from "./types.js";

/** Scripted recogniser for tests: the test pushes tokens and failures, the stream records what it was sent. */
export class ScriptedStt implements SttStream {
  audioBytes = 0;
  finalized = 0;
  keepAlives = 0;
  closed = false;
  private tokensCb?: (tokens: SttToken[]) => void;
  private errorCb?: (e: Error) => void;
  private failed = false;

  constructor(readonly languages: [Lang, Lang]) {}

  sendAudio(pcm: Buffer): void { this.audioBytes += pcm.length; }
  finalize(): void { this.finalized++; }
  keepAlive(): void { this.keepAlives++; }
  async close(): Promise<void> { this.closed = true; }
  onTokens(cb: (tokens: SttToken[]) => void): void { this.tokensCb = cb; }
  onError(cb: (e: Error) => void): void { this.errorCb = cb; }

  emit(tokens: SttToken[]): void {
    if (this.closed) return;
    this.tokensCb?.(tokens);
  }
  fail(e: Error): void {
    if (this.failed) return;
    this.failed = true;
    this.errorCb?.(e);
  }
}

export function scriptedFactory(opts: { failConnect?: number } = {}): { factory: SttFactory; streams: ScriptedStt[] } {
  const streams: ScriptedStt[] = [];
  let toFail = opts.failConnect ?? 0;
  const factory: SttFactory = async cfg => {
    if (toFail > 0) { toFail--; throw new SttError("stt connect failed"); }
    const s = new ScriptedStt(cfg.languages);
    streams.push(s);
    return s;
  };
  return { factory, streams };
}
