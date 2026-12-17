import { loadConfig } from "../src/config.js";
import { ClaudeAlternatives, ClaudeTranslator } from "../src/translate/claude.js";
import { GeminiAlternatives, GeminiTranslator } from "../src/translate/gemini.js";
import { makeTranslation } from "../src/translate/index.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

// Each SDK's client class is wrapped so the test sees which clients were built, and with what.
const built = vi.hoisted(() => ({ gemini: [] as unknown[], anthropic: [] as unknown[] }));

vi.mock("@google/genai", async importOriginal => {
  const sdk = await importOriginal<typeof import("@google/genai")>();
  class GoogleGenAI extends sdk.GoogleGenAI {
    constructor(options?: ConstructorParameters<typeof sdk.GoogleGenAI>[0]) {
      super(options);
      built.gemini.push(options);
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
