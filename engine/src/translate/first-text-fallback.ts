import { TranslationError, type TranslateRequest, type Translator } from "./types.js";

type Outcome = { kind: "next"; result: IteratorResult<string> } | { kind: "error"; error: unknown } | { kind: "timeout" } | { kind: "abort" };

/**
 * Runs `primary`; when it has produced no text after `firstTextMs`, or fails (a refusal excepted)
 * or ends empty before any text, runs `fallback` instead. Once the primary has yielded text it
 * is the only translator: its later error propagates as it is. Whatever the primary does after
 * the switch is ignored.
 */
export class FirstTextFallback implements Translator {
  constructor(
    private readonly primary: Translator,
    private readonly fallback: Translator,
    private readonly firstTextMs: number,
    private readonly onFallback: (reason: "slow" | "failed") => void,
  ) {}

  async *translate(req: TranslateRequest, signal: AbortSignal): AsyncGenerator<string> {
    if (signal.aborted) return;
    // The primary's own signal: it aborts with the caller's, or when this wrapper gives up on it.
    const primarySignal = new AbortController();
    const abortPrimary = (): void => primarySignal.abort();
    signal.addEventListener("abort", abortPrimary, { once: true });
    let timer: ReturnType<typeof setTimeout> | undefined;
    let reason: "slow" | "failed";
    try {
      const timeout = new Promise<Outcome>(resolve => { timer = setTimeout(() => resolve({ kind: "timeout" }), this.firstTextMs); });
      const abort = new Promise<Outcome>(resolve => {
        signal.addEventListener("abort", () => resolve({ kind: "abort" }), { once: true });
      });
      const it = this.primary.translate(req, primarySignal.signal)[Symbol.asyncIterator]();
      for (;;) {
        // Settles with an outcome, never rejects: a rejection that arrives after the switch is swallowed here.
        const next = it.next().then<Outcome, Outcome>(result => ({ kind: "next", result }), error => ({ kind: "error", error }));
        const outcome = await Promise.race([next, timeout, abort]);
        if (outcome.kind === "abort" || signal.aborted) return;
        if (outcome.kind === "timeout") { reason = "slow"; break; }
        if (outcome.kind === "error") {
          if (outcome.error instanceof TranslationError && outcome.error.code === "translation_declined") throw outcome.error;
          reason = "failed";
          break;
        }
        if (outcome.result.done) { reason = "failed"; break; }
        if (outcome.result.value === "") continue;
        // First text: the primary keeps the translation; the rest of its stream is passed on.
        clearTimeout(timer);
        yield outcome.result.value;
        for (;;) {
          const rest = await it.next();
          if (rest.done) return;
          yield rest.value;
        }
      }
    } finally {
      clearTimeout(timer);
      signal.removeEventListener("abort", abortPrimary);
      primarySignal.abort();
    }
    if (signal.aborted) return;
    this.onFallback(reason);
    yield* this.fallback.translate(req, signal);
  }
}
