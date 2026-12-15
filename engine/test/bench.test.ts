import { readFileSync } from "node:fs";
import { candidateConfig, DEFAULT_MAX_USD, parseArgs, parseCandidate, UsageError } from "../bench/args.js";
import {
  errorsCheck, LONG_SENTENCE_WORDS, markerKept, markersCheck, pcmPlausible, speechChecks, streamingCheck, words,
} from "../bench/checks.js";
import {
  BudgetExceeded, claudeSpend, claudeUpperBound, CostGuard, isBudgetExceeded, meteredClaude, meteredFetch, pricesSchema,
  type Prices,
} from "../bench/cost.js";
import { exitCode, median, p90, rowsTable, summaryTable, TEXT_LABELS, type Row } from "../bench/report.js";
import { benchConfig } from "../bench/run.js";
import { flaggedWord, loadSentences, validateSentences } from "../bench/sentences.js";
import { loadConfig } from "../src/config.js";
import { ClaudeAlternatives, ClaudeTranslator } from "../src/translate/claude.js";
import { fakeClaude, tone } from "./bench-fakes.js";
import { TranslationError } from "../src/translate/types.js";
import { ElevenLabsTts } from "../src/tts/elevenlabs.js";
import { TtsError } from "../src/tts/types.js";

// Everything here runs offline: fakes and stubs only, never a vendor host.

const SECRETS = {
  SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN: "d", VOICE_CALM_ID: "calm-voice", VOICE_CLEAR_ID: "clear-voice",
};
const cfg = loadConfig(SECRETS);
const shippedPrices = (): Prices => pricesSchema.parse(JSON.parse(readFileSync(new URL("../bench/prices.json", import.meta.url), "utf8")));
const PRICES: Prices = {
  checked: "2026-12-15", sources: {},
  claude: { "claude-opus-5-5": { in: 4, out: 20, fastIn: 8, fastOut: 40 }, "claude-haiku-5-5": { in: 0.1, out: 0.5 } },
  elevenlabs: { eleven_flash_v2_5: 0.05, eleven_v4_turbo: null },
  soniox: { realtime: 0.12 },
};

async function drain(it: AsyncIterable<string>): Promise<string[]> {
  const out: string[] = [];
  for await (const d of it) out.push(d);
  return out;
}

const req = { from: "ar" as const, to: "tr" as const, source: "مرحبا", context: [] };
const sig = new AbortController().signal;

// ---------------------------------------------------------------------------------------------
// Arguments
// ---------------------------------------------------------------------------------------------

describe("parseArgs", () => {
  test("defaults: text stage, the four candidates, both speech models, a $2 cap", () => {
    const a = parseArgs([]);
    expect(a.stage).toBe("text");
    expect(a.models).toEqual([
      { label: "claude-opus-5-5@low", model: "claude-opus-5-5", effort: "low" },
      { label: "claude-opus-5-5@low+fast", model: "claude-opus-5-5", effort: "low", speed: "fast" },
      { label: "claude-sonnet-5-5", model: "claude-sonnet-5-5" },
      { label: "claude-haiku-5-5", model: "claude-haiku-5-5" },
    ]);
    expect(a.ttsModels).toEqual(["eleven_flash_v2_5", "eleven_v4_turbo"]);
    expect(a.maxUsd).toBe(DEFAULT_MAX_USD);
    expect(a.maxUsd).toBe(2);
    expect(a.limit).toBeUndefined();
    expect(a.out).toBeUndefined();
  });

  test("every flag, in both spellings; a bare -- from pnpm is ignored", () => {
    const a = parseArgs(["--", "--models", "claude-haiku-5-5@medium", "--tts-models=eleven_v4_turbo", "--limit", "5", "--max-usd=0.5", "--out", "r.md"]);
    expect(a.models).toEqual([{ label: "claude-haiku-5-5@medium", model: "claude-haiku-5-5", effort: "medium" }]);
    expect(a.ttsModels).toEqual(["eleven_v4_turbo"]);
    expect(a).toMatchObject({ limit: 5, maxUsd: 0.5, out: "r.md" });
  });

  test("model specs: effort and +fast are optional, in that order", () => {
    expect(parseCandidate("claude-opus-5-5+fast")).toEqual({ label: "claude-opus-5-5+fast", model: "claude-opus-5-5", speed: "fast" });
    expect(parseCandidate("claude-opus-5-5@xhigh")).toMatchObject({ effort: "xhigh" });
    for (const bad of ["claude-opus-5-5@fast", "claude-opus-5-5+fast@low", "@low", "claude opus", "claude-opus-5-5@"]) {
      expect(() => parseCandidate(bad)).toThrow(UsageError);
    }
  });

  test.each([
    [["--limit", "0"]], [["--limit", "2.5"]], [["--max-usd", "0"]], [["--max-usd", "x"]], [["--stage", "audio"]],
    [["--nope", "1"]], [["--limit"]], [["--limit", "--out"]], [["--limit", "1", "--limit", "2"]], [["stray"]],
    [["--models", ","]], [["--models", "a,a"]], [["--tts-models", "bad id"]], [["--out="]],
  ])("rejects %j", argv => {
    expect(() => parseArgs(argv)).toThrow(UsageError);
  });

  test("the full stage only runs when asked for, and then needs audio", () => {
    expect(() => parseArgs(["--audio", "bench/audio/contract"])).toThrow(/--stage full/);
    expect(() => parseArgs(["--stage", "full"])).toThrow(/--audio/);
    expect(parseArgs(["--stage", "full", "--audio", "bench/audio/contract"])).toMatchObject({ stage: "full", audio: "bench/audio/contract" });
  });

  test("--help is a UsageError the CLI answers with the usage", () => {
    expect(() => parseArgs(["--help"])).toThrow(new UsageError("help"));
  });
});

test("benchConfig fills only the secrets a stage never sends, and still names a missing one", () => {
  const text = benchConfig({ ANTHROPIC_API_KEY: "x", ELEVENLABS_API_KEY: "y", VOICE_CALM_ID: "v" }, "text");
  expect(text).toMatchObject({ anthropicApiKey: "x", elevenLabsApiKey: "y", voiceCalmId: "v" });
  expect(() => benchConfig({ ELEVENLABS_API_KEY: "y", VOICE_CALM_ID: "v" }, "text")).toThrow(/ANTHROPIC_API_KEY/);
  expect(() => benchConfig({ ANTHROPIC_API_KEY: "x", ELEVENLABS_API_KEY: "y", VOICE_CALM_ID: "v", VOICE_CLEAR_ID: "w" }, "full")).toThrow(/SONIOX_API_KEY/);
  expect(benchConfig({ ...SECRETS, APP_TOKEN: "" }, "full").sonioxApiKey).toBe("a");
});

test("candidateConfig: the candidate's model and effort; no server-side fallback for Claude Haiku", () => {
  expect(cfg.translationFallbacks).toBe("default");
  const opus = candidateConfig(cfg, parseCandidate("claude-opus-5-5@low+fast"));
  expect(opus).toMatchObject({ translationModel: "claude-opus-5-5", translationEffort: "low", translationFallbacks: "default" });
  expect(candidateConfig(cfg, parseCandidate("claude-sonnet-5-5"))).toMatchObject({ translationEffort: cfg.translationEffort, translationFallbacks: "default" });
  expect(candidateConfig(cfg, parseCandidate("claude-haiku-5-5@medium"))).toMatchObject({ translationModel: "claude-haiku-5-5", translationEffort: "medium", translationFallbacks: "none" });
  expect(cfg.translationModel).toBe("claude-opus-5-5"); // the engine's config is not changed
});

// ---------------------------------------------------------------------------------------------
// Statistics and the row printer
// ---------------------------------------------------------------------------------------------

describe("median and p90", () => {
  test("median of odd and even counts; nothing → undefined", () => {
    expect(median([3, 1, 2])).toBe(2);
    expect(median([4, 1, 3, 2])).toBe(2.5);
    expect(median([7])).toBe(7);
    expect(median([])).toBeUndefined();
  });

  test("p90 by nearest rank", () => {
    expect(p90([10, 1, 9, 2, 8, 3, 7, 4, 6, 5])).toBe(9);
    expect(p90(Array.from({ length: 20 }, (_, i) => i + 1))).toBe(18);
    expect(p90([5])).toBe(5);
    expect(p90([1, 100])).toBe(100);
    expect(p90([])).toBeUndefined();
  });
});

describe("row printer", () => {
  const rows: Row[] = [
    { candidate: "a", id: "ar-01", pair: "ar→tr", ms: { firstText: 400.4, fullText: 900 }, source: "مرحبا | x", output: "Merhaba\nx", note: "2 deltas" },
    { candidate: "a", id: "tr-01", pair: "tr→ar", ms: { firstText: 600, fullText: 1100 }, source: "s", output: "t" },
    { candidate: "eleven_flash_v2_5", id: "ar-01", pair: "ar→tr", ms: { firstAudio: 250 }, source: "s", output: "Merhaba" },
  ];

  test("one markdown row per unit: every column, – for a missing time, pipes and newlines escaped", () => {
    const lines = rowsTable(rows, TEXT_LABELS).split("\n");
    expect(lines[0]).toBe("| candidate | id | pair | send→first text ms | send→full translation ms | send→options ms | text→first audio ms | source | translation | note |");
    expect(lines[2]).toBe("| a | ar-01 | ar→tr | 400 | 900 | – | – | مرحبا \\| x | Merhaba x | 2 deltas |");
    expect(lines[4]).toBe("| eleven_flash_v2_5 | ar-01 | ar→tr | – | – | – | 250 | s | Merhaba |  |");
    expect(lines).toHaveLength(5);
  });

  test("summary: median, p90 and n per candidate, only for the times that have values", () => {
    const lines = summaryTable(rows, TEXT_LABELS).split("\n");
    expect(lines[0]).toBe("| candidate | rows | send→first text ms median | p90 | n | send→full translation ms median | p90 | n | text→first audio ms median | p90 | n |");
    expect(lines[2]).toBe("| a | 2 | 500 | 600 | 2 | 1000 | 1100 | 2 | – | – | 0 |");
    expect(lines[3]).toBe("| eleven_flash_v2_5 | 1 | – | – | 0 | – | – | 0 | 250 | 250 | 1 |");
  });
});

// ---------------------------------------------------------------------------------------------
// Checks
// ---------------------------------------------------------------------------------------------

describe("marker counting", () => {
  test("kept: one balanced pair whose text contains an expected stem (suffixes and prefixes allowed)", () => {
    expect(markerKept("Ana kapı için bir ⟦anahtar⟧ daha istiyorum.", ["anahtar"], "tr")).toEqual({ kept: true, marked: "anahtar" });
    expect(markerKept("⟦Anahtarı⟧ cumartesi veririm.", ["anahtar"], "tr").kept).toBe(true);
    expect(markerKept("سأسلمك ⟦المفتاح⟧ يوم السبت.", ["مفتاح"], "ar").kept).toBe(true);
    expect(markerKept("سأعطيك ⟦الدَّواء⟧.", ["دواء"], "ar").kept).toBe(true); // diacritics folded
    expect(markerKept("The ⟦air conditioner⟧ is broken.", ["air condition", "ac"], "en").kept).toBe(true);
    expect(markerKept("⟦anything⟧", undefined, "en").kept).toBe(true);
  });

  test("not kept: no markers, unbalanced, empty, two pairs, or the wrong word", () => {
    expect(markerKept("No markers here.", ["x"], "en")).toEqual({ kept: false, reason: "no markers" });
    expect(markerKept("Broken ⟦marker here.", ["marker"], "en")).toMatchObject({ kept: false, reason: "markers unbalanced or empty" });
    expect(markerKept("Empty ⟦⟧ pair.", ["pair"], "en").kept).toBe(false);
    expect(markerKept("⟦One⟧ and ⟦two⟧.", ["one"], "en")).toMatchObject({ kept: false, reason: "2 marked spans" });
    expect(markerKept("The ⟦receipt⟧ please.", ["elevator"], "en")).toMatchObject({ kept: false, marked: "receipt" });
  });

  test("markers check: at least 9 of 10 (90% rounded up); none run is a skip", () => {
    const run = (keptCount: number, total: number) =>
      Array.from({ length: total }, (_, i) => ({ id: `s${i}`, kept: i < keptCount }));
    expect(markersCheck("m", run(10, 10)).status).toBe("ok");
    expect(markersCheck("m", run(9, 10))).toMatchObject({ status: "ok", detail: "kept in 9 of 10 flagged sentences (need 9); missed s9" });
    expect(markersCheck("m", run(8, 10))).toMatchObject({ status: "FAIL", detail: "kept in 8 of 10 flagged sentences (need 9); missed s8, s9" });
    expect(markersCheck("m", run(3, 3)).status).toBe("ok");
    expect(markersCheck("m", run(2, 3)).status).toBe("FAIL");
    expect(markersCheck("m", []).status).toBe("skip");
  });

  test("streaming check: at least half of the long sentences (and one) in more than one delta", () => {
    const long = LONG_SENTENCE_WORDS;
    expect(streamingCheck("m", [{ id: "a", sourceWords: long, deltas: 5 }, { id: "b", sourceWords: long + 3, deltas: 1 }]).status).toBe("ok");
    expect(streamingCheck("m", [{ id: "a", sourceWords: long, deltas: 1 }, { id: "b", sourceWords: 20, deltas: 1 }, { id: "c", sourceWords: 20, deltas: 2 }]).status).toBe("FAIL");
    expect(streamingCheck("m", [{ id: "a", sourceWords: long - 1, deltas: 1 }]).status).toBe("skip");
  });

  test("words ignores markers and runs of spaces", () => {
    expect(words("  bir ⟦anahtar⟧   daha ")).toBe(3);
  });
});

describe("PCM plausibility", () => {
  const text = "Merhaba, bugün hava çok güzel."; // 5 words: 2 s estimated
  test("24 kHz s16le mono speech of a plausible length passes", () => {
    expect(pcmPlausible(tone(2), text)).toMatchObject({ ok: true, seconds: 2, expectedSeconds: 2 });
    expect(pcmPlausible(tone(0.7), text).ok).toBe(true);
    expect(pcmPlausible(tone(5.9), text).ok).toBe(true);
  });

  test("empty, odd, silent, too short or too long fails with a reason", () => {
    expect(pcmPlausible(Buffer.alloc(0), text)).toMatchObject({ ok: false, reason: "no audio" });
    expect(pcmPlausible(Buffer.concat([tone(2), Buffer.alloc(1)]), text)).toMatchObject({ ok: false, reason: "odd byte length 96001" });
    expect(pcmPlausible(Buffer.alloc(96000), text)).toMatchObject({ ok: false, reason: "only silence" });
    expect(pcmPlausible(tone(0.5), text)).toMatchObject({ ok: false, reason: "0.50 s of audio for an estimate of 2.00 s" });
    expect(pcmPlausible(tone(6.5), text).ok).toBe(false); // e.g. 44.1 kHz read as 24 kHz would be ×1.8; 8 kHz as 24 kHz ×0.33
  });

  test("one check per model and language; no clip is a skip", () => {
    const v = pcmPlausible(tone(2), text);
    const bad = pcmPlausible(Buffer.alloc(0), text);
    const checks = speechChecks(["m1"], ["ar", "tr", "en"], [
      { model: "m1", lang: "ar", id: "tr-01", verdict: v },
      { model: "m1", lang: "tr", id: "ar-01", verdict: bad },
    ]);
    expect(checks.map(c => `${c.status} ${c.name}`)).toEqual(["ok m1 ar pcm", "FAIL m1 tr pcm", "skip m1 en pcm"]);
    expect(checks[1]!.detail).toBe("ar-01: no audio");
  });
});

test("errors check: typed errors are reported; an untyped one fails", () => {
  expect(errorsCheck([]).status).toBe("ok");
  expect(errorsCheck([{ id: "m ar-01", stage: "translation", code: "translation_declined", typed: true }]))
    .toMatchObject({ status: "ok", detail: "1× translation translation_declined; each reported in its row, none thrown" });
  expect(errorsCheck([{ id: "m ar-01", stage: "translation", code: "boom", typed: false }]).status).toBe("FAIL");
});

// ---------------------------------------------------------------------------------------------
// Cost guard
// ---------------------------------------------------------------------------------------------

describe("cost guard", () => {
  test("the shipped prices parse, Claude filled, ElevenLabs and Soniox left for the controller", () => {
    const p = shippedPrices();
    expect(p.checked).toBe("2026-12-15");
    expect(p.claude).toEqual({
      "claude-opus-5-5": { in: 4, out: 20, fastIn: 8, fastOut: 40 },
      "claude-sonnet-5-5": { in: 2, out: 10 },
      "claude-haiku-5-5": { in: 0.1, out: 0.5 },
    });
    expect(p.elevenlabs).toEqual({ eleven_flash_v2_5: null, eleven_v4_turbo: null });
    expect(p.soniox.realtime).toBeNull();
    expect(Object.values(p.sources).every(u => u.startsWith("https://"))).toBe(true);
    expect(p.todo).toMatch(/fill/);
  });

  test("reservations are held until settled; one that would pass the cap is refused and stops the guard", () => {
    const g = new CostGuard(PRICES, 1);
    const a = g.reserve(0.6, "first")!;
    expect(g.reserve(0.5, "second")).toBeUndefined(); // 0.6 held + 0.5 > 1
    expect(g.stopped).toBe("cost cap: second (up to $0.5000) would take the estimate past $1.00");
    a.settle("x", { usd: 0.1, inTokens: 10, outTokens: 5 });
    expect(g.reserve(0.01, "third")).toBeUndefined(); // stopped stays stopped
    expect(g.spentUsd).toBeCloseTo(0.1);
    expect(g.spend.get("x")).toMatchObject({ requests: 1, inTokens: 10, outTokens: 5, usd: 0.1 });
  });

  test("a settle counts once; the cap is inclusive", () => {
    const g = new CostGuard(PRICES, 1);
    const t = g.reserve(1, "all of it")!;
    t.settle("x", { usd: 0.4 });
    t.settle("x", { usd: 0.4 });
    expect(g.spentUsd).toBeCloseTo(0.4);
    expect(g.reserve(0.6, "rest")).toBeDefined();
  });

  test("rates: listed, fast, and conservative fallbacks with one warning each", () => {
    const g = new CostGuard(PRICES, 1);
    expect(g.claudeRate("claude-opus-5-5", undefined)).toEqual({ in: 4, out: 20 });
    expect(g.claudeRate("claude-opus-5-5", "fast")).toEqual({ in: 8, out: 40 });
    expect(g.claudeRate("claude-haiku-5-5", "fast")).toEqual({ in: 16, out: 80 });
    expect(g.claudeRate("claude-unknown", undefined)).toEqual({ in: 16, out: 80 });
    expect(g.ttsRate("eleven_flash_v2_5")).toBe(0.05);
    expect(g.ttsRate("eleven_v4_turbo")).toBe(0.3);
    expect(g.ttsRate("eleven_v4_turbo")).toBe(0.3);
    expect(g.sonioxRate()).toBe(0.12);
    expect(new CostGuard(shippedPrices(), 1).sonioxRate()).toBe(1);
    expect(g.warnings).toEqual([
      "no Claude price for claude-haiku-5-5 (fast) in prices.json; counted at the fallback 16 / 80 USD per million tokens",
      "no Claude price for claude-unknown in prices.json; counted at the fallback 16 / 80 USD per million tokens",
      "no ElevenLabs price for eleven_v4_turbo in prices.json; counted at the fallback 0.3 USD per 1000 characters",
    ]);
  });

  test("the upper bound covers every byte as a token and max_tokens of output", () => {
    const g = new CostGuard(PRICES, 1);
    const body = { model: "claude-opus-5-5", max_tokens: 4096, system: "s".repeat(100), messages: [{ role: "user", content: "مرحبا" }] };
    const bytes = Buffer.byteLength(JSON.stringify([body.system, body.messages]), "utf8");
    expect(claudeUpperBound(g, body)).toBeCloseTo(((bytes + 200) * 4 + 4096 * 20) / 1e6, 10);
    expect(claudeUpperBound(g, { ...body, speed: "fast" })).toBeCloseTo(((bytes + 200) * 8 + 4096 * 40) / 1e6, 10);
  });

  test("spend: no usage costs nothing; no output count charges max_tokens; fallback hops at their own model", () => {
    const g = new CostGuard(PRICES, 1);
    const body = { model: "claude-opus-5-5", max_tokens: 1000, messages: [], speed: "fast" as const };
    expect(claudeSpend(g, body, undefined).usd).toBe(0);
    expect(claudeSpend(g, body, { input: 100, cacheWrite: 0, cacheRead: 0, output: 50 })).toMatchObject({ inTokens: 100, outTokens: 50, usd: (100 * 8 + 50 * 40) / 1e6 });
    expect(claudeSpend(g, body, { input: 100, cacheWrite: 0, cacheRead: 0 }).usd).toBeCloseTo((100 * 8 + 1000 * 40) / 1e6, 12);
    const hops = claudeSpend(g, body, {
      input: 0, cacheWrite: 0, cacheRead: 0, output: 0,
      iterations: [{ model: "claude-opus-5-5", input: 100, cacheWrite: 0, cacheRead: 0, output: 10 }, { model: "claude-haiku-5-5", input: 100, cacheWrite: 0, cacheRead: 0, output: 10 }],
    });
    expect(hops).toMatchObject({ inTokens: 200, outTokens: 20 });
    expect(hops.usd).toBeCloseTo((100 * 8 + 10 * 40 + 100 * 0.1 + 10 * 0.5) / 1e6, 12);
  });
});

describe("metered Claude client", () => {
  test("a translation is charged from its stream's usage under the candidate's label", async () => {
    const g = new CostGuard(PRICES, 1);
    const client = fakeClaude(() => ({ deltas: ["Mer", "haba"], inTok: 1000, outTok: 200 }));
    expect(await drain(new ClaudeTranslator(meteredClaude(client, g, "opus"), cfg).translate(req, sig))).toEqual(["Mer", "haba"]);
    expect(g.spend.get("opus")).toMatchObject({ requests: 1, inTokens: 1000, outTokens: 200 });
    expect(g.spentUsd).toBeCloseTo((1000 * 4 + 200 * 20) / 1e6, 12);
  });

  test("the fast candidate's speed reaches the request and its price", async () => {
    const g = new CostGuard(PRICES, 1);
    const client = fakeClaude(() => ({ inTok: 1000, outTok: 200 }));
    await drain(new ClaudeTranslator(meteredClaude(client, g, "fast"), cfg, { speed: "fast" }).translate(req, sig));
    expect(client.calls[0]).toMatchObject({ model: "claude-opus-5-5", speed: "fast" });
    expect(g.spentUsd).toBeCloseTo((1000 * 8 + 200 * 40) / 1e6, 12);
  });

  test("alternatives are charged from the message's usage", async () => {
    const g = new CostGuard(PRICES, 1);
    const client = fakeClaude(() => ({ options: ["القصر", "العصر", "النصر"], inTok: 300, outTok: 40 }));
    const out = await new ClaudeAlternatives(meteredClaude(client, g, "opus"), cfg).alternatives({ lang: "ar", sentence: "بعد القصر", word: "القصر", context: [] }, sig);
    expect(out).toEqual(["العصر", "النصر"]);
    expect(g.spend.get("opus")).toMatchObject({ requests: 1, inTokens: 300, outTokens: 40 });
  });

  test("an HTTP error costs nothing; a stream broken after it started is charged max_tokens of output", async () => {
    const g = new CostGuard(PRICES, 1);
    await expect(drain(new ClaudeTranslator(meteredClaude(fakeClaude(() => ({ httpError: true })), g, "x"), cfg).translate(req, sig))).rejects.toBeInstanceOf(TranslationError);
    expect(g.spentUsd).toBe(0);
    await expect(drain(new ClaudeTranslator(meteredClaude(fakeClaude(() => ({ breakAfter: 3, inTok: 100 })), g, "x"), cfg).translate(req, sig))).rejects.toBeInstanceOf(TranslationError);
    expect(g.spentUsd).toBeCloseTo((100 * 4 + 4096 * 20) / 1e6, 12);
    expect(g.spend.get("x")!.requests).toBe(2);
  });

  test("a request that would pass the cap is never sent; the translator reports it as translation_failed caused by BudgetExceeded", async () => {
    const g = new CostGuard(PRICES, 0.05); // the bound of one translation is above $0.08
    const client = fakeClaude(() => ({}));
    const e = await drain(new ClaudeTranslator(meteredClaude(client, g, "x"), cfg).translate(req, sig)).catch((err: unknown) => err);
    expect(e).toBeInstanceOf(TranslationError);
    expect(isBudgetExceeded(e)).toBe(true);
    expect(client.calls).toHaveLength(0);
    expect(g.stopped).toMatch(/^cost cap: x request/);
    const alt = await new ClaudeAlternatives(meteredClaude(client, g, "x"), cfg).alternatives({ lang: "ar", sentence: "s", word: "w", context: [] }, sig).catch((err: unknown) => err);
    expect(isBudgetExceeded(alt)).toBe(true);
    expect(client.calls).toHaveLength(0);
    expect(isBudgetExceeded(new Error("other"))).toBe(false);
  });
});

describe("metered fetch for ElevenLabs", () => {
  const pcmResponse = (): Response => new Response(new Uint8Array(tone(1)), { status: 200 });

  test("characters of text are reserved and charged under the model id; previous_text is not billed", async () => {
    const g = new CostGuard(PRICES, 1);
    const seen: string[] = [];
    const f = meteredFetch(async (input, init) => { seen.push(String(input)); void init; return pcmResponse(); }, g);
    const tts = new ElevenLabsTts({ ...cfg, ttsModel: "eleven_flash_v2_5" }, f);
    let bytes = 0;
    for await (const c of tts.synthesize({ text: "مرحبا بك", lang: "ar", voice: "calm", rate: 1, previousText: "قبل" }, sig)) bytes += c.length;
    expect(bytes).toBe(48000);
    expect(seen).toHaveLength(1);
    expect(g.spend.get("eleven_flash_v2_5")).toMatchObject({ requests: 1, chars: 8 });
    expect(g.spentUsd).toBeCloseTo((8 * 0.05) / 1000, 12);
  });

  test("a non-OK response costs nothing; a refused reservation sends nothing and TtsError carries BudgetExceeded", async () => {
    const g = new CostGuard(PRICES, 1);
    let calls = 0;
    const failing = new ElevenLabsTts({ ...cfg, ttsModel: "eleven_flash_v2_5" }, meteredFetch(async () => { calls++; return new Response("no", { status: 500 }); }, g));
    await expect(drain(failing.synthesize({ text: "x", lang: "en", voice: "calm", rate: 1 }, sig) as AsyncIterable<never>)).rejects.toBeInstanceOf(TtsError);
    expect(g.spentUsd).toBe(0);

    const tiny = new CostGuard(PRICES, 0.00001);
    const refused = new ElevenLabsTts({ ...cfg, ttsModel: "eleven_v4_turbo" }, meteredFetch(async () => { calls++; return pcmResponse(); }, tiny));
    const e = await drain(refused.synthesize({ text: "a sentence long enough to cost", lang: "en", voice: "calm", rate: 1 }, sig) as AsyncIterable<never>).catch((err: unknown) => err);
    expect(e).toBeInstanceOf(TtsError);
    expect(isBudgetExceeded(e)).toBe(true);
    expect((e as Error).cause).toBeInstanceOf(BudgetExceeded);
    expect(calls).toBe(1);
  });
});

test("exit code: 2 when the cap stopped the run, else 1 on a FAIL, else 0", () => {
  const g = new CostGuard(PRICES, 1);
  expect(exitCode({ rows: [], checks: [{ status: "ok", name: "a", detail: "" }, { status: "skip", name: "b", detail: "" }] }, g)).toBe(0);
  expect(exitCode({ rows: [], checks: [{ status: "FAIL", name: "a", detail: "" }] }, g)).toBe(1);
  g.reserve(2, "too much");
  expect(exitCode({ rows: [], checks: [{ status: "FAIL", name: "a", detail: "" }] }, g)).toBe(2);
});

// ---------------------------------------------------------------------------------------------
// The sentence set
// ---------------------------------------------------------------------------------------------

describe("sentence set", () => {
  const set = loadSentences(new URL("../bench/sentences.json", import.meta.url));
  const quote = /[«»“”"]/u;

  test("60 sentences: 20 Arabic (10 → tr, 10 → en), 20 Turkish → ar, 20 English → ar, ids unique", () => {
    expect(set).toHaveLength(60);
    const count = (from: string, to: string) => set.filter(s => s.from === from && s.to === to).length;
    expect([count("ar", "tr"), count("ar", "en"), count("tr", "ar"), count("en", "ar")]).toEqual([10, 10, 20, 20]);
    expect(new Set(set.map(s => s.id)).size).toBe(60);
    for (const s of set) expect(s.id.slice(0, 2)).toBe(s.from);
  });

  test("4–25 words each, a quoted sentence and a question in every language, the six scenes covered", () => {
    for (const s of set) expect(words(s.text)).toBeGreaterThanOrEqual(4);
    for (const s of set) expect(words(s.text)).toBeLessThanOrEqual(25);
    for (const lang of ["ar", "tr", "en"]) {
      const mine = set.filter(s => s.from === lang);
      expect(mine.some(s => quote.test(s.text))).toBe(true);
      expect(mine.some(s => /[?؟]/u.test(s.text))).toBe(true);
      expect(mine.filter(s => words(s.text) >= LONG_SENTENCE_WORDS).length).toBeGreaterThanOrEqual(3);
    }
    expect(new Set(set.map(s => s.scene))).toEqual(new Set(["flat", "taxi", "shop", "pharmacy", "hotel", "appointment"]));
  });

  test("10 flagged sentences spread over the languages, each one word wrapped as the session wraps it", () => {
    const flagged = set.filter(s => flaggedWord(s.text) !== undefined);
    expect(flagged).toHaveLength(10);
    expect(flagged.filter(s => s.from === "ar").map(s => s.to).sort()).toEqual(["en", "en", "tr", "tr"]);
    expect(flagged.filter(s => s.from === "tr")).toHaveLength(3);
    expect(flagged.filter(s => s.from === "en")).toHaveLength(3);
    for (const s of flagged) expect(s.expect!.length).toBeGreaterThan(0);
    // a short --limit still covers every pair and a flagged word
    const first = set.slice(0, 6);
    expect(new Set(first.map(s => `${s.from}→${s.to}`)).size).toBe(4);
    expect(first.some(s => flaggedWord(s.text) !== undefined)).toBe(true);
  });

  test("validation names every problem", () => {
    const bad = [
      { id: "ar-01", from: "ar", to: "tr", text: "بدي ⟦مفتاح تاني⟧ للباب الرئيسي", expect: ["anahtar"] },
      { id: "ar-01", from: "tr", to: "en", text: "Bu çok kısa." },
      { id: "en-01", from: "en", to: "ar", text: "A sentence with ⟦one⟧ flagged word but no expectations." },
      { id: "en-02", from: "en", to: "ar", text: "A sentence with no flag but an expectation.", expect: ["x"] },
    ];
    expect(() => validateSentences(bad)).toThrow(/ar-01: markers must wrap exactly one word[\s\S]*ar-01: duplicate id[\s\S]*pair tr→en[\s\S]*3 words[\s\S]*en-01: a flagged sentence needs expect[\s\S]*en-02: expect without a flagged word/);
    expect(() => validateSentences([{ id: "x", from: "ar", to: "tr", text: "a b c d" }])).toThrow();
  });
});
