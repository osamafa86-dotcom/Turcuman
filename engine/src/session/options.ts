type Fields = Record<string, string | number | boolean>;

const MARKERS = /[⟦⟧]/gu;

/**
 * The alternatives for one flagged word (spec §4; task-10 rulings, rules 7 and 12). They are
 * requested as soon as the utterance is final and sent once its translation's outcome is out:
 * right then if they are ready, else on arrival. Only the first two usable ones are sent; fewer
 * than two, or a failure, sends nothing and is only logged. After cancel() (keep, fix, pause, the
 * end of the session) the request is aborted and nothing is ever sent.
 */
export class FlagOptions {
  private readonly ctl = new AbortController();
  private options: [string, string] | undefined;
  private released = false;
  private finished = false;

  constructor(private readonly o: {
    flag: number;
    request: (signal: AbortSignal) => Promise<string[]>;
    send: (flag: number, options: [string, string]) => void;
    /** Logs an event about this word; ids and counts only. */
    log: (event: string, fields: Fields) => void;
    /** Registers the request so the session can wait for it to settle. */
    track: (p: Promise<unknown>) => void;
    /** Runs a callback so that an exception cannot escape. */
    guard: (fn: () => void) => void;
  }) {
    let p: Promise<string[]>;
    try { p = o.request(this.ctl.signal); } catch (e) { p = Promise.reject(e); }
    o.track(p.then(
      options => o.guard(() => this.arrived(options)),
      () => o.guard(() => { if (!this.ctl.signal.aborted) o.log("alternatives_failed", {}); }),
    ));
  }

  /** The translation's outcome went out (`translated`, or its error): options may follow now. */
  release(): void {
    this.released = true;
    this.flush();
  }

  cancel(): void {
    this.finished = true;
    this.ctl.abort();
  }

  private arrived(options: string[]): void {
    if (this.finished) return;
    // Marker characters never reach a client, whatever the provider returns.
    const usable = options.map(s => s.replace(MARKERS, "").trim()).filter(s => s !== "");
    const [a, b] = usable;
    if (a === undefined || b === undefined) { this.o.log("alternatives_short", { count: usable.length }); return; }
    this.options = [a, b];
    this.flush();
  }

  private flush(): void {
    if (this.finished || !this.released || this.options === undefined) return;
    this.finished = true;
    this.o.send(this.o.flag, this.options);
  }
}
