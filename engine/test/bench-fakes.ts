import type { ClaudeClient } from "../bench/cost.js";
import type { AlternativesMessage, TranslationStream } from "../src/translate/claude.js";

// Test doubles shared by the bench tests. Offline only.

/** A 440 Hz tone, 24 kHz s16le mono. */
export function tone(seconds: number): Buffer {
  const n = Math.round(seconds * 24000);
  const b = Buffer.alloc(n * 2);
  for (let i = 0; i < n; i++) b.writeInt16LE(Math.round(8000 * Math.sin((2 * Math.PI * 440 * i) / 24000)), i * 2);
  return b;
}

// ---------------------------------------------------------------------------------------------
// A Claude client double: streams typed like the SDK's raw events, with usage.
// ---------------------------------------------------------------------------------------------

type StreamEvent = TranslationStream extends AsyncIterable<infer E> ? E : never;
export interface FakeReply {
  deltas?: string[];
  inTok?: number;
  outTok?: number;
  iterations?: { model: string; input_tokens: number; output_tokens: number }[];
  /** Throw this many events into the stream (1: right after message_start). */
  breakAfter?: number;
  /** Throw before any event, as an HTTP error does. */
  httpError?: boolean;
  stopReason?: "end_turn" | "refusal";
  options?: string[];
}

export function streamEvents(r: FakeReply): StreamEvent[] {
  const ev: unknown[] = [
    { type: "message_start", message: { id: "m", type: "message", role: "assistant", model: "x", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: r.inTok ?? 500, output_tokens: 1, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 } } },
    { type: "content_block_start", index: 0, content_block: { type: "text", text: "", citations: null } },
    ...(r.deltas ?? ["x"]).map(text => ({ type: "content_block_delta", index: 0, delta: { type: "text_delta", text } })),
    { type: "content_block_stop", index: 0 },
    { type: "message_delta", delta: { stop_reason: r.stopReason ?? "end_turn", stop_sequence: null }, usage: { output_tokens: r.outTok ?? 300, iterations: r.iterations ?? null } },
    { type: "message_stop" },
  ];
  return ev as StreamEvent[];
}

class FakeStream implements TranslationStream {
  aborted = false;
  constructor(private readonly r: FakeReply) {}
  async *[Symbol.asyncIterator](): AsyncGenerator<StreamEvent> {
    if (this.r.httpError === true) throw new Error("http 529");
    let i = 0;
    for (const e of streamEvents(this.r)) {
      if (this.r.breakAfter !== undefined && i++ >= this.r.breakAfter) throw new Error("socket closed");
      await Promise.resolve();
      if (this.aborted) return;
      yield e;
    }
  }
  finalMessage(): Promise<{ stop_reason: "end_turn" | "refusal" }> {
    return Promise.resolve({ stop_reason: this.r.stopReason ?? "end_turn" });
  }
  abort(): void { this.aborted = true; }
}

/** `reply` sees the request body; the last user message is the source (translation) or the word prompt (alternatives). */
export function fakeClaude(reply: (body: { model: string; messages: { content: unknown }[] } & Record<string, unknown>) => FakeReply) {
  const calls: Record<string, unknown>[] = [];
  const open = (body: object): TranslationStream => {
    calls.push({ ...body });
    return new FakeStream(reply(body as never));
  };
  const create = async (body: object): Promise<AlternativesMessage> => {
    calls.push({ ...body });
    const r = reply(body as never);
    if (r.httpError === true) throw new Error("http 529");
    return {
      stop_reason: r.stopReason ?? "end_turn",
      content: [{ type: "text", text: JSON.stringify({ options: r.options ?? ["a", "b"] }), citations: null }],
      usage: { input_tokens: r.inTok ?? 200, output_tokens: r.outTok ?? 50, iterations: r.iterations ?? null },
    } as AlternativesMessage;
  };
  const client: ClaudeClient & { calls: typeof calls } = {
    calls,
    messages: { stream: open, create },
    beta: { messages: { stream: open, create } },
  };
  return client;
}
