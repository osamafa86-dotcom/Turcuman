import {
  ApiError, BlockedReason, FinishReason, GenerateContentResponse, GoogleGenAI, HarmBlockThreshold, HarmCategory,
  type GenerateContentParameters, type Part,
} from "@google/genai";
import { loadConfig } from "../src/config.js";
import { alternativesSystemPrompt, alternativesUserText, OPTIONS_SCHEMA } from "../src/translate/alternatives.js";
import { GeminiAlternatives, GeminiTranslator, type GeminiClient } from "../src/translate/gemini.js";
import { buildMessages, buildSystemPrompt } from "../src/translate/prompt.js";
import { TranslationError, type AlternativesRequest, type Exchange, type TranslateRequest } from "../src/translate/types.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

const ENV = {
  SONIOX_API_KEY: "a", GEMINI_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f",
};
const cfg = loadConfig(ENV);
/** No marker in the source: the marker guard is on. */
const plain: TranslateRequest = { from: "ar", to: "tr", source: "اليوم بعد العصر", context: [] };
/** A marked word in the source: deltas pass through untouched. */
const marked: TranslateRequest = { ...plain, source: "اليوم بعد ⟦العصر⟧" };

const SAFETY_OFF = [
  { category: HarmCategory.HARM_CATEGORY_HARASSMENT, threshold: HarmBlockThreshold.BLOCK_NONE },
  { category: HarmCategory.HARM_CATEGORY_HATE_SPEECH, threshold: HarmBlockThreshold.BLOCK_NONE },
  { category: HarmCategory.HARM_CATEGORY_SEXUALLY_EXPLICIT, threshold: HarmBlockThreshold.BLOCK_NONE },
  { category: HarmCategory.HARM_CATEGORY_DANGEROUS_CONTENT, threshold: HarmBlockThreshold.BLOCK_NONE },
];

async function drain(it: AsyncIterable<string>): Promise<string[]> {
  const out: string[] = [];
  for await (const d of it) out.push(d);
  return out;
}

/** Drains into `out` and returns what the iteration threw (fails if it did not throw). */
async function rejection(it: AsyncIterable<string>, out: string[] = []): Promise<unknown> {
  try {
    for await (const d of it) out.push(d);
  } catch (e) {
    return e;
  }
  throw new Error("expected a rejection");
}

// ---------------------------------------------------------------------------
// Test double for the SDK client. It imitates the part of `GoogleGenAI.models`
// the adapters use, with the SDK's own response class: generateContentStream()
// resolves to an async generator of GenerateContentResponse chunks, and
// generateContent() to one response. As in the SDK, the request's
// config.abortSignal aborts the HTTP request: a pending or later read rejects
// with the DOMException fetch throws ("AbortError").
// ---------------------------------------------------------------------------

interface Chunk { parts?: Part[]; finishReason?: FinishReason; blockReason?: BlockedReason }

/** A text chunk; a finish reason, when given, marks the last chunk. */
const text = (t: string, finishReason?: FinishReason): Chunk => ({ parts: [{ text: t }], finishReason });

function response(c: Chunk): GenerateContentResponse {
  const r = new GenerateContentResponse();
  if (c.blockReason !== undefined) {
    r.promptFeedback = { blockReason: c.blockReason };
    return r;
  }
  r.candidates = [{ content: { role: "model", parts: c.parts ?? [] }, ...(c.finishReason ? { finishReason: c.finishReason } : {}), index: 0 }];
  return r;
}

const abortError = (): DOMException => new DOMException("This operation was aborted", "AbortError");

/** Resolves when `signal` aborts; never otherwise. */
const aborted = (signal: AbortSignal | undefined): Promise<never> =>
  new Promise<never>((_, reject) => signal?.addEventListener("abort", () => reject(abortError()), { once: true }));

interface StreamScript {
  chunks: Chunk[];
  /** generateContentStream() itself rejects (an HTTP error before any chunk). */
  openError?: Error;
  /** The read after this many chunks throws `error`. */
  fail?: { afterChunks: number; error: Error };
  /** The read after this many chunks waits until the request is aborted. */
  hangAfterChunks?: number;
}

interface UnaryScript {
  response?: Chunk;
  error?: Error;
  /** Never answer until the request's signal aborts. */
  hang?: boolean;
}

function fakeGemini(stream: StreamScript, unary: UnaryScript = {}) {
  const fake = {
    calls: 0,
    lastRequest: undefined as GenerateContentParameters | undefined,
    models: {
      generateContentStream: async (params: GenerateContentParameters): Promise<AsyncGenerator<GenerateContentResponse>> => {
        record(params);
        await Promise.resolve();
        if (stream.openError) throw stream.openError;
        const signal = params.config?.abortSignal;
        return (async function* () {
          for (let i = 0; ; i++) {
            await Promise.resolve();
            if (signal?.aborted) throw abortError();
            if (stream.hangAfterChunks === i) await aborted(signal);
            if (stream.fail?.afterChunks === i) throw stream.fail.error;
            const c = stream.chunks[i];
            if (c === undefined) return;
            yield response(c);
          }
        })();
      },
      generateContent: async (params: GenerateContentParameters): Promise<GenerateContentResponse> => {
        record(params);
        await Promise.resolve();
        if (unary.error) throw unary.error;
        if (unary.hang) await aborted(params.config?.abortSignal);
        return response(unary.response ?? text(`{"options":["a","b"]}`, FinishReason.STOP));
      },
    },
  };
  function record(params: GenerateContentParameters): void {
    fake.calls++;
    fake.lastRequest = params;
  }
  return fake satisfies GeminiClient;
}

// ---------------------------------------------------------------------------
// The client seam
// ---------------------------------------------------------------------------

test("a real GoogleGenAI client satisfies the Gemini client type", () => {
  const client: GeminiClient = new GoogleGenAI({ apiKey: "test-key" });
  expect(new GeminiTranslator(client, cfg)).toBeInstanceOf(GeminiTranslator);
  expect(new GeminiAlternatives(client, cfg)).toBeInstanceOf(GeminiAlternatives);
});

// ---------------------------------------------------------------------------
// GeminiTranslator: the request
// ---------------------------------------------------------------------------

test("one streamed request with the system prompt, the mapped turns, the thinking level and safety off", async () => {
  const client = fakeGemini({ chunks: [text("Tamam", FinishReason.STOP)] });
  const ctx: Exchange[] = [
    { who: "guest", source: "Merhaba", target: "مرحبا" },
    { who: "me", source: "⟦أهلاً⟧", target: "Selam" },
  ];
  const r = { ...plain, context: ctx };
  await drain(new GeminiTranslator(client, cfg).translate(r, new AbortController().signal));
  expect(client.calls).toBe(1);
  expect(client.lastRequest).toEqual({
    model: "gemini-3.5-flash-lite",
    contents: [
      { role: "user", parts: [{ text: "Merhaba" }] },
      { role: "model", parts: [{ text: "مرحبا" }] },
      { role: "user", parts: [{ text: "أهلاً" }] },
      { role: "model", parts: [{ text: "Selam" }] },
      { role: "user", parts: [{ text: "اليوم بعد العصر" }] },
    ],
    config: {
      systemInstruction: buildSystemPrompt("ar", "tr"),
      thinkingConfig: { thinkingLevel: "MINIMAL" },
      safetySettings: SAFETY_OFF,
      maxOutputTokens: 2048,
      abortSignal: expect.any(AbortSignal),
      automaticContinuation: false,
    },
  });
  // toEqual above lists every key; these say why the absent ones matter.
  const config = client.lastRequest?.config;
  for (const key of ["temperature", "topP", "topK", "seed", "tools", "responseSchema", "responseJsonSchema", "responseMimeType"] as const) {
    expect(config?.[key], key).toBeUndefined();
  }
  expect(config?.thinkingConfig?.thinkingBudget).toBeUndefined();
  expect(config?.thinkingConfig?.includeThoughts).toBeUndefined();
});

test("the turns are buildMessages turn for turn, with assistant as model, and the context limit comes from the config", async () => {
  const two = loadConfig({ ...ENV, CONTEXT_EXCHANGES: "2" });
  const ctx = Array.from({ length: 5 }, (_, i): Exchange => ({ who: "guest", source: `s${i}`, target: `t${i}` }));
  const client = fakeGemini({ chunks: [text("x", FinishReason.STOP)] });
  await drain(new GeminiTranslator(client, two).translate({ ...plain, context: ctx }, new AbortController().signal));
  const expected = buildMessages({ ...plain, context: ctx }, 2)
    .map(m => ({ role: m.role === "assistant" ? "model" : "user", parts: [{ text: m.content }] }));
  expect(client.lastRequest?.contents).toEqual(expected);
  expect(expected).toHaveLength(5);
});

test.each([["minimal", "MINIMAL"], ["low", "LOW"], ["medium", "MEDIUM"], ["high", "HIGH"]] as const)(
  "GEMINI_THINKING_LEVEL=%s is sent as thinkingLevel %s", async (level, sent) => {
    const client = fakeGemini({ chunks: [text("x", FinishReason.STOP)] });
    const c = loadConfig({ ...ENV, GEMINI_THINKING_LEVEL: level, TRANSLATION_MODEL: "gemini-3.8-flash" });
    await drain(new GeminiTranslator(client, c).translate(plain, new AbortController().signal));
    expect(client.lastRequest?.config?.thinkingConfig).toEqual({ thinkingLevel: sent });
    expect(client.lastRequest?.model).toBe("gemini-3.8-flash");
  });

// ---------------------------------------------------------------------------
// GeminiTranslator: the deltas
// ---------------------------------------------------------------------------

test("text parts pass through in order, across chunks and within a chunk", async () => {
  const client = fakeGemini({ chunks: [
    { parts: [{ text: "Bugün " }, { text: "ikindiden " }] },
    text("sonra"),
    { parts: [{ text: "." }], finishReason: FinishReason.STOP },
  ] });
  expect(await drain(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal)))
    .toEqual(["Bugün ", "ikindiden ", "sonra", "."]);
});

test("thought parts and parts without text are skipped", async () => {
  const client = fakeGemini({ chunks: [
    { parts: [{ text: "Let me think about the Turkish", thought: true }, { thoughtSignature: "c2ln" }] },
    { parts: [{ text: "Bugün" }, { text: "" }, { text: " ikindi", thought: false }] },
    { parts: [], finishReason: FinishReason.STOP },
  ] });
  expect(await drain(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal)))
    .toEqual(["Bugün", " ikindi"]);
});

test("marker guard: a source without markers has both markers removed from every delta, and a delta of markers only is dropped", async () => {
  const client = fakeGemini({ chunks: [text("Bugün ⟦"), text("ikindiden"), text("⟧"), text(" sonra⟧⟦", FinishReason.STOP)] });
  expect(await drain(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal)))
    .toEqual(["Bugün ", "ikindiden", " sonra"]);
});

test("marker guard: a source with a marker passes deltas through untouched", async () => {
  const client = fakeGemini({ chunks: [text("Bugün ⟦"), text("ikindiden"), text("⟧"), text(" sonra", FinishReason.STOP)] });
  expect(await drain(new GeminiTranslator(client, cfg).translate(marked, new AbortController().signal)))
    .toEqual(["Bugün ⟦", "ikindiden", "⟧", " sonra"]);
  // A lone closing marker in the source is a marker too.
  const one = fakeGemini({ chunks: [text("a⟧", FinishReason.STOP)] });
  expect(await drain(new GeminiTranslator(one, cfg).translate({ ...plain, source: "x⟧" }, new AbortController().signal))).toEqual(["a⟧"]);
});

// ---------------------------------------------------------------------------
// GeminiTranslator: the outcomes (R77)
// ---------------------------------------------------------------------------

test("finish reason STOP after text completes", async () => {
  const client = fakeGemini({ chunks: [text("Tamam", FinishReason.STOP)] });
  expect(await drain(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal))).toEqual(["Tamam"]);
});

test("a blocked prompt (promptFeedback.blockReason, no candidates) → translation_declined", async () => {
  const client = fakeGemini({ chunks: [{ blockReason: BlockedReason.PROHIBITED_CONTENT }] });
  const out: string[] = [];
  const e = await rejection(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal), out);
  expect(out).toEqual([]);
  expect(e).toBeInstanceOf(TranslationError);
  expect(e).toMatchObject({ code: "translation_declined" });
});

test("a block reason on any chunk declines, even after text and a STOP", async () => {
  const client = fakeGemini({ chunks: [text("a"), { blockReason: BlockedReason.SAFETY }, text("b", FinishReason.STOP)] });
  const e = await rejection(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal));
  expect(e).toMatchObject({ code: "translation_declined" });
});

test.each([FinishReason.SAFETY, FinishReason.PROHIBITED_CONTENT, FinishReason.BLOCKLIST, FinishReason.SPII, FinishReason.RECITATION])(
  "finish reason %s → translation_declined, after the partial", async (finishReason) => {
    const client = fakeGemini({ chunks: [text("Bugün "), text("ikin", finishReason)] });
    const out: string[] = [];
    const e = await rejection(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal), out);
    expect(out).toEqual(["Bugün ", "ikin"]);
    expect(e).toBeInstanceOf(TranslationError);
    expect(e).toMatchObject({ code: "translation_declined" });
  });

test.each([FinishReason.MAX_TOKENS, FinishReason.OTHER, FinishReason.LANGUAGE, FinishReason.FINISH_REASON_UNSPECIFIED, FinishReason.MALFORMED_FUNCTION_CALL])(
  "finish reason %s → translation_failed", async (finishReason) => {
    const client = fakeGemini({ chunks: [text("x", finishReason)] });
    const e = await rejection(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal));
    expect(e).toBeInstanceOf(TranslationError);
    expect(e).toMatchObject({ code: "translation_failed" });
  });

test("R81: the translator turns off automatic continuation, so one utterance is one request", async () => {
  const client = fakeGemini({ chunks: [text("x", FinishReason.STOP)] });
  await drain(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal));
  expect(client.lastRequest?.config?.automaticContinuation).toBe(false);
});

test("R81: a last finish reason CONTINUATION after text → translation_failed, one request only", async () => {
  const client = fakeGemini({ chunks: [text("Bugün "), text("ikindiden", FinishReason.CONTINUATION)] });
  const out: string[] = [];
  const e = await rejection(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal), out);
  expect(out).toEqual(["Bugün ", "ikindiden"]);
  expect(e).toBeInstanceOf(TranslationError);
  expect(e).toMatchObject({ code: "translation_failed" });
  expect(client.calls).toBe(1);
});

test("a stream that ends with no finish reason → translation_failed", async () => {
  const client = fakeGemini({ chunks: [text("Bugün "), text("ikindiden")] });
  const out: string[] = [];
  const e = await rejection(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal), out);
  expect(out).toEqual(["Bugün ", "ikindiden"]);
  expect(e).toMatchObject({ code: "translation_failed" });
});

test("STOP with no text at all → translation_failed (no parts, only thoughts, or only stripped markers)", async () => {
  for (const chunks of [
    [{ parts: [], finishReason: FinishReason.STOP }],
    [{ parts: [{ text: "hmm", thought: true }] }, { finishReason: FinishReason.STOP }],
    [text("⟦⟧", FinishReason.STOP)],
  ]) {
    const e = await rejection(new GeminiTranslator(fakeGemini({ chunks }), cfg).translate(plain, new AbortController().signal));
    expect(e).toBeInstanceOf(TranslationError);
    expect(e).toMatchObject({ code: "translation_failed" });
  }
});

test("an SDK error before the stream opens → translation_failed with the original as cause", async () => {
  const limited = new ApiError({ message: "RESOURCE_EXHAUSTED", status: 429 });
  const e = await rejection(new GeminiTranslator(fakeGemini({ chunks: [], openError: limited }), cfg).translate(plain, new AbortController().signal));
  expect(e).toBeInstanceOf(TranslationError);
  expect(e).toMatchObject({ code: "translation_failed", message: "translation_failed" });
  expect((e as TranslationError).cause).toBe(limited);
});

test("an SDK error mid-stream after two deltas yields the two, then translation_failed with the original as cause", async () => {
  const dropped = new Error("exception parsing stream chunk");
  const client = fakeGemini({ chunks: [text("Bugün "), text("ikindiden "), text("sonra", FinishReason.STOP)], fail: { afterChunks: 2, error: dropped } });
  const out: string[] = [];
  const e = await rejection(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal), out);
  expect(out).toEqual(["Bugün ", "ikindiden "]);
  expect(e).toBeInstanceOf(TranslationError);
  expect(e).toMatchObject({ code: "translation_failed" });
  expect((e as TranslationError).cause).toBe(dropped);
});

// ---------------------------------------------------------------------------
// GeminiTranslator: abort
// ---------------------------------------------------------------------------

test("an already aborted signal yields nothing and sends no request", async () => {
  const client = fakeGemini({ chunks: [text("x", FinishReason.STOP)] });
  const ac = new AbortController();
  ac.abort();
  expect(await drain(new GeminiTranslator(client, cfg).translate(plain, ac.signal))).toEqual([]);
  expect(client.calls).toBe(0);
});

test("an abort while the stream opens ends quietly", async () => {
  const client = fakeGemini({ chunks: [], openError: abortError() });
  const ac = new AbortController();
  const it = new GeminiTranslator(client, cfg).translate(plain, ac.signal)[Symbol.asyncIterator]();
  const first = it.next();
  ac.abort();
  expect(await first).toEqual({ value: undefined, done: true });
});

test("an abort mid-stream ends quietly and aborts the request", async () => {
  const client = fakeGemini({ chunks: [text("Bugün "), text("ikindiden", FinishReason.STOP)], hangAfterChunks: 1 });
  const ac = new AbortController();
  const it = new GeminiTranslator(client, cfg).translate(plain, ac.signal)[Symbol.asyncIterator]();
  expect(await it.next()).toEqual({ value: "Bugün ", done: false });
  const pending = it.next();
  await new Promise(r => setTimeout(r, 0));
  ac.abort();
  expect(await pending).toEqual({ value: undefined, done: true });
  expect(client.lastRequest?.config?.abortSignal?.aborted).toBe(true);
});

test("an abort between two parts of one chunk yields nothing more", async () => {
  const client = fakeGemini({ chunks: [{ parts: [{ text: "a" }, { text: "b" }, { text: "c" }], finishReason: FinishReason.STOP }] });
  const ac = new AbortController();
  const out: string[] = [];
  for await (const d of new GeminiTranslator(client, cfg).translate(plain, ac.signal)) {
    out.push(d);
    ac.abort();
  }
  expect(out).toEqual(["a"]);
});

test("an abort after the last chunk ends quietly, whatever the finish reason", async () => {
  for (const finishReason of [FinishReason.STOP, FinishReason.SAFETY, FinishReason.MAX_TOKENS]) {
    const client = fakeGemini({ chunks: [text("a"), text("b", finishReason)] });
    const ac = new AbortController();
    const out: string[] = [];
    for await (const d of new GeminiTranslator(client, cfg).translate(plain, ac.signal)) {
      out.push(d);
      if (d === "b") ac.abort();
    }
    expect(out, finishReason).toEqual(["a", "b"]);
  }
});

test("a consumer that stops early leaves no request running", async () => {
  const client = fakeGemini({ chunks: [text("a"), text("b"), text("c", FinishReason.STOP)] });
  for await (const d of new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal)) {
    expect(d).toBe("a");
    break;
  }
  expect(client.lastRequest?.config?.abortSignal?.aborted).toBe(true);
});

test("a completed translation leaves the request's signal alone", async () => {
  const client = fakeGemini({ chunks: [text("a", FinishReason.STOP)] });
  await drain(new GeminiTranslator(client, cfg).translate(plain, new AbortController().signal));
  expect(client.lastRequest?.config?.abortSignal?.aborted).toBe(false);
});

// ---------------------------------------------------------------------------
// GeminiAlternatives
// ---------------------------------------------------------------------------

const sig = new AbortController().signal;
const heard: AlternativesRequest = { lang: "ar", sentence: "ممكن أشوفه اليوم بعد القصر؟", word: "القصر", context: [] };
const json = (options: unknown, finishReason: FinishReason = FinishReason.STOP): UnaryScript => ({ response: text(JSON.stringify({ options }), finishReason) });

async function failure(p: Promise<unknown>): Promise<Error> {
  try {
    await p;
  } catch (e) {
    expect(e).toBeInstanceOf(Error);
    return e as Error;
  }
  throw new Error("expected a rejection");
}

test("alternatives: one JSON request with the shared prompt, user text and schema, the thinking level and safety off", async () => {
  const client = fakeGemini({ chunks: [] }, json(["العصر", "الظهر"]));
  const ctx: Exchange[] = [{ who: "guest", source: "متى ⟦تفتح⟧", target: "Ne zaman açılıyor" }];
  const r = { ...heard, context: ctx };
  expect(await new GeminiAlternatives(client, loadConfig({ ...ENV, GEMINI_THINKING_LEVEL: "low" })).alternatives(r, sig)).toEqual(["العصر", "الظهر"]);
  expect(client.lastRequest).toEqual({
    model: "gemini-3.5-flash-lite",
    contents: [{ role: "user", parts: [{ text: alternativesUserText(r, 6) }] }],
    config: {
      systemInstruction: alternativesSystemPrompt("ar"),
      thinkingConfig: { thinkingLevel: "LOW" },
      safetySettings: SAFETY_OFF,
      maxOutputTokens: 1024,
      responseMimeType: "application/json",
      responseJsonSchema: { type: "object", properties: { options: { type: "array", items: { type: "string" } } }, required: ["options"], additionalProperties: false },
      abortSignal: sig,
      automaticContinuation: false,
    },
  });
  expect(client.lastRequest?.config?.responseJsonSchema).toBe(OPTIONS_SCHEMA);
  expect(alternativesUserText(r, 6)).toContain("متى تفتح");
  for (const key of ["temperature", "topP", "topK", "seed"] as const) expect(client.lastRequest?.config?.[key], key).toBeUndefined();
});

test("alternatives: the shared filter applies (trim, heard word, diacritic variants, duplicates), and thoughts are not output", async () => {
  const client = fakeGemini({ chunks: [] }, { response: { parts: [
    { text: "the word sounds like", thought: true },
    { text: JSON.stringify({ options: [" القصرَ ", "القُصر", "العصر", "العصرُ", "  ", "الظهر", "المغرب"] }) },
  ], finishReason: FinishReason.STOP } });
  expect(await new GeminiAlternatives(client, cfg).alternatives(heard, sig)).toEqual(["العصر", "الظهر"]);
});

test("alternatives: JSON split over two text parts is joined", async () => {
  const client = fakeGemini({ chunks: [] }, { response: { parts: [{ text: `{"options":["ikinci",` }, { text: `"kindi"]}` }], finishReason: FinishReason.STOP } });
  expect(await new GeminiAlternatives(client, cfg).alternatives({ lang: "tr", sentence: "bugün ikindi gel", word: "ikindi", context: [] }, sig))
    .toEqual(["ikinci", "kindi"]);
});

test.each([FinishReason.MAX_TOKENS, FinishReason.SAFETY, FinishReason.OTHER])("alternatives: finish reason %s rejects", async (finishReason) => {
  const e = await failure(new GeminiAlternatives(fakeGemini({ chunks: [] }, json(["a", "b"], finishReason)), cfg).alternatives(heard, sig));
  expect(e.message).toBe(`alternatives stopped: ${finishReason}`);
});

test("R81: alternatives turn off automatic continuation; CONTINUATION rejects as a stop", async () => {
  const client = fakeGemini({ chunks: [] }, json(["a", "b"], FinishReason.CONTINUATION));
  const e = await failure(new GeminiAlternatives(client, cfg).alternatives(heard, sig));
  expect(e.message).toBe("alternatives stopped: CONTINUATION");
  expect(client.lastRequest?.config?.automaticContinuation).toBe(false);
  expect(client.calls).toBe(1);
});

test("alternatives: no finish reason rejects", async () => {
  const client = fakeGemini({ chunks: [] }, { response: { parts: [{ text: `{"options":["a","b"]}` }] } });
  expect((await failure(new GeminiAlternatives(client, cfg).alternatives(heard, sig))).message).toBe("alternatives stopped: none");
});

test("alternatives: a blocked prompt rejects", async () => {
  const client = fakeGemini({ chunks: [] }, { response: { blockReason: BlockedReason.SAFETY } });
  expect((await failure(new GeminiAlternatives(client, cfg).alternatives(heard, sig))).message).toBe("alternatives blocked: SAFETY");
});

test.each(["not json", `{"options": "a"}`, `{"nope": []}`, `{"options": [1, 2]}`, ""])("alternatives: unparseable output %j rejects", async (t) => {
  const client = fakeGemini({ chunks: [] }, { response: text(t, FinishReason.STOP) });
  const e = await failure(new GeminiAlternatives(client, cfg).alternatives(heard, sig));
  expect(e.message).toBe("alternatives output unparseable");
  expect(e.cause).toBeInstanceOf(Error);
});

test("alternatives: fewer than two usable options rejects, without transcript text in the message", async () => {
  const client = fakeGemini({ chunks: [] }, json(["القصر", "القَصر", "العصر"]));
  const e = await failure(new GeminiAlternatives(client, cfg).alternatives({ ...heard, sentence: "…القصر…" }, sig));
  expect(e.message).toBe("fewer than two usable alternatives");
});

test("alternatives: an SDK error rejects with the original as cause", async () => {
  const overloaded = new ApiError({ message: "UNAVAILABLE", status: 503 });
  const e = await failure(new GeminiAlternatives(fakeGemini({ chunks: [] }, { error: overloaded }), cfg).alternatives(heard, sig));
  expect(e.message).toBe("alternatives request failed");
  expect(e.cause).toBe(overloaded);
});

test("alternatives: an abort rejects and the request was aborted", async () => {
  const client = fakeGemini({ chunks: [] }, { hang: true });
  const ac = new AbortController();
  const p = new GeminiAlternatives(client, cfg).alternatives(heard, ac.signal);
  await new Promise(r => setTimeout(r, 0));
  ac.abort();
  await expect(p).rejects.toThrow();
  expect(client.lastRequest?.config?.abortSignal?.aborted).toBe(true);
});

test("alternatives: an already aborted signal rejects and sends nothing", async () => {
  const client = fakeGemini({ chunks: [] }, json(["a", "b"]));
  const ac = new AbortController();
  ac.abort();
  expect((await failure(new GeminiAlternatives(client, cfg).alternatives(heard, ac.signal))).message).toBe("alternatives aborted");
  expect(client.calls).toBe(0);
});
