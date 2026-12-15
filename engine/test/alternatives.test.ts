import Anthropic from "@anthropic-ai/sdk";
import type { MessageCreateParamsNonStreaming as BetaParams } from "@anthropic-ai/sdk/resources/beta/messages/messages";
import { loadConfig } from "../src/config.js";
import { ClaudeAlternatives, type AlternativesClient, type AlternativesMessage } from "../src/translate/claude.js";
import { ScriptedAlternatives } from "../src/translate/fake.js";
import type { AlternativesRequest, Exchange } from "../src/translate/types.js";

const cfg = loadConfig({
  SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN: "d", VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f",
});
const sig = new AbortController().signal;
const heard: AlternativesRequest = { lang: "ar", sentence: "ممكن أشوفه اليوم بعد القصر؟", word: "القصر", context: [] };

type Kind = "messages" | "beta";
interface FakeOptions {
  json?: unknown;
  text?: string;
  stopReason?: Anthropic.Beta.BetaStopReason | null;
  error?: Error;
  /** Never answer until the request's signal aborts. */
  hang?: boolean;
}

function message(o: FakeOptions): AlternativesMessage {
  const text = o.text ?? JSON.stringify(o.json);
  return { stop_reason: o.stopReason === undefined ? "end_turn" : o.stopReason, content: [{ type: "text", text, citations: null }] };
}

function fakeAnthropic(o: FakeOptions) {
  const fake = {
    calls: 0,
    lastKind: undefined as Kind | undefined,
    lastRequest: undefined as Record<string, any> | undefined,
    lastSignal: undefined as AbortSignal | null | undefined,
    messages: { create: (body: Anthropic.MessageCreateParamsNonStreaming, opts?: { signal?: AbortSignal }) => run("messages", body, opts) },
    beta: { messages: { create: (body: BetaParams, opts?: { signal?: AbortSignal }) => run("beta", body, opts) } },
  };
  async function run(kind: Kind, body: object, opts?: { signal?: AbortSignal }): Promise<AlternativesMessage> {
    fake.calls++;
    fake.lastKind = kind;
    fake.lastRequest = { ...body };
    fake.lastSignal = opts?.signal;
    await Promise.resolve();
    if (o.error) throw o.error;
    if (o.hang) {
      await new Promise<never>((_, reject) => {
        opts?.signal?.addEventListener("abort", () => reject(new Anthropic.APIUserAbortError()), { once: true });
      });
    }
    return message(o);
  }
  return fake satisfies AlternativesClient;
}

async function rejection(p: Promise<unknown>): Promise<unknown> {
  try {
    await p;
  } catch (e) {
    return e;
  }
  throw new Error("expected a rejection");
}

test("a real Anthropic client satisfies the alternatives client type", () => {
  const client: AlternativesClient = new Anthropic({ apiKey: "test-key" });
  expect(new ClaudeAlternatives(client, cfg)).toBeInstanceOf(ClaudeAlternatives);
});

test("returns exactly two distinct alternatives, never the heard word", async () => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["العصر", "القصر", "الظهر", "العصر"] } }), cfg);
  expect(await a.alternatives(heard, sig)).toEqual(["العصر", "الظهر"]);
});

test("options are trimmed, empties dropped, the heard word compared after trim", async () => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["  ", " القصر ", " العصر ", "", "الظهر"] } }), cfg);
  expect(await a.alternatives(heard, sig)).toEqual(["العصر", "الظهر"]);
});

test("fewer than two usable alternatives rejects, without transcript text in the message", async () => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["القصر"] } }), cfg);
  const e = await rejection(a.alternatives({ ...heard, sentence: "…القصر…" }, sig));
  expect(e).toBeInstanceOf(Error);
  expect((e as Error).message).not.toContain("القصر");
});

test("the request asks for structured output and names the word and sentence", async () => {
  const client = fakeAnthropic({ json: { options: ["العصر", "الظهر"] } });
  const ctx: Exchange[] = [{ who: "guest", source: "متى ⟦تفتح⟧", target: "Ne zaman açılıyor" }];
  await new ClaudeAlternatives(client, cfg).alternatives({ ...heard, context: ctx }, sig);
  const r = client.lastRequest!;
  expect(r.output_config.format).toMatchObject({ type: "json_schema" });
  expect(r.output_config.format.schema).toMatchObject({ type: "object", required: ["options"] });
  expect(r.output_config.effort).toBe("low");
  expect(r.model).toBe("claude-opus-5-5");
  expect(r.max_tokens).toBe(1024);
  expect(r.temperature).toBeUndefined();
  expect(r.top_p).toBeUndefined();
  expect(r.thinking).toBeUndefined();
  expect(typeof r.system).toBe("string");
  const user = r.messages.map((m: { content: string }) => m.content).join("\n");
  expect(user).toContain(heard.word);
  expect(user).toContain(heard.sentence);
  expect(user).toContain("متى تفتح");
  expect(user).not.toMatch(/[⟦⟧]/);
  expect(r.messages).toHaveLength(1);
  expect(r.messages[0].role).toBe("user");
});

test("the system prompt asks for up to 4 sound-alike words in the language, most likely first", async () => {
  const client = fakeAnthropic({ json: { options: ["a", "b"] } });
  await new ClaudeAlternatives(client, cfg).alternatives({ ...heard, lang: "tr", word: "x" }, sig);
  const sys = client.lastRequest!.system as string;
  for (const s of ["Turkish", "up to 4", "sound like", "options", "most likely first", "script", "no explanations"]) expect(sys).toContain(s);
});

test("with fallbacks 'default' the request is beta with server-side fallback; 'none' uses the plain path", async () => {
  const client = fakeAnthropic({ json: { options: ["a", "b"] } });
  await new ClaudeAlternatives(client, cfg).alternatives(heard, sig);
  expect(client.lastKind).toBe("beta");
  expect(client.lastRequest).toMatchObject({ betas: ["server-side-fallback-2026-07-01"], fallbacks: "default" });

  const none = loadConfig({ ...cfgEnv(), TRANSLATION_FALLBACKS: "none" });
  const plain = fakeAnthropic({ json: { options: ["a", "b"] } });
  await new ClaudeAlternatives(plain, none).alternatives(heard, sig);
  expect(plain.lastKind).toBe("messages");
  expect(plain.lastRequest?.betas).toBeUndefined();
  expect(plain.lastRequest?.fallbacks).toBeUndefined();
  expect(plain.lastRequest?.output_config.format).toBeDefined();
});

test("speed 'fast' is sent as a top-level request parameter on both paths; no option sends no speed", async () => {
  const beta = fakeAnthropic({ json: { options: ["a", "b"] } });
  await new ClaudeAlternatives(beta, cfg, { speed: "fast" }).alternatives(heard, sig);
  expect(beta.lastKind).toBe("beta");
  expect(beta.lastRequest).toMatchObject({ speed: "fast", fallbacks: "default" });

  const plain = fakeAnthropic({ json: { options: ["a", "b"] } });
  await new ClaudeAlternatives(plain, loadConfig({ ...cfgEnv(), TRANSLATION_FALLBACKS: "none" }), { speed: "fast" }).alternatives(heard, sig);
  expect(plain.lastKind).toBe("messages");
  expect(plain.lastRequest).toMatchObject({ speed: "fast" });

  const standard = fakeAnthropic({ json: { options: ["a", "b"] } });
  await new ClaudeAlternatives(standard, cfg).alternatives(heard, sig);
  expect(standard.lastRequest).not.toHaveProperty("speed");
});

function cfgEnv() {
  return { SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c", APP_TOKEN: "d", VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" };
}

test.each(["refusal", "max_tokens"] as const)("stop reason %s rejects", async (stopReason) => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["a", "b"] }, stopReason }), cfg);
  await expect(a.alternatives(heard, sig)).rejects.toThrow();
});

test.each(["not json", `{"options": "a"}`, `{"nope": []}`, `{"options": [1, 2]}`])("unparseable output %s rejects with a cause or message", async (text) => {
  const a = new ClaudeAlternatives(fakeAnthropic({ text }), cfg);
  await expect(a.alternatives(heard, sig)).rejects.toThrow();
});

test("an SDK error rejects with the original as cause", async () => {
  const apiError = new Anthropic.InternalServerError(500, { type: "error" }, "server error", new Headers());
  const a = new ClaudeAlternatives(fakeAnthropic({ error: apiError }), cfg);
  const e = await rejection(a.alternatives(heard, sig));
  expect(e).toBeInstanceOf(Error);
  expect((e as Error).cause).toBe(apiError);
});

test("abort rejects and the request was aborted", async () => {
  const client = fakeAnthropic({ hang: true });
  const ac = new AbortController();
  const p = new ClaudeAlternatives(client, cfg).alternatives(heard, ac.signal);
  await new Promise(r => setTimeout(r, 0));
  ac.abort();
  await expect(p).rejects.toThrow();
  expect(client.lastSignal?.aborted).toBe(true);
});

test("an already aborted signal rejects and sends nothing", async () => {
  const client = fakeAnthropic({ json: { options: ["a", "b"] } });
  const ac = new AbortController();
  ac.abort();
  await expect(new ClaudeAlternatives(client, cfg).alternatives(heard, ac.signal)).rejects.toThrow();
  expect(client.calls).toBe(0);
});

test("ScriptedAlternatives returns its script as is; an unknown word rejects", async () => {
  const s = new ScriptedAlternatives({ "القصر": ["العصر", "القصر", "x"] });
  expect(await s.alternatives(heard, sig)).toEqual(["العصر", "القصر", "x"]);
  await expect(s.alternatives({ ...heard, word: "غيره" }, sig)).rejects.toThrow("no alternatives scripted");
});

test("diacritic and alef variants of the heard word and of each other are dropped", async () => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["القصرَ", "القُصر", "العصر", "العصرُ", "الظهر"] } }), cfg);
  expect(await a.alternatives(heard, sig)).toEqual(["العصر", "الظهر"]);
});

test("a Turkish case variant of the heard word is dropped, and punctuation-only options too", async () => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["İKİNDİ", "...", "ikinci", "kindi"] } }), cfg);
  expect(await a.alternatives({ lang: "tr", sentence: "bugün ikindi gel", word: "ikindi", context: [] }, sig)).toEqual(["ikinci", "kindi"]);
});

test("the Arabic prompt asks for words without diacritics", async () => {
  const client = fakeAnthropic({ json: { options: ["a", "b"] } });
  await new ClaudeAlternatives(client, cfg).alternatives(heard, sig);
  expect(client.lastRequest!.system).toContain("For Arabic, write the words without diacritics, as a recogniser writes them.");
});
