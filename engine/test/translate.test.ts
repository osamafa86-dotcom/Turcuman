import Anthropic from "@anthropic-ai/sdk";
import type { BetaMessageStreamParams } from "@anthropic-ai/sdk/resources/beta/messages/messages";
import { loadConfig } from "../src/config.js";
import { TranslationError, type Exchange, type TranslateRequest } from "../src/translate/types.js";
import { buildMessages, buildSystemPrompt } from "../src/translate/prompt.js";
import { ClaudeTranslator, type TranslationStream, type TranslatorClient } from "../src/translate/claude.js";
import { ScriptedTranslator } from "../src/translate/fake.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

const SECRETS = {
  TRANSLATION_VENDOR: "claude", SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f",
};
const cfg = loadConfig(SECRETS);
const req: TranslateRequest = { from: "ar", to: "tr", source: "اليوم بعد ⟦العصر⟧", context: [] };

async function drain(it: AsyncIterable<string>): Promise<string[]> {
  const out: string[] = [];
  for await (const d of it) out.push(d);
  return out;
}

async function rejection(p: Promise<unknown>): Promise<unknown> {
  try {
    await p;
  } catch (e) {
    return e;
  }
  throw new Error("expected a rejection");
}

// ---------------------------------------------------------------------------
// Test double for the SDK client. It imitates the part of the SDK's
// MessageStream / BetaMessageStream that ClaudeTranslator uses: async
// iteration over raw stream events typed as in @anthropic-ai/sdk, finalMessage()
// and abort(). As in the SDK, abort() rejects a pending read with
// APIUserAbortError and makes finalMessage() reject; events already received
// before abort() are still handed out by the iterator, then it ends; an
// iterator return() aborts the stream; an error ends the stream and
// finalMessage() rejects with it.
// ---------------------------------------------------------------------------

type Kind = "messages" | "beta";
type StreamEvent = Anthropic.MessageStreamEvent | Anthropic.Beta.BetaRawMessageStreamEvent;

interface FakeOptions {
  deltas: string[];
  stopReason: Anthropic.Beta.BetaStopReason | null;
  /** Throw `error` once this many text deltas have been delivered (0: before any event, like an HTTP error). */
  fail?: { afterDeltas: number; error: Error };
  /** Stop delivering after this many text deltas until the stream is aborted. */
  hangAfterDeltas?: number;
  /** Beta path only: a server-side fallback switch after this many text deltas. */
  fallbackAfterDeltas?: number;
  /** Events already received (buffered) when abort() is called; the iterator still hands them out. */
  bufferedOnAbort?: number;
}

const fallbackBlock: Anthropic.Beta.BetaFallbackBlock = {
  type: "fallback", from: { model: "claude-opus-5-5" }, to: { model: "claude-opus-5" }, trigger: { type: "refusal", category: null },
};
const ids = { id: "msg_fake", type: "message", role: "assistant", model: "claude-opus-5-5", container: null, diagnostics: null, stop_details: null, stop_sequence: null } as const;
const tokens = { cache_creation_input_tokens: 0, cache_read_input_tokens: 0, input_tokens: 10, output_tokens: 5, output_tokens_details: null, server_tool_use: null };

function build(kind: Kind, o: FakeOptions) {
  // Content-block events have the same shape in both namespaces; a fallback block exists only in beta.
  const blocks: StreamEvent[] = [{ type: "content_block_start", index: 0, content_block: { type: "text", text: "", citations: null } }];
  const segments: (string | "fallback")[] = [""];
  const afterDelta: number[] = [0];
  let index = 0;
  o.deltas.forEach((delta, i) => {
    if (kind === "beta" && o.fallbackAfterDeltas === i) {
      blocks.push({ type: "content_block_stop", index });
      blocks.push({ type: "content_block_start", index: index + 1, content_block: fallbackBlock });
      blocks.push({ type: "content_block_stop", index: index + 1 });
      index += 2;
      blocks.push({ type: "content_block_start", index, content_block: { type: "text", text: "", citations: null } });
      segments.push("fallback", "");
    }
    blocks.push({ type: "content_block_delta", index, delta: { type: "text_delta", text: delta } });
    segments[segments.length - 1] += delta;
    afterDelta.push(1 + blocks.length);   // one message_start precedes the blocks
  });
  blocks.push({ type: "content_block_stop", index });

  let events: StreamEvent[];
  let final: Anthropic.Message | Anthropic.Beta.BetaMessage;
  if (kind === "beta") {
    const usage: Anthropic.Beta.BetaUsage = { ...tokens, cache_creation: null, fallback_credit: null, inference_geo: null, iterations: null, service_tier: "standard", speed: "standard" };
    const message = (content: Anthropic.Beta.BetaContentBlock[], stop_reason: Anthropic.Beta.BetaStopReason | null): Anthropic.Beta.BetaMessage =>
      ({ ...ids, context_management: null, content, stop_reason, usage });
    events = [
      { type: "message_start", message: message([], null) },
      ...blocks,
      { type: "message_delta", context_management: null, delta: { container: null, stop_details: null, stop_reason: o.stopReason, stop_sequence: null }, usage: { ...tokens, fallback_credit: null, iterations: null } },
      { type: "message_stop" },
    ];
    final = message(segments.map(s => s === "fallback" ? fallbackBlock : { type: "text", text: s, citations: null }), o.stopReason);
  } else {
    const stopReason = o.stopReason;
    if (stopReason === "compaction") throw new Error("compaction is a beta-only stop reason");
    const usage: Anthropic.Usage = { ...tokens, cache_creation: null, inference_geo: null, service_tier: "standard", speed: "standard" };
    const message = (content: Anthropic.ContentBlock[], stop_reason: Anthropic.StopReason | null): Anthropic.Message =>
      ({ ...ids, content, stop_reason, usage });
    events = [
      { type: "message_start", message: message([], null) },
      ...blocks,
      { type: "message_delta", delta: { container: null, stop_details: null, stop_reason: stopReason, stop_sequence: null }, usage: tokens },
      { type: "message_stop" },
    ];
    final = message([{ type: "text", text: segments.join(""), citations: null }], stopReason);
  }
  return { events, final, failAt: o.fail && afterDelta[o.fail.afterDeltas], hangAt: o.hangAfterDeltas === undefined ? undefined : afterDelta[o.hangAfterDeltas] };
}

class FakeStream implements TranslationStream {
  abortCalls = 0;
  private aborted = false;
  private failed = false;
  private pos = 0;
  private deliverUntil = 0;
  private hangAt: number | undefined;
  private rejectPending: ((e: unknown) => void) | undefined;

  constructor(
    private readonly b: ReturnType<typeof build>,
    private readonly o: FakeOptions,
  ) {
    this.hangAt = b.hangAt;
  }

  abort(): void {
    this.abortCalls++;
    if (this.aborted) return;
    this.aborted = true;
    if (this.rejectPending) {
      this.rejectPending(new Anthropic.APIUserAbortError());
      this.rejectPending = undefined;
    } else {
      this.deliverUntil = this.pos + (this.o.bufferedOnAbort ?? 0);
    }
  }

  [Symbol.asyncIterator](): AsyncIterator<StreamEvent> {
    return {
      next: async (): Promise<IteratorResult<StreamEvent>> => {
        await Promise.resolve();
        if (this.failed || (this.aborted && this.pos >= this.deliverUntil)) return { value: undefined, done: true };
        if (!this.aborted && this.pos === this.hangAt) {
          this.hangAt = undefined;
          await new Promise<never>((_, reject) => { this.rejectPending = reject; });
        }
        if (this.pos === this.b.failAt) {
          this.failed = true;
          throw this.o.fail?.error;
        }
        const event = this.b.events[this.pos++];
        return event === undefined ? { value: undefined, done: true } : { value: event, done: false };
      },
      return: async (): Promise<IteratorResult<StreamEvent>> => {
        this.abort();
        return { value: undefined, done: true };
      },
    };
  }

  async finalMessage(): Promise<Anthropic.Message | Anthropic.Beta.BetaMessage> {
    await Promise.resolve();
    if (this.aborted) throw new Anthropic.APIUserAbortError();
    if (this.failed) throw this.o.fail?.error;
    return this.b.final;
  }
}

function fakeAnthropic(o: FakeOptions) {
  const fake = {
    calls: 0,
    lastKind: undefined as Kind | undefined,
    lastRequest: undefined as Record<string, unknown> | undefined,
    lastStream: undefined as FakeStream | undefined,
    messages: { stream: (body: Anthropic.MessageStreamParams) => open("messages", body) },
    beta: { messages: { stream: (body: BetaMessageStreamParams) => open("beta", body) } },
  };
  function open(kind: Kind, body: object): FakeStream {
    const b = build(kind, o);
    fake.calls++;
    fake.lastKind = kind;
    fake.lastRequest = { ...body };
    fake.lastStream = new FakeStream(b, o);
    return fake.lastStream;
  }
  return fake satisfies TranslatorClient;
}

// ---------------------------------------------------------------------------
// prompt
// ---------------------------------------------------------------------------

test("system prompt states the pair and the rules", () => {
  const p = buildSystemPrompt("ar", "tr");
  for (const s of ["Arabic", "Turkish", "⟦", "⟧", "only the translation"]) expect(p).toContain(s);
});

const L1 = "- Translate everything the person said, every sentence and every detail, in the same order; never drop, shorten or summarise anything.";
const L2 = "- Write the Arabic as a fluent native speaker would say it aloud in this situation: clear, everyday Modern Standard Arabic that sounds spoken, not written, and that any Arab understands. Never use dialect words, even when the other person speaks dialect.";
const L3_TR = "- Rebuild each sentence in natural Arabic word order and idiom instead of following the Turkish structure (for example \"-e kadar\" before a deadline is قبل or بحلول, not حتى), and avoid stiff or bookish words.";
const L3_EN = "- Rebuild each sentence in natural Arabic word order and idiom instead of following the English structure, and avoid stiff or bookish words.";
const L4_TR = "- The Turkish polite \"siz\" to one person is respect, not plural: address one person in the singular, in the masculine unless the conversation shows the listener is a woman.";
const L4 = "- Address one person in the singular, in the masculine unless the conversation shows the listener is a woman.";
const L5 = "- Say clock times the way Arabic speakers say them (14.30 → الثانية والنصف بعد الظهر); keep amounts, prices and percentages as the speaker said them.";
const L6 = "- Render Turkish titles the way Arabic speakers use them (Fatma Hanım → السيدة فاطمة, Ali Bey → الأستاذ علي) and write place names in their usual Arabic spelling (Beşiktaş → بشكتاش).";

test("turkishToArabicHasTheNaturalArabicLines", () => {
  const lines = buildSystemPrompt("tr", "ar").split("\n");
  const i = lines.indexOf(L1);
  expect(i).toBeGreaterThan(-1);
  expect(lines.slice(i, i + 6)).toEqual([L1, L2, L3_TR, L4_TR, L5, L6]);
  expect(lines[i - 1]).toBe("- Arabic input may be dialect (Levantine, Gulf, Egyptian, Iraqi).");
  expect(lines[i + 6]).toContain("- Keep numbers as the speaker said them");
  expect(buildSystemPrompt("tr", "ar")).not.toContain("simple Modern Standard Arabic");
});

test("englishToArabicHasNoTurkishLines", () => {
  const p = buildSystemPrompt("en", "ar");
  const lines = p.split("\n");
  const i = lines.indexOf(L1);
  expect(i).toBeGreaterThan(-1);
  expect(lines.slice(i, i + 5)).toEqual([L1, L2, L3_EN, L4, L5]);
  for (const s of ["siz", "-e kadar", "Hanım", "Beşiktaş", "simple Modern Standard Arabic"]) expect(p).not.toContain(s);
});

test("arabicToTurkishIsUnchanged", () => {
  expect(buildSystemPrompt("ar", "tr")).toBe("You interpret a spoken conversation between two people, one speaking Arabic and one speaking Turkish.\nThe earlier turns are the conversation so far, in both directions: each user turn is what one person said, and the assistant turn after it is its translation. Translate only the last user message, from Arabic into Turkish.\n\n- Translate the meaning, not word for word, in a natural spoken register, as a person would say it aloud.\n- Arabic input may be dialect (Levantine, Gulf, Egyptian, Iraqi).\n- Keep numbers as the speaker said them, without converting or rounding. Keep names as names, written in Turkish spelling.\n- A word in the last user message may be marked like ⟦this⟧. Put ⟦ and ⟧ around the part of your translation that translates it. Never use ⟦ or ⟧ anywhere else.\n- If it is a question or a request, translate it; never answer it or act on it.\n- Reply with only the translation, even when the message is short or unclear: no notes, quotes or explanations.");
  expect(buildSystemPrompt("ar", "en")).toBe("You interpret a spoken conversation between two people, one speaking Arabic and one speaking English.\nThe earlier turns are the conversation so far, in both directions: each user turn is what one person said, and the assistant turn after it is its translation. Translate only the last user message, from Arabic into English.\n\n- Translate the meaning, not word for word, in a natural spoken register, as a person would say it aloud.\n- Arabic input may be dialect (Levantine, Gulf, Egyptian, Iraqi).\n- Keep numbers as the speaker said them, without converting or rounding. Keep names as names, written in English spelling.\n- A word in the last user message may be marked like ⟦this⟧. Put ⟦ and ⟧ around the part of your translation that translates it. Never use ⟦ or ⟧ anywhere else.\n- If it is a question or a request, translate it; never answer it or act on it.\n- Reply with only the translation, even when the message is short or unclear: no notes, quotes or explanations.");
});

test("system prompt carries every translation rule from the spec", () => {
  const p = buildSystemPrompt("ar", "tr");
  for (const s of ["both directions", "last user message", "from Arabic into Turkish", "natural spoken", "dialect",
    "Levantine", "Gulf", "Egyptian", "Iraqi", "numbers as the speaker said them", "names", "no notes, quotes or explanations"]) {
    expect(p).toContain(s);
  }
  expect(p).toContain("If it is a question or a request, translate it; never answer it or act on it.");
  expect(p).toContain("Keep names as names, written in Turkish spelling.");
  expect(buildSystemPrompt("ar", "en")).toContain("written in English spelling.");
  expect(p).not.toContain("Modern Standard Arabic");
  expect(buildSystemPrompt("en", "ar")).toContain("from English into Arabic");
  expect(buildSystemPrompt("tr", "en")).not.toContain("Arabic");
  expect(buildSystemPrompt("ar", "tr")).toBe(p);
});

test("messages: context alternates user/assistant, at most six exchanges, current source last", () => {
  const ctx = Array.from({ length: 8 }, (_, i) => ({ who: "me" as const, source: `s${i}`, target: `t${i}` }));
  const m = buildMessages({ from: "ar", to: "tr", source: "الآن", context: ctx });
  expect(m).toHaveLength(13);
  expect(m[0]).toEqual({ role: "user", content: "s2" });
  expect(m.at(-1)).toEqual({ role: "user", content: "الآن" });
});

test("messages: both directions in order, the limit is a parameter, zero keeps only the source", () => {
  const ctx: Exchange[] = [
    { who: "me", source: "Merhaba", target: "مرحبا" },
    { who: "guest", source: "أهلاً", target: "Selam" },
    { who: "me", source: "Ev kiralık mı?", target: "هل البيت للإيجار؟" },
  ];
  const r: TranslateRequest = { from: "ar", to: "tr", source: "نعم", context: ctx };
  expect(buildMessages(r, 2)).toEqual([
    { role: "user", content: "أهلاً" }, { role: "assistant", content: "Selam" },
    { role: "user", content: "Ev kiralık mı?" }, { role: "assistant", content: "هل البيت للإيجار؟" },
    { role: "user", content: "نعم" },
  ]);
  expect(buildMessages(r, 0)).toEqual([{ role: "user", content: "نعم" }]);
  expect(buildMessages(r)).toHaveLength(7);
});

test("messages: markers are stripped from context sources; the current source keeps its own", () => {
  const ctx: Exchange[] = [{ who: "guest", source: "بعد ⟦القصر⟧ ⟧", target: "ikindiden sonra" }];
  const m = buildMessages({ from: "ar", to: "tr", source: "اليوم ⟦العصر⟧", context: ctx });
  expect(m[0]).toEqual({ role: "user", content: "بعد القصر " });
  expect(m.at(-1)).toEqual({ role: "user", content: "اليوم ⟦العصر⟧" });
});

test("messages: an exchange with empty text is left out of the context", () => {
  const ctx: Exchange[] = [
    { who: "me", source: "Merhaba", target: "مرحبا" },
    { who: "guest", source: "أهلاً", target: "" },
  ];
  expect(buildMessages({ from: "tr", to: "ar", source: "Nasılsın?", context: ctx })).toEqual([
    { role: "user", content: "Merhaba" }, { role: "assistant", content: "مرحبا" }, { role: "user", content: "Nasılsın?" },
  ]);
});

// ---------------------------------------------------------------------------
// ClaudeTranslator
// ---------------------------------------------------------------------------

test("a real Anthropic client satisfies the translator's client type", () => {
  const client: TranslatorClient = new Anthropic({ apiKey: "test-key" });
  expect(new ClaudeTranslator(client, cfg)).toBeInstanceOf(ClaudeTranslator);
});

test("ClaudeTranslator streams text deltas and sends the configured request", async () => {
  const client = fakeAnthropic({ deltas: ["Bugün ", "ikindiden"], stopReason: "end_turn" });
  const out = []; for await (const d of new ClaudeTranslator(client, cfg).translate(req, new AbortController().signal)) out.push(d);
  expect(out).toEqual(["Bugün ", "ikindiden"]);
  expect(client.lastRequest).toMatchObject({ model: "claude-opus-5-5", output_config: { effort: "low" } });
  expect(client.lastRequest?.temperature).toBeUndefined();
  expect(client.lastRequest?.thinking).toBeUndefined();
});

test("with fallbacks 'default' the request goes through the beta namespace with server-side fallback", async () => {
  const client = fakeAnthropic({ deltas: ["Tamam"], stopReason: "end_turn" });
  const ctx: Exchange[] = [{ who: "guest", source: "Merhaba", target: "مرحبا" }];
  await drain(new ClaudeTranslator(client, cfg).translate({ ...req, context: ctx }, new AbortController().signal));
  expect(client.lastKind).toBe("beta");
  expect(client.lastRequest).toEqual({
    model: "claude-opus-5-5", max_tokens: 4096, output_config: { effort: "low" },
    system: buildSystemPrompt("ar", "tr"), messages: buildMessages({ ...req, context: ctx }, 6),
    betas: ["server-side-fallback-2026-07-01"], fallbacks: "default",
  });
  expect(client.lastStream?.abortCalls).toBe(0);
});

test("with fallbacks 'none' the request uses the plain messages stream with no betas or fallbacks", async () => {
  const none = loadConfig({ ...SECRETS, TRANSLATION_FALLBACKS: "none", TRANSLATION_EFFORT: "medium" });
  const client = fakeAnthropic({ deltas: ["Tamam"], stopReason: "end_turn" });
  expect(await drain(new ClaudeTranslator(client, none).translate(req, new AbortController().signal))).toEqual(["Tamam"]);
  expect(client.lastKind).toBe("messages");
  expect(client.lastRequest).toEqual({
    model: "claude-opus-5-5", max_tokens: 4096, output_config: { effort: "medium" },
    system: buildSystemPrompt("ar", "tr"), messages: buildMessages(req, 6),
  });
});

test("the context limit comes from the config", async () => {
  const two = loadConfig({ ...SECRETS, CONTEXT_EXCHANGES: "2" });
  const ctx = Array.from({ length: 5 }, (_, i): Exchange => ({ who: "guest", source: `s${i}`, target: `t${i}` }));
  const client = fakeAnthropic({ deltas: ["x"], stopReason: "end_turn" });
  await drain(new ClaudeTranslator(client, two).translate({ ...req, context: ctx }, new AbortController().signal));
  expect(client.lastRequest?.messages).toEqual(buildMessages({ ...req, context: ctx }, 2));
});

test.each([["refusal", "translation_declined"], ["max_tokens", "translation_failed"]] as const)("stop reason %s → %s", async (stopReason, code) => {
  const t = new ClaudeTranslator(fakeAnthropic({ deltas: ["x"], stopReason }), cfg);
  await expect(drain(t.translate(req, new AbortController().signal))).rejects.toMatchObject({ code });
});

test.each(["tool_use", "pause_turn", "compaction", "model_context_window_exceeded", null] as const)("unexpected stop reason %s → translation_failed", async (stopReason) => {
  const t = new ClaudeTranslator(fakeAnthropic({ deltas: ["x"], stopReason }), cfg);
  const e = await rejection(drain(t.translate(req, new AbortController().signal)));
  expect(e).toBeInstanceOf(TranslationError);
  expect(e).toMatchObject({ code: "translation_failed" });
});

test.each(["end_turn", "stop_sequence"] as const)("stop reason %s completes", async (stopReason) => {
  const t = new ClaudeTranslator(fakeAnthropic({ deltas: ["a", "b"], stopReason }), cfg);
  expect(await drain(t.translate(req, new AbortController().signal))).toEqual(["a", "b"]);
});

test("a refusal after partial output yields the partial, then translation_declined", async () => {
  const t = new ClaudeTranslator(fakeAnthropic({ deltas: ["Bugün ", "ikin"], stopReason: "refusal" }), cfg);
  const out: string[] = [];
  const e = await rejection((async () => { for await (const d of t.translate(req, new AbortController().signal)) out.push(d); })());
  expect(out).toEqual(["Bugün ", "ikin"]);
  expect(e).toBeInstanceOf(TranslationError);
  expect(e).toMatchObject({ code: "translation_declined" });
});

test("a mid-stream server-side fallback keeps the partial and continues it", async () => {
  // Skill doc (shared/model-migration.md, refusal section, "Echoing fallback turns back"): on a stream the
  // fallback keeps the declined partial, marks the boundary with a `fallback` block and continues from it.
  const client = fakeAnthropic({ deltas: ["Bugün ", "ikindiden ", "sonra"], stopReason: "end_turn", fallbackAfterDeltas: 1 });
  expect(await drain(new ClaudeTranslator(client, cfg).translate(req, new AbortController().signal)))
    .toEqual(["Bugün ", "ikindiden ", "sonra"]);
});

test("SDK errors map to translation_failed; abort stops the stream quietly", async () => {
  const apiError = new Anthropic.InternalServerError(500, { type: "error" }, "server error", new Headers());
  const t1 = new ClaudeTranslator(fakeAnthropic({ deltas: ["x"], stopReason: "end_turn", fail: { afterDeltas: 0, error: apiError } }), cfg);
  const e1 = await rejection(drain(t1.translate(req, new AbortController().signal)));
  expect(e1).toBeInstanceOf(TranslationError);
  expect(e1).toMatchObject({ code: "translation_failed" });
  expect((e1 as TranslationError).cause).toBe(apiError);

  const dropped = new Anthropic.APIConnectionError({ message: "connection reset" });
  const t2 = new ClaudeTranslator(fakeAnthropic({ deltas: ["Bugün ", "ikindiden"], stopReason: "end_turn", fail: { afterDeltas: 1, error: dropped } }), cfg);
  const out: string[] = [];
  const e2 = await rejection((async () => { for await (const d of t2.translate(req, new AbortController().signal)) out.push(d); })());
  expect(out).toEqual(["Bugün "]);
  expect(e2).toMatchObject({ code: "translation_failed" });
  expect((e2 as TranslationError).cause).toBe(dropped);

  const client = fakeAnthropic({ deltas: ["Bugün ", "ikindiden"], stopReason: "end_turn", hangAfterDeltas: 1 });
  const ac = new AbortController();
  const it = new ClaudeTranslator(client, cfg).translate(req, ac.signal)[Symbol.asyncIterator]();
  expect(await it.next()).toEqual({ value: "Bugün ", done: false });
  const pending = it.next();
  ac.abort();
  expect(await pending).toEqual({ value: undefined, done: true });
  expect(client.lastStream?.abortCalls).toBeGreaterThan(0);
});

test("a thrown error that is not from the SDK also maps to translation_failed", async () => {
  const bad = new SyntaxError("Unexpected token in JSON");
  const t = new ClaudeTranslator(fakeAnthropic({ deltas: ["x"], stopReason: "end_turn", fail: { afterDeltas: 1, error: bad } }), cfg);
  const e = await rejection(drain(t.translate(req, new AbortController().signal)));
  expect(e).toMatchObject({ code: "translation_failed", cause: bad });
});

test("an abort while waiting for the first event ends quietly", async () => {
  const client = fakeAnthropic({ deltas: ["x"], stopReason: "end_turn", hangAfterDeltas: 0 });
  const ac = new AbortController();
  const done = drain(new ClaudeTranslator(client, cfg).translate(req, ac.signal));
  await new Promise(r => setTimeout(r, 0));
  ac.abort();
  expect(await done).toEqual([]);
  expect(client.lastStream?.abortCalls).toBeGreaterThan(0);
});

test("an abort between deltas yields nothing more, even from events the SDK already buffered", async () => {
  const client = fakeAnthropic({ deltas: ["a", "b", "c"], stopReason: "end_turn", bufferedOnAbort: 2 });
  const ac = new AbortController();
  const out: string[] = [];
  for await (const d of new ClaudeTranslator(client, cfg).translate(req, ac.signal)) {
    out.push(d);
    ac.abort();
  }
  expect(out).toEqual(["a"]);
  expect(client.lastStream?.abortCalls).toBeGreaterThan(0);
});

test("an already aborted signal yields nothing and sends no request", async () => {
  const client = fakeAnthropic({ deltas: ["x"], stopReason: "end_turn" });
  const ac = new AbortController();
  ac.abort();
  expect(await drain(new ClaudeTranslator(client, cfg).translate(req, ac.signal))).toEqual([]);
  expect(client.calls).toBe(0);
});

test("a consumer that stops early leaves no request running", async () => {
  const client = fakeAnthropic({ deltas: ["a", "b", "c"], stopReason: "end_turn" });
  for await (const d of new ClaudeTranslator(client, cfg).translate(req, new AbortController().signal)) {
    expect(d).toBe("a");
    break;
  }
  expect(client.lastStream?.abortCalls).toBeGreaterThan(0);
});

// ---------------------------------------------------------------------------
// ScriptedTranslator
// ---------------------------------------------------------------------------

test("ScriptedTranslator yields the scripted deltas for a source", async () => {
  const t = new ScriptedTranslator({ "مرحبا": ["Mer", "haba"] });
  expect(await drain(t.translate({ ...req, source: "مرحبا" }, new AbortController().signal))).toEqual(["Mer", "haba"]);
});

test("ScriptedTranslator throws an Error element at its place in the script", async () => {
  const failure = new TranslationError("translation_failed");
  const t = new ScriptedTranslator({ "مرحبا": ["Mer", "ha", failure, "ba"] });
  const out: string[] = [];
  const e = await rejection((async () => { for await (const d of t.translate({ ...req, source: "مرحبا" }, new AbortController().signal)) out.push(d); })());
  expect(out).toEqual(["Mer", "ha"]);
  expect(e).toBe(failure);
});

test("ScriptedTranslator throws an Error value before any delta", async () => {
  const declined = new TranslationError("translation_declined");
  const t = new ScriptedTranslator({ "مرحبا": declined });
  const out: string[] = [];
  const e = await rejection((async () => { for await (const d of t.translate({ ...req, source: "مرحبا" }, new AbortController().signal)) out.push(d); })());
  expect(out).toEqual([]);
  expect(e).toBe(declined);
});

test("ScriptedTranslator rejects an unknown source without echoing it", async () => {
  const t = new ScriptedTranslator({ "مرحبا": ["Merhaba"] });
  const e = await rejection(drain(t.translate({ ...req, source: "سر" }, new AbortController().signal)));
  expect((e as Error).message).toBe("no script for source");
  await expect(drain(t.translate({ ...req, source: "toString" }, new AbortController().signal))).rejects.toThrow("no script for source");
});

test("ScriptedTranslator honours abort", async () => {
  const t = new ScriptedTranslator({ "مرحبا": ["a", "b", "c"] });
  const ac = new AbortController();
  const out: string[] = [];
  for await (const d of t.translate({ ...req, source: "مرحبا" }, ac.signal)) { out.push(d); ac.abort(); }
  expect(out).toEqual(["a"]);

  const aborted = new AbortController();
  aborted.abort();
  expect(await drain(t.translate({ ...req, source: "مرحبا" }, aborted.signal))).toEqual([]);
});
