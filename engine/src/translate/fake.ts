import type { AlternativesProvider, AlternativesRequest, TranslateRequest, Translator } from "./types.js";

/**
 * Test translator: maps a source text to its deltas. An Error value is thrown before any delta;
 * an Error inside the list is thrown at that point. Deltas arrive one microtask apart.
 */
export class ScriptedTranslator implements Translator {
  constructor(private readonly script: Record<string, (string | Error)[] | Error>) {}

  async *translate(req: TranslateRequest, signal: AbortSignal): AsyncGenerator<string> {
    if (signal.aborted) return;
    const entry = Object.hasOwn(this.script, req.source) ? this.script[req.source] : undefined;
    if (entry === undefined) throw new Error("no script for source");
    if (entry instanceof Error) throw entry;
    for (const item of entry) {
      await Promise.resolve();
      if (signal.aborted) return;
      if (item instanceof Error) throw item;
      yield item;
    }
  }
}

/** Test alternatives provider: maps a word to its scripted list, returned as is (no filtering). */
export class ScriptedAlternatives implements AlternativesProvider {
  constructor(private readonly script: Record<string, string[]>) {}

  async alternatives(req: AlternativesRequest, signal: AbortSignal): Promise<string[]> {
    await Promise.resolve();
    if (signal.aborted) throw new Error("aborted");
    const entry = Object.hasOwn(this.script, req.word) ? this.script[req.word] : undefined;
    if (entry === undefined) throw new Error("no alternatives scripted");
    return [...entry];
  }
}
