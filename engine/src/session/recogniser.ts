import type { Lang } from "../protocol.js";
import type { SttFactory, SttStream, SttToken } from "../stt/types.js";

export interface RecogniserHooks {
  factory: SttFactory;
  now: () => number;
  keepaliveMs: number;
  /** Audio kept while a stream opens; the oldest frames go first. */
  maxBufferBytes: number;
  /** Tokens from the current stream. Must not throw. */
  onTokens: (tokens: SttToken[]) => void;
  /** The current stream failed, or opening one failed. Must not throw. */
  onDrop: (err: unknown) => void;
  /** The current stream has something for the log: counts and codes, never text. Must not throw. */
  onNote?: (event: string, fields: Record<string, string | number | boolean>) => void;
  /** An unexpected exception in the recogniser's own asynchronous code. Must not throw. */
  fault: (err: unknown) => void;
  /** Registers background work (an open, a close) so the session can wait for it to settle. */
  track: (p: Promise<unknown>) => void;
  /** Whether audio buffered for a failed open is kept for the next one (R40: auto mode yes, push-to-talk no). */
  keepBufferOnFailure: () => boolean;
  /** A stream's close failed; `err` is the reason. Must not throw. */
  closeFailed: (err: unknown) => void;
}

/**
 * The session's one recogniser connection. It opens lazily on audio, buffers audio while opening,
 * keeps an idle stream alive, and forgets a stream once it is closed or has failed: a generation
 * number makes every later callback from an older stream a no-op (task-10 rulings, rule 4).
 */
export class Recogniser {
  private stream: SttStream | undefined;
  private opening = false;
  private gen = 0;
  private buffer: Buffer[] = [];
  private buffered = 0;
  private lastSentAt = 0;
  private finalizePending = false;

  constructor(private readonly h: RecogniserHooks, private languages: [Lang, Lang]) {}

  /** Takes effect at the next open. */
  setLanguages(languages: [Lang, Lang]): void { this.languages = languages; }

  audio(pcm: Buffer): void {
    if (this.stream !== undefined) {
      this.stream.sendAudio(pcm);
      this.lastSentAt = this.h.now();
      return;
    }
    this.buffer.push(pcm);
    this.buffered += pcm.length;
    while (this.buffered > this.h.maxBufferBytes && this.buffer.length > 1) this.buffered -= this.buffer.shift()?.length ?? 0;
    if (!this.opening) this.open();
  }

  /** Ends what is being heard now. A release while the stream still opens is applied once it is open. */
  finalize(): void {
    if (this.stream !== undefined) this.stream.finalize();
    else if (this.opening) this.finalizePending = true;
  }

  /** Called every second: a keepalive once no audio went to an open stream for keepaliveMs. */
  tick(now: number): void {
    if (this.stream !== undefined && now - this.lastSentAt >= this.h.keepaliveMs) {
      this.stream.keepAlive();
      this.lastSentAt = now;
    }
  }

  /** Closes the stream (or the one being opened) and discards buffered audio. Never rejects. */
  close(): Promise<void> {
    this.gen++;
    this.opening = false;
    this.buffer = [];
    this.buffered = 0;
    this.finalizePending = false;
    const s = this.stream;
    this.stream = undefined;
    return s === undefined ? Promise.resolve() : this.closeStream(s);
  }

  private closeStream(s: SttStream): Promise<void> {
    let p: Promise<void>;
    try { p = s.close().catch(e => this.h.closeFailed(e)); } catch (e) { this.h.closeFailed(e); p = Promise.resolve(); }
    this.h.track(p);
    return p;
  }

  private open(): void {
    this.opening = true;
    const gen = this.gen;
    let p: Promise<SttStream>;
    try { p = this.h.factory({ languages: [this.languages[0], this.languages[1]] }); } catch (e) { p = Promise.reject(e); }
    this.h.track(p.then(s => this.opened(gen, s), e => this.openFailed(gen, e)));
  }

  private opened(gen: number, s: SttStream): void {
    try {
      if (gen !== this.gen) { void this.closeStream(s); return; }
      this.opening = false;
      this.stream = s;
      s.onTokens(tokens => { if (gen === this.gen) this.h.onTokens(tokens); });
      s.onError(e => { if (gen === this.gen) this.failed(e); });
      s.onNote?.((event, fields) => { if (gen === this.gen) this.h.onNote?.(event, fields); });
      const frames = this.buffer;
      this.buffer = [];
      this.buffered = 0;
      for (const f of frames) s.sendAudio(f);
      this.lastSentAt = this.h.now();
      if (this.finalizePending) {
        this.finalizePending = false;
        s.finalize();
      }
    } catch (e) {
      this.h.fault(e);
    }
  }

  private openFailed(gen: number, e: unknown): void {
    if (gen !== this.gen) return;
    this.opening = false;
    this.finalizePending = false;
    // R40: in auto mode the audio of a failed attempt is speech in progress: it stays (bounded as
    // ever) and the silent reopen sends it first. In push-to-talk it belongs to a press that is
    // over, and must not be glued to the next one.
    let keep = false;
    try { keep = this.h.keepBufferOnFailure(); } catch { /* discard */ }
    if (!keep) {
      this.buffer = [];
      this.buffered = 0;
    }
    this.h.onDrop(e);
  }

  private failed(e: unknown): void {
    try {
      const s = this.stream;
      this.stream = undefined;
      this.gen++;
      this.finalizePending = false;
      if (s !== undefined) void this.closeStream(s);
    } catch (err) {
      this.h.fault(err);
      return;
    }
    this.h.onDrop(e);
  }
}
