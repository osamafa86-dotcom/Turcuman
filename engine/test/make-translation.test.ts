import { loadConfig } from "../src/config.js";
import { ClaudeAlternatives, ClaudeTranslator } from "../src/translate/claude.js";
import { FirstTextFallback } from "../src/translate/first-text-fallback.js";
import { GeminiAlternatives, GeminiTranslator } from "../src/translate/gemini.js";
import { makeTranslation } from "../src/translate/index.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

// Each SDK's client class is wrapped so the test sees which clients were built, and with what.
const built = vi.hoisted(() => ({ gemini: [] as unknown[], anthropic: [] as unknown[], clients: [] as { models: { generateContent: unknown; generateContentStream: unknown } }[] }));

vi.mock("@google/genai", async importOriginal => {
  const sdk = await importOriginal<typeof import("@google/genai")>();
  class GoogleGenAI extends sdk.GoogleGenAI {
    constructor(options?: ConstructorParameters<typeof sdk.GoogleGenAI>[0]) {
      super(options);
      built.gemini.push(options);
      built.clients.push(this as unknown as { models: { generateContent: unknown; generateContentStream: unknown } });
    }
  }
  return { ...sdk, GoogleGenAI };
});

vi.mock("@anthropic-ai/sdk", async importOriginal => {
  const sdk = await importOriginal<typeof import("@anthropic-ai/sdk")>();
  class Anthropic extends sdk.default {
    constructor(options?: ConstructorParameters<typeof sdk.default>[0]) {
      super(options);
      built.anthropic.push(options);
    }
  }
  return { ...sdk, default: Anthropic, Anthropic };
});

const ENV = { SONIOX_API_KEY: "a", ELEVENLABS_API_KEY: "c", APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" };

beforeEach(() => {
  built.gemini.length = 0;
  built.anthropic.length = 0;
  built.clients.length = 0;
});

// R99: Gemini answers HTTP 400 to a deadline under 10 s, so every translation failed with 8 s.
test("gemini: the Gemini pair on one Gemini client with a 10 s timeout and one retry; no Anthropic client", () => {
  const { translator, alternatives } = makeTranslation(loadConfig({ ...ENV, GEMINI_API_KEY: "gem-key" }));
  expect(translator).toBeInstanceOf(GeminiTranslator);
  expect(alternatives).toBeInstanceOf(GeminiAlternatives);
  expect(built.gemini).toEqual([{ apiKey: "gem-key", httpOptions: { timeout: 10000, retryOptions: { attempts: 2 } } }]);
  expect(built.anthropic).toEqual([]);
});

test("gemini: an Anthropic key in the environment still builds no Anthropic client", () => {
  makeTranslation(loadConfig({ ...ENV, GEMINI_API_KEY: "gem-key", ANTHROPIC_API_KEY: "ant-key" }));
  expect(built.gemini).toHaveLength(1);
  expect(built.anthropic).toEqual([]);
});

test("claude: the Claude pair on one Anthropic client with an 8 s timeout and one retry; no Gemini client", () => {
  const { translator, alternatives } = makeTranslation(loadConfig({ ...ENV, TRANSLATION_VENDOR: "claude", ANTHROPIC_API_KEY: "ant-key", GEMINI_API_KEY: "gem-key" }));
  expect(translator).toBeInstanceOf(ClaudeTranslator);
  expect(alternatives).toBeInstanceOf(ClaudeAlternatives);
  expect(built.anthropic).toEqual([{ apiKey: "ant-key", timeout: 8000, maxRetries: 1 }]);
  expect(built.gemini).toEqual([]);
});

/** The model and thinking level the alternatives stage sends: it runs against the one client that was built. */
async function alternativesModel(alternatives: { alternatives(req: { lang: "tr"; sentence: string; word: string; context: [] }, signal: AbortSignal): Promise<string[]> }): Promise<unknown> {
  const generate = vi.spyOn(built.clients[0]!.models as { generateContent: (p: unknown) => Promise<never> }, "generateContent").mockRejectedValue(new Error("stub"));
  await alternatives.alternatives({ lang: "tr", sentence: "bu bir deneme", word: "deneme", context: [] }, new AbortController().signal).catch(() => undefined);
  const params = generate.mock.calls[0]![0] as { model: string; config: { thinkingConfig: { thinkingLevel: string } } };
  return { model: params.model, level: params.config.thinkingConfig.thinkingLevel };
}

test("gemini: with the strong model configured the translator is wrapped by the slow-start fallback and the alternatives use the fast model", async () => {
  const cfg = loadConfig({ ...ENV, GEMINI_API_KEY: "gem-key", TRANSLATION_MODEL: "gemini-3.8-flash", GEMINI_THINKING_LEVEL: "low" });
  const log = vi.fn();
  const { translator, alternatives } = makeTranslation(cfg, log);
  expect(translator).toBeInstanceOf(FirstTextFallback);
  expect(alternatives).toBeInstanceOf(GeminiAlternatives);
  expect(built.gemini).toHaveLength(1);
  expect(await alternativesModel(alternatives as never)).toEqual({ model: "gemini-3.5-flash-lite", level: "MINIMAL" });
});

test("gemini: the defaults (the model equals the fallback model) leave the translator unwrapped and the alternatives on the model", async () => {
  const { translator, alternatives } = makeTranslation(loadConfig({ ...ENV, GEMINI_API_KEY: "gem-key" }));
  expect(translator).toBeInstanceOf(GeminiTranslator);
  expect(translator).not.toBeInstanceOf(FirstTextFallback);
  expect(await alternativesModel(alternatives as never)).toEqual({ model: "gemini-3.5-flash-lite", level: "MINIMAL" });
});

test("gemini: an empty TRANSLATION_FALLBACK_MODEL means no wrapper and the alternatives on the main model", async () => {
  const cfg = loadConfig({ ...ENV, GEMINI_API_KEY: "gem-key", TRANSLATION_MODEL: "gemini-3.8-flash", GEMINI_THINKING_LEVEL: "low", TRANSLATION_FALLBACK_MODEL: "" });
  const { translator, alternatives } = makeTranslation(cfg);
  expect(translator).toBeInstanceOf(GeminiTranslator);
  expect(await alternativesModel(alternatives as never)).toEqual({ model: "gemini-3.8-flash", level: "LOW" });
});

test("claude: no slow-start fallback wrapper, whatever the fallback settings", () => {
  const cfg = loadConfig({ ...ENV, TRANSLATION_VENDOR: "claude", ANTHROPIC_API_KEY: "ant-key", TRANSLATION_FALLBACK_MODEL: "gemini-3.5-flash-lite" });
  expect(makeTranslation(cfg).translator).toBeInstanceOf(ClaudeTranslator);
});

/** A strong model whose streamed request rejects, then a fast model that answers: the fallback end to end. */
async function runWithFailingStrongModel(log: (event: string, fields: Record<string, string | number | boolean>) => void) {
  const cfg = loadConfig({ ...ENV, GEMINI_API_KEY: "gem-key", TRANSLATION_MODEL: "gemini-3.8-flash", GEMINI_THINKING_LEVEL: "low" });
  const { translator } = makeTranslation(cfg, log);
  const stream = vi.spyOn(built.clients[0]!.models as { generateContentStream: (p: unknown) => Promise<unknown> }, "generateContentStream")
    .mockRejectedValueOnce(new Error("400"))
    .mockImplementationOnce(async () => (async function* () {
      yield { candidates: [{ content: { parts: [{ text: "مرحبا" }] }, finishReason: "STOP" }] };
    })());
  let out = "";
  for await (const d of translator.translate({ from: "tr", to: "ar", source: "merhaba", context: [] }, new AbortController().signal)) out += d;
  return { out, stream };
}

test("gemini: a failing strong model falls back end to end: the fast model's request, its text, one log line", async () => {
  const log = vi.fn();
  const { out, stream } = await runWithFailingStrongModel(log);
  const calls = stream.mock.calls.map(c => c[0] as { model: string; config: { thinkingConfig: { thinkingLevel: string } } });
  expect(calls.map(c => [c.model, c.config.thinkingConfig.thinkingLevel])).toEqual([["gemini-3.8-flash", "LOW"], ["gemini-3.5-flash-lite", "MINIMAL"]]);
  expect(out).toBe("مرحبا");
  expect(log).toHaveBeenCalledTimes(1);
  expect(log).toHaveBeenCalledWith("translation_fallback", { reason: "failed" });
});

test("gemini: a throwing log still gives the fallback's translation", async () => {
  const { out } = await runWithFailingStrongModel(() => { throw new Error("log down"); });
  expect(out).toBe("مرحبا");
});
