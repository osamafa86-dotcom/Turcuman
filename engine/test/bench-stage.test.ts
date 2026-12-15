import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { candidateConfig, parseArgs, type Candidate } from "../bench/args.js";
import {
  sonioxAcceptsConfig, sonioxConfidence, sonioxFinalizeEndpoint, sonioxLanguages, sonioxNewestModel,
} from "../bench/checks.js";
import { meteredClaude, type Prices } from "../bench/cost.js";
import { clipLang, loadClips, parseWav, runClipThroughSession, sonioxChecks, sonioxContractRun, type Clip } from "../bench/full.js";
import { realWiring, runBench, type Io, type Wiring } from "../bench/run.js";
import { flaggedWord, loadSentences, type BenchSentence } from "../bench/sentences.js";
import { loadConfig } from "../src/config.js";
import { SttError, type SttFactory, type SttStream, type SttToken } from "../src/stt/types.js";
import { ClaudeAlternatives, ClaudeTranslator } from "../src/translate/claude.js";
import { ScriptedAlternatives } from "../src/translate/fake.js";
import type { TranslateRequest, Translator } from "../src/translate/types.js";
import { SilentTts } from "../src/tts/fake.js";
import { TtsError, type Tts, type TtsRequest } from "../src/tts/types.js";
import { fakeClaude, tone, type FakeReply } from "./bench-fakes.js";
import { END, finalTokens } from "./fixtures.js";

// Offline: fakes, a stub fetch and temporary files only; no vendor host is ever reached.

const SECRETS = {
  SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN: "d", VOICE_CALM_ID: "calm-voice", VOICE_CLEAR_ID: "clear-voice",
};
const cfg = loadConfig(SECRETS);
const PRICES: Prices = {
  checked: "2026-12-15", sources: {},
  claude: { "claude-opus-5-5": { in: 4, out: 20, fastIn: 8, fastOut: 40 }, "claude-haiku-5-5": { in: 0.1, out: 0.5 } },
  elevenlabs: { eleven_flash_v2_5: 0.05, eleven_v4_turbo: 0.05 },
  soniox: { realtime: 0.12 },
};
const SET = loadSentences(new URL("../bench/sentences.json", import.meta.url));

function captureIo() {
  const io = { stdout: "", stderr: [] as string[], files: new Map<string, string>() };
  const sink: Io = { out: t => { io.stdout += t; }, err: l => { io.stderr.push(l); }, writeFile: (p, t) => { io.files.set(p, t); } };
  return { io, sink };
}

/** The translation a well-behaved model would stream: two or more deltas, markers around an expected stem. */
function goodDeltas(s: BenchSentence): string[] {
  return s.expect === undefined ? [`Çeviri `, `${s.id} `, "tamam."] : [`Çeviri ${s.id} `, `⟦${s.expect[0]}⟧`, " tamam."];
}
const bySource = new Map(SET.map(s => [s.text, s]));
const sourceOf = (body: { messages: { content: unknown }[] }): string => String(body.messages.at(-1)?.content ?? "");

/** Speech double: a tone of 0.4 s per word in 100 ms chunks; scripted failures by text. */
class ToneTts implements Tts {
  readonly requests: TtsRequest[] = [];
  constructor(private readonly o: { silent?: boolean; failOn?: (text: string) => boolean } = {}) {}
  async *synthesize(r: TtsRequest, signal: AbortSignal): AsyncGenerator<Buffer> {
    this.requests.push(r);
    await Promise.resolve();
    if (this.o.failOn?.(r.text) === true) throw new TtsError("tts http 500", { status: 500 });
    const n = r.text.trim().split(/\s+/u).length;
    const pcm = this.o.silent === true ? Buffer.alloc(n * 19200) : tone(n * 0.4);
    for (let off = 0; off < pcm.length; off += 4800) {
      if (signal.aborted) return;
      await Promise.resolve();
      yield pcm.subarray(off, off + 4800);
    }
  }
}

/** Wiring over the real translator classes, a Claude double behind the real meter, and a speech double. */
function fakeWiring(o: { reply?: (c: Candidate, s: BenchSentence) => FakeReply; tts?: (model: string) => Tts } = {}) {
  const clients = new Map<string, ReturnType<typeof fakeClaude>>();
  const client = (c: Candidate) => {
    const made = clients.get(c.label) ?? fakeClaude(body => {
      const s = bySource.get(sourceOf(body));
      if (s === undefined) return { options: ["birinci", "ikinci"] }; // alternatives: the prompt is not a source
      return o.reply?.(c, s) ?? { deltas: goodDeltas(s) };
    });
    clients.set(c.label, made);
    return made;
  };
  const speech = new Map<string, Tts>();
  const wiring: Wiring = {
    translator: (c, guard) => new ClaudeTranslator(meteredClaude(client(c), guard, c.label), candidateConfig(cfg, c), c.speed === undefined ? {} : { speed: c.speed }),
    alternatives: (c, guard) => new ClaudeAlternatives(meteredClaude(client(c), guard, c.label), candidateConfig(cfg, c)),
    tts: model => { const t = o.tts?.(model) ?? new ToneTts(); speech.set(model, t); return t; },
    stt: () => { throw new Error("the text stage never opens a recogniser"); },
  };
  return { wiring, clients, speech };
}

const TWO = ["--models", "claude-opus-5-5@low,claude-haiku-5-5", "--tts-models", "eleven_flash_v2_5,eleven_v4_turbo"];

// ---------------------------------------------------------------------------------------------
// Text stage
// ---------------------------------------------------------------------------------------------

describe("text stage", () => {
  test("rows per sentence and candidate, a summary, every contract line ok, exit 0, and --out written", async () => {
    const { io, sink } = captureIo();
    const { wiring, clients, speech } = fakeWiring();
    const code = await runBench(parseArgs([...TWO, "--limit", "12", "--out", "report.md"]), { cfg, prices: PRICES, sentences: SET, wiring, io: sink });

    expect(code).toBe(0);
    const rowLines = io.stdout.split("\n").filter(l => /^\| (claude|eleven)/.test(l));
    const tableRows = rowLines.filter(l => /\| (ar|tr|en)-\d\d \|/.test(l));
    expect(tableRows).toHaveLength(12 * 2 + 12 * 2);
    expect(tableRows[0]).toMatch(/^\| claude-opus-5-5@low \| ar-01 \| ar→tr \| \d+ \| \d+ \| – \| – \| مرحبا، شفت/);
    expect(io.stdout).toContain("| claude-opus-5-5@low | en-02 | en→ar |");
    expect(io.stdout).toMatch(/\| eleven_v4_turbo \| ar-01 \| ar→tr \| – \| – \| – \| \d+ \| .* \| Çeviri ar-01 tamam\. \| from claude-opus-5-5@low; 1\.20 s audio; plausible \|/);
    expect(io.stdout).toContain("## Median and p90");
    expect(io.stdout).toMatch(/\| claude-haiku-5-5 \| 12 \| \d+ \| \d+ \| 12 \|/);
    expect(io.stdout).toContain("ok claude-opus-5-5@low markers: kept in 3 of 3 flagged sentences (need 3)");
    expect(io.stdout).toContain("ok claude-haiku-5-5 streams:");
    for (const m of ["eleven_flash_v2_5", "eleven_v4_turbo"]) for (const l of ["ar", "tr", "en"]) expect(io.stdout).toMatch(new RegExp(`ok ${m} ${l} pcm: \\d+ clips`));
    expect(io.stdout).toContain("ok errors reported: no vendor error in this run");
    expect(io.stdout).not.toContain("FAIL");
    expect(io.stdout).toMatch(/claude-opus-5-5@low: 15 requests, 6600 in \/ 3750 out tokens, \$0\.1014/); // 12 × (500 in, 300 out) + 3 alternatives × (200, 50)
    expect(io.files.get("report.md")).toBe(io.stdout);
    expect(io.stderr.some(l => l.startsWith("ar-01 claude-opus-5-5@low: first text"))).toBe(true);

    // as the session sends them: the source with its marker, the clean sentence and the word for options
    const opus = clients.get("claude-opus-5-5@low")!;
    const en02 = SET.find(s => s.id === "en-02")!;
    expect(opus.calls.some(b => sourceOf(b as never) === en02.text)).toBe(true);
    expect(opus.calls.some(b => sourceOf(b as never).includes("Heard word: elevator"))).toBe(true);
    // context per candidate and pair: the second ar↔tr request carries the first exchange
    const trCall = opus.calls.find(b => sourceOf(b as never) === SET.find(s => s.id === "tr-01")!.text)!;
    expect((trCall.messages as unknown[]).length).toBe(3);
    // the first sentence of the first candidate's translation, in the target language
    expect((speech.get("eleven_flash_v2_5") as ToneTts).requests[0]).toEqual({ text: "Çeviri ar-01 tamam.", lang: "tr", voice: "calm", rate: 1 });
  });

  test("a model that drops markers and speech that is silent fail the contract: exit 1", async () => {
    const { io, sink } = captureIo();
    const { wiring } = fakeWiring({
      reply: (c, s) => ({ deltas: c.label === "claude-haiku-5-5" ? goodDeltas(s).map(d => d.replace(/[⟦⟧]/gu, "")) : goodDeltas(s) }),
      tts: model => new ToneTts({ silent: model === "eleven_v4_turbo" }),
    });
    const code = await runBench(parseArgs([...TWO, "--limit", "12"]), { cfg, prices: PRICES, sentences: SET, wiring, io: sink });
    expect(code).toBe(1);
    expect(io.stdout).toContain("FAIL claude-haiku-5-5 markers: kept in 0 of 3 flagged sentences (need 3); missed en-02, tr-03, ar-12");
    expect(io.stdout).toContain("ok claude-opus-5-5@low markers:");
    expect(io.stdout).toMatch(/FAIL eleven_v4_turbo ar pcm: tr-01: only silence/);
    expect(io.stdout).toContain("markers: no markers");
  });

  test("a refusal, a failed request and a speech error are reported in their rows; the run goes on", async () => {
    const { io, sink } = captureIo();
    const { wiring } = fakeWiring({
      reply: (c, s) => {
        if (s.id === "tr-01" && c.label === "claude-opus-5-5@low") return { deltas: ["Ben "], stopReason: "refusal" };
        if (s.id === "en-01" && c.label === "claude-haiku-5-5") return { httpError: true };
        return { deltas: goodDeltas(s) };
      },
      tts: model => new ToneTts({ failOn: text => model === "eleven_flash_v2_5" && text === "Çeviri ar-11 tamam." }),
    });
    const code = await runBench(parseArgs([...TWO, "--limit", "6"]), { cfg, prices: PRICES, sentences: SET, wiring, io: sink });
    expect(code).toBe(0);
    expect(io.stdout).toMatch(/\| claude-opus-5-5@low \| tr-01 \| tr→ar \| – \| – \| – \| – \| .* \| Ben \| translation: translation_declined \|/);
    expect(io.stdout).toMatch(/\| claude-haiku-5-5 \| en-01 \| en→ar \| – \| – \| – \| – \| .* \| translation: translation_failed \|/);
    // tr-01 is still spoken, from the candidate that did translate it
    expect(io.stdout).toMatch(/\| eleven_flash_v2_5 \| tr-01 \| tr→ar \| – \| – \| – \| \d+ \| .* \| from claude-haiku-5-5;/);
    expect(io.stdout).toMatch(/\| eleven_flash_v2_5 \| ar-11 \| ar→en \| – \| – \| – \| – \| .* \| from claude-opus-5-5@low; speech: http 500 \|/);
    expect(io.stdout).toContain("ok errors reported: 1× translation translation_declined, 1× translation translation_failed, 1× speech http 500; each reported in its row, none thrown");
    expect(io.stdout).toMatch(/\| eleven_v4_turbo \| en-02 \|/); // the last sentence ran
  });

  test("the cost guard stops before the request that would pass the cap: summary printed, exit 2", async () => {
    const { io, sink } = captureIo();
    const { wiring, clients } = fakeWiring({ reply: (_c, s) => ({ deltas: goodDeltas(s), inTok: 500, outTok: 300 }) });
    // One translation costs $0.008 and first reserves its bound (max_tokens of output plus the
    // request's bytes as input tokens, ~$0.09): with a $0.15 cap the ninth would pass it
    // (8 × 0.008 + 0.090 > 0.15), so exactly eight are sent.
    const args = parseArgs(["--models", "claude-opus-5-5@low", "--tts-models", "eleven_flash_v2_5", "--max-usd", "0.15"]);
    const unflagged = SET.filter(s => flaggedWord(s.text) === undefined && s.from !== "ar");
    const code = await runBench(args, { cfg, prices: { ...PRICES, elevenlabs: { eleven_flash_v2_5: 0 } }, sentences: unflagged, wiring, io: sink });
    expect(code).toBe(2);
    expect(clients.get("claude-opus-5-5@low")!.calls).toHaveLength(8);
    expect(io.stdout).toContain("stopped: cost cap: claude-opus-5-5@low request (up to $0.0900) would take the estimate past $0.15");
    expect(io.stdout).toMatch(/cost estimate: \$0\.0640 of the \$0\.15 cap/);
    expect(io.stdout).toContain("## Median and p90");
    expect(io.stdout.split("\n").filter(l => l.startsWith("| claude-opus-5-5@low | "))).toHaveLength(8 + 1); // eight rows + the summary row
  });

  test("the real wiring: SDK and ElevenLabs adapter against a stub fetch carry model, effort, speed and usage", async () => {
    const seen: { url: string; beta: string | null; body: Record<string, unknown> }[] = [];
    const stub: typeof fetch = async (input, init) => {
      const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
      const body = JSON.parse(typeof init?.body === "string" ? init.body : "{}") as Record<string, unknown>;
      seen.push({ url, beta: new Headers(init?.headers).get("anthropic-beta"), body });
      if (url.includes("/v1/text-to-speech/")) return new Response(new Uint8Array(tone(1.6)), { status: 200 });
      if (!url.startsWith("https://api.anthropic.com/v1/messages")) return new Response("unexpected", { status: 404 });
      const model = String(body.model);
      if (body.stream !== true) {
        return Response.json({
          id: "msg_alt", type: "message", role: "assistant", model, stop_reason: "end_turn", stop_sequence: null,
          content: [{ type: "text", text: JSON.stringify({ options: ["one", "two"] }) }],
          usage: { input_tokens: 400, output_tokens: 20 },
        });
      }
      const source = String((body.messages as { content: unknown }[]).at(-1)?.content);
      const s = bySource.get(source)!;
      const events = [
        { type: "message_start", message: { id: "msg_1", type: "message", role: "assistant", model, content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 500, output_tokens: 1 } } },
        { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
        ...goodDeltas(s).map(text => ({ type: "content_block_delta", index: 0, delta: { type: "text_delta", text } })),
        { type: "content_block_stop", index: 0 },
        { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 300 } },
        { type: "message_stop" },
      ];
      const sse = events.map(e => `event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`).join("");
      return new Response(sse, { status: 200, headers: { "content-type": "text/event-stream" } });
    };
    const { io, sink } = captureIo();
    const sentences = [SET.find(s => s.id === "en-02")!, SET.find(s => s.id === "ar-01")!];
    const args = parseArgs(["--models", "claude-opus-5-5@low+fast,claude-haiku-5-5@medium", "--tts-models", "eleven_flash_v2_5"]);
    const code = await runBench(args, { cfg, prices: PRICES, sentences, wiring: realWiring(cfg, stub), io: sink });

    expect(code).toBe(0);
    const claude = seen.filter(r => r.url.startsWith("https://api.anthropic.com/"));
    expect(claude).toHaveLength(6); // 2 sentences × 2 candidates + alternatives for en-02 × 2
    const fast = claude.filter(r => r.body.speed === "fast");
    expect(fast).toHaveLength(3);
    expect(fast.every(r => r.body.model === "claude-opus-5-5" && (r.body.output_config as { effort: string }).effort === "low")).toBe(true);
    const haiku = claude.filter(r => r.body.model === "claude-haiku-5-5");
    expect(haiku).toHaveLength(3);
    expect(haiku.every(r => r.body.speed === undefined && (r.body.output_config as { effort: string }).effort === "medium")).toBe(true);
    // server-side refusal fallback on Opus; none on Haiku, which has no fallback model
    expect(fast.every(r => r.body.fallbacks === "default" && r.beta === "server-side-fallback-2026-07-01")).toBe(true);
    expect(haiku.every(r => !("fallbacks" in r.body) && r.beta === null)).toBe(true);
    expect(io.stdout).toContain("(effort unset: low; fallbacks: default, none for claude-haiku)");
    expect(io.stdout).toContain("claude-opus-5-5@low+fast: 3 requests, 1400 in / 620 out tokens, $0.0360"); // (1400×8 + 620×40) / 1e6
    expect(io.stdout).toContain("claude-haiku-5-5@medium: 3 requests, 1400 in / 620 out tokens, $0.0004");
    const speech = seen.filter(r => r.url.includes("/v1/text-to-speech/"));
    expect(speech.map(r => r.url)).toEqual([
      "https://api.elevenlabs.io/v1/text-to-speech/calm-voice/stream?output_format=pcm_24000",
      "https://api.elevenlabs.io/v1/text-to-speech/calm-voice/stream?output_format=pcm_24000",
    ]);
    expect(speech[0]!.body).toEqual({ model_id: "eleven_flash_v2_5", language_code: "ar", text: "Çeviri en-02 مصعد tamam.", voice_settings: { speed: 1 } });
    expect(io.stdout).toContain("ok claude-opus-5-5@low+fast markers: kept in 1 of 1 flagged sentences (need 1)");
    expect(io.stdout).toMatch(/eleven_flash_v2_5: 2 requests, \d+ characters/);
  });
});

// ---------------------------------------------------------------------------------------------
// Full stage skeleton (12b)
// ---------------------------------------------------------------------------------------------

/** A WAV file around 16-bit samples; the format fields can be overridden to test rejections. */
function wav(pcm: Buffer, o: { rate?: number; channels?: number; bits?: number; format?: number } = {}): Buffer {
  const h = Buffer.alloc(44);
  h.write("RIFF", 0, "ascii"); h.writeUInt32LE(36 + pcm.length, 4); h.write("WAVE", 8, "ascii");
  h.write("fmt ", 12, "ascii"); h.writeUInt32LE(16, 16);
  h.writeUInt16LE(o.format ?? 1, 20); h.writeUInt16LE(o.channels ?? 1, 22);
  h.writeUInt32LE(o.rate ?? 16000, 24); h.writeUInt32LE((o.rate ?? 16000) * 2, 28);
  h.writeUInt16LE(2, 32); h.writeUInt16LE(o.bits ?? 16, 34);
  h.write("data", 36, "ascii"); h.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([h, pcm]);
}

/** A recogniser double that "hears" `text` once enough audio arrived, and answers finalize with an endpoint. */
function talkingStt(o: { text: string; lang: string; afterBytes?: number; confidence?: number; failOpen?: boolean }) {
  const opened: { languages: [string, string]; bytes: number }[] = [];
  const factory: SttFactory = async ({ languages }) => {
    if (o.failOpen === true) throw new SttError("stt http 401", { status: 401 });
    const rec = { languages, bytes: 0 };
    opened.push(rec);
    let cb: ((t: SttToken[]) => void) | undefined;
    let heard = false;
    const stream: SttStream = {
      sendAudio: pcm => {
        rec.bytes += pcm.length;
        if (heard || rec.bytes < (o.afterBytes ?? 3200)) return;
        heard = true;
        const tokens = finalTokens(o.text, o.lang).map(t => (o.confidence === undefined ? t : { ...t, confidence: o.confidence }));
        queueMicrotask(() => cb?.([...tokens, END]));
      },
      finalize: () => queueMicrotask(() => cb?.([{ text: "", isFinal: true, endpoint: true }])),
      keepAlive: () => {},
      close: async () => {},
      onTokens: f => { cb = f; },
      onError: () => {},
    };
    return stream;
  };
  return { factory, opened };
}

const echoTranslator: Translator = {
  async *translate(r: TranslateRequest) {
    await Promise.resolve();
    yield "ترجمة: ";
    yield r.source;
  },
};

describe("full stage skeleton", () => {
  let dir: string;
  beforeEach(() => { dir = mkdtempSync(join(tmpdir(), "bench-")); });
  afterEach(() => { rmSync(dir, { recursive: true, force: true }); });

  test("WAV: 16 kHz 16-bit mono PCM is read; anything else is named", () => {
    const pcm = Buffer.alloc(3200, 1);
    expect(parseWav(wav(pcm))).toEqual(pcm);
    expect(parseWav(wav(Buffer.alloc(3201, 1))).length).toBe(3200);
    expect(() => parseWav(wav(pcm, { rate: 44100 }))).toThrow("44100 Hz, expected 16000");
    expect(() => parseWav(wav(pcm, { channels: 2 }))).toThrow("2 channels, expected mono");
    expect(() => parseWav(wav(pcm, { bits: 8 }))).toThrow("8-bit samples, expected 16");
    expect(() => parseWav(wav(pcm, { format: 3 }))).toThrow("audio format 3, expected PCM");
    expect(() => parseWav(Buffer.from("not a wav file"))).toThrow("not a RIFF/WAVE file");
  });

  test("clips: .wav and .pcm by name, language and guest from the file name, --limit applied", () => {
    writeFileSync(join(dir, "tr-hello.wav"), wav(Buffer.alloc(32000)));
    writeFileSync(join(dir, "ar-en-question.pcm"), Buffer.alloc(16000));
    writeFileSync(join(dir, "noise.wav"), wav(Buffer.alloc(6400)));
    writeFileSync(join(dir, "notes.txt"), "ignored");
    const clips = loadClips(dir);
    expect(clips.map(c => [c.name, c.lang, c.guest, c.seconds])).toEqual([
      ["ar-en-question.pcm", "ar", "en", 0.5], ["noise.wav", undefined, "tr", 0.2], ["tr-hello.wav", "tr", "tr", 1],
    ]);
    expect(loadClips(dir, 1)).toHaveLength(1);
    expect(clipLang("arabic.wav")).toBeUndefined();
    writeFileSync(join(dir, "odd.pcm"), Buffer.alloc(3));
    expect(() => loadClips(dir)).toThrow("odd.pcm: odd byte length");
    expect(() => loadClips(join(dir, "missing"))).toThrow();
  });

  test("Soniox contract run: tokens, finalize → endpoint, and the plan's assertions", async () => {
    const clip: Clip = { name: "tr-hello.wav", lang: "tr", guest: "tr", pcm: Buffer.alloc(6400), seconds: 0.2 };
    const stt = talkingStt({ text: "Merhaba nasılsınız", lang: "tr" });
    const run = await sonioxContractRun(stt.factory, clip, { paceMs: 0, endpointWaitMs: 1000 });
    expect(stt.opened[0]).toEqual({ languages: ["ar", "tr"], bytes: 6400 });
    expect(sonioxChecks(clip, run).map(c => `${c.status} ${c.name}`)).toEqual([
      "ok soniox tr-hello.wav accepts config", "ok soniox tr-hello.wav language", "ok soniox tr-hello.wav confidence", "ok soniox tr-hello.wav finalize",
    ]);

    const refused = await sonioxContractRun(talkingStt({ text: "x", lang: "tr", failOpen: true }).factory, clip, { paceMs: 0, endpointWaitMs: 10 });
    expect(sonioxChecks(clip, refused)).toEqual([{ status: "FAIL", name: "soniox tr-hello.wav accepts config", detail: "open failed: stt http 401" }]);
  });

  test("Soniox assertions as functions", () => {
    const t = (text: string, language?: string, confidence?: number): SttToken => ({ text, isFinal: true, ...(language === undefined ? {} : { language }), ...(confidence === undefined ? {} : { confidence }) });
    expect(sonioxLanguages("c", [t("Merhaba", "tr", 0.9), t(" OK", "en", 0.9)], "tr").status).toBe("FAIL"); // 1 of 2
    expect(sonioxLanguages("c", [...Array.from({ length: 9 }, () => t(" a", "tr")), t(" OK", "en")], "tr").status).toBe("ok");
    expect(sonioxLanguages("c", [t("Merhaba")], "tr").detail).toBe("1 of 1 final tokens carry no language");
    expect(sonioxLanguages("c", [{ text: "x", isFinal: false, language: "tr" }], "tr").detail).toBe("no final word token");
    expect(sonioxConfidence("c", [t("a", "tr", 0.5), t("b", "tr", 1)]).status).toBe("ok");
    expect(sonioxConfidence("c", [t("a", "tr", 1.5), t("b", "tr")]).detail).toBe("2 of 2 final tokens carry no confidence in 0–1");
    expect(sonioxFinalizeEndpoint("c", [t("a"), END]).status).toBe("ok");
    expect(sonioxFinalizeEndpoint("c", [t("a")]).status).toBe("FAIL");
    expect(sonioxAcceptsConfig("c", { streamError: new SttError("stt error 400") }).detail).toBe("stream error: stt error 400");
    expect(sonioxNewestModel("stt-rt-v5", ["stt-async-v4", "stt-rt-v4", "stt-rt-v5"]).status).toBe("ok");
    expect(sonioxNewestModel("stt-rt-v5", ["stt-rt-v5", "stt-rt-v6"])).toMatchObject({ status: "FAIL", detail: "stt-rt-v5 is older than stt-rt-v6" });
    expect(sonioxNewestModel("stt-rt-v5", []).status).toBe("skip");
  });

  test("one clip through the real Session: heard text, translation and the session's timing in one row", async () => {
    const clip: Clip = { name: "tr-hello.wav", lang: "tr", guest: "tr", pcm: Buffer.alloc(16000), seconds: 0.5 };
    const stt = talkingStt({ text: "Merhaba nasılsınız", lang: "tr" });
    const out = await runClipThroughSession(clip, "cand", {
      stt: stt.factory, translator: echoTranslator, alternatives: new ScriptedAlternatives({}), tts: new SilentTts(5),
    }, cfg, { paceMs: 0, tailMs: 200, quietMs: 100, maxWaitMs: 5000 });
    expect(out.rows).toHaveLength(1);
    const row = out.rows[0]!;
    expect(row).toMatchObject({ candidate: "cand", pair: "tr→ar", source: "Merhaba nasılsınız", output: "ترجمة: Merhaba nasılsınız" });
    expect(row.ms.firstText).toBeGreaterThanOrEqual(0);
    expect(row.ms.firstAudio).toBeGreaterThanOrEqual(row.ms.firstText!);
    expect(out.errors).toEqual([]);
    expect(out.messages.some(m => m.type === "audio.end")).toBe(true);
    expect(stt.opened[0]!.languages).toEqual(["ar", "tr"]);
  });

  test("runBench --stage full: contract lines, one row per utterance and run, Soniox seconds charged", async () => {
    writeFileSync(join(dir, "tr-hello.wav"), wav(Buffer.alloc(16000)));
    const stt = talkingStt({ text: "Merhaba nasılsınız", lang: "tr" });
    const wiring: Wiring = {
      translator: () => echoTranslator,
      alternatives: () => new ScriptedAlternatives({}),
      tts: () => new SilentTts(5),
      stt: () => stt.factory,
    };
    const { io, sink } = captureIo();
    const args = parseArgs(["--stage", "full", "--audio", dir, "--models", "claude-opus-5-5@low,claude-haiku-5-5", "--tts-models", "eleven_flash_v2_5,eleven_v4_turbo"]);
    const code = await runBench(args, { cfg, prices: PRICES, wiring, io: sink, fullSession: { paceMs: 0, tailMs: 200, quietMs: 100, maxWaitMs: 5000 } });
    expect(code).toBe(0);
    expect(io.stdout).toContain("| endpoint→first text ms |");
    for (const cand of ["claude-opus-5-5@low + eleven_flash_v2_5", "claude-haiku-5-5 + eleven_flash_v2_5", "claude-opus-5-5@low + eleven_v4_turbo"]) {
      expect(io.stdout).toMatch(new RegExp(`\\| ${cand.replace(/[+.]/g, "\\$&")} \\| tr-hello\\.wav u\\S* \\| tr→ar \\| \\d+ \\|`));
    }
    expect(io.stdout).toContain("ok soniox tr-hello.wav finalize: an endpoint token followed finalize");
    expect(io.stdout).toContain("skip soniox model: check by hand that stt-rt-v5 is the newest real-time model");
    expect(io.stdout).toMatch(/soniox: 4 requests, \d+\.\d s of audio/); // the contract run and three session runs
    expect(stt.opened.length).toBeGreaterThanOrEqual(4);
  });
});
