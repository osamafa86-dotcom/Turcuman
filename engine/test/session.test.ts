import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { loadConfig, type Config } from "../src/config.js";
import { encodeServerMsg, type ClientMsg, type Lang } from "../src/protocol.js";
import { Session } from "../src/session/session.js";
import { scriptedFactory, type ScriptedStt } from "../src/stt/fake.js";
import { SttError, type SttFactory, type SttStream } from "../src/stt/types.js";
import { ScriptedAlternatives, ScriptedTranslator } from "../src/translate/fake.js";
import { TranslationError, type AlternativesProvider, type AlternativesRequest, type TranslateRequest } from "../src/translate/types.js";
import { ScriptedTts } from "../src/tts/fake.js";
import { TtsError, type Tts, type TtsRequest } from "../src/tts/types.js";
import { END, finalTokens, frame, loadFixture, normalize, type Rec } from "./fixtures.js";

// ---------------------------------------------------------------------------------------------
// Harness

type Hello = Extract<ClientMsg, { type: "hello" }>;
const HELLO: Hello = { type: "hello", v: 1, mine: "ar", guest: "tr", mode: "auto", speak: true, voice: "calm", rate: 1 };
// Dummy values: loadConfig insists on every secret being set; nothing here talks to a vendor.
// The fixtures flag a word with confidence 0.3, so the threshold is set above it (R88: the default
// now follows the speech-to-text vendor).
const config = loadConfig({
  SONIOX_API_KEY: "test", GEMINI_API_KEY: "test", ELEVENLABS_API_KEY: "test",
  APP_TOKEN: "test-app-token-0123456789abcdef", VOICE_CALM_ID: "calm", VOICE_CLEAR_ID: "clear", FLAG_CONFIDENCE: "0.6",
});

interface HarnessOpts {
  now?: () => number;
  tts?: Tts;
  alternatives?: AlternativesProvider;
  failConnect?: number;
  dailyRemainingS?: number;
  /** How long the fake translator takes before its first text (0: microtasks only). */
  translateMs?: number;
  /** Settings that differ from `config`. */
  config?: Partial<Config>;
}

const live: Harness[] = [];

async function* after<T>(ms: number, items: AsyncIterable<T>): AsyncGenerator<T> {
  await new Promise<void>(r => { setTimeout(r, ms); });
  yield* items;
}

class Harness {
  readonly clock = { t: 1_000_000 };
  readonly stt: { factory: SttFactory; streams: ScriptedStt[] };
  /** First byte of every audio frame sent to any recogniser stream, in order. */
  readonly framesSent: number[] = [];
  /** The note callback the session registered on each recogniser stream, in order. */
  readonly notes: Parameters<NonNullable<SttStream["onNote"]>>[0][] = [];
  readonly translator: { script: Record<string, (string | Error)[] | Error>; requests: TranslateRequest[] };
  readonly altScript: Record<string, string[]> = {};
  readonly tts = new ScriptedTts();
  readonly out: Rec[] = [];
  readonly logs: { event: string; fields: Record<string, string | number | boolean> }[] = [];
  /** Wire-level violations seen by the fake socket: invalid messages, markers, odd or stray audio. */
  readonly invalid: string[] = [];
  readonly session: Session;
  private greeted = false;
  private endedWith: { code: number; reason: string } | undefined;

  constructor(o: HarnessOpts = {}) {
    const stt = scriptedFactory({ failConnect: o.failConnect ?? 0 });
    const factory: SttFactory = async cfg => {
      const s: SttStream = await stt.factory(cfg);
      s.onNote = cb => { this.notes.push(cb); };
      const send = s.sendAudio.bind(s);
      s.sendAudio = (pcm: Buffer): void => { this.framesSent.push(pcm[0] ?? -1); send(pcm); };
      return s;
    };
    this.stt = { factory, streams: stt.streams };
    const script: Record<string, (string | Error)[] | Error> = {};
    const inner = new ScriptedTranslator(script);
    const requests: TranslateRequest[] = [];
    this.translator = { script, requests };
    const translator = {
      translate(req: TranslateRequest, signal: AbortSignal): AsyncIterable<string> {
        requests.push(structuredClone(req));
        // Unscripted sources get a default translation, so tests only script what they look at.
        if (!Object.hasOwn(script, req.source)) script[req.source] = [`${req.source.replace(/[⟦⟧]/gu, "")} `, "translated."];
        const deltas = inner.translate(req, signal);
        return o.translateMs === undefined ? deltas : after(o.translateMs, deltas);
      },
    };
    let audioOf: string | undefined;
    this.session = new Session({
      stt: factory,
      translator,
      alternatives: o.alternatives ?? new ScriptedAlternatives(this.altScript),
      tts: o.tts ?? this.tts,
      config: { ...config, ...o.config },
      now: o.now ?? (() => this.clock.t),
      sessionId: "s-test",
      ...(o.dailyRemainingS !== undefined ? { dailyRemainingS: o.dailyRemainingS } : {}),
      send: msg => {
        try { encodeServerMsg(msg); } catch (e) { this.invalid.push(`${msg.type}: ${(e as Error).message}`); }
        if (msg.type === "audio.start") {
          if (audioOf !== undefined) this.invalid.push(`audio.start ${msg.id} inside ${audioOf}`);
          audioOf = msg.id;
        }
        if (msg.type === "audio.end") {
          if (audioOf !== msg.id) this.invalid.push(`audio.end ${msg.id} without audio.start`);
          audioOf = undefined;
        }
        this.out.push({ ...msg });
      },
      sendAudio: pcm => {
        if (pcm.length % 2 !== 0) this.invalid.push(`odd audio frame of ${pcm.length} bytes`);
        if (audioOf === undefined) this.invalid.push("audio outside audio.start/audio.end");
        this.out.push({ binary: true, bytes: pcm.length, binaryOf: audioOf });
      },
      log: (event, fields) => { this.logs.push({ event, fields }); },
    });
    void this.session.ended.then(e => { this.endedWith = e; });
    live.push(this);
  }

  /** The newest recogniser stream if the session still has it open. */
  current(): ScriptedStt | undefined {
    const s = this.stt.streams.at(-1);
    return s !== undefined && !s.closed ? s : undefined;
  }

  settle(): Promise<void> { return this.session.whenIdle(); }

  async hello(over: Partial<Hello> = {}): Promise<void> {
    await this.session.handle({ ...HELLO, ...over });
    this.greeted = true;
    await this.settle();
  }

  /**
   * One utterance heard as final tokens plus an endpoint. Opens the recogniser first if needed, but
   * does not wait for the translation, so back-to-back calls queue utterances behind each other.
   */
  async say(text: string, lang: Lang, o: { flag?: string } = {}): Promise<void> {
    if (!this.greeted) await this.hello();
    const wasOpen = this.current() !== undefined;
    this.session.audio(frame());
    if (!wasOpen) await this.settle();
    const s = this.current();
    if (s === undefined) throw new Error("recogniser is not open");
    s.emit([...finalTokens(text, lang, (a, b) => o.flag !== undefined && text.slice(a, b).includes(o.flag)), END]);
  }

  /** Non-final tokens: opens (or extends) an utterance without ending it. */
  partial(text: string, lang: Lang): void {
    const s = this.current();
    if (s === undefined) throw new Error("recogniser is not open");
    s.emit([{ text, isFinal: false, language: lang }]);
  }

  types(): (string | undefined)[] { return this.out.map(o => (o.binary ? "binary" : o.type)); }
  /** Whether `ended` has resolved. */
  done(): boolean { return this.endedWith !== undefined; }
  ofId(id: string): (string | undefined)[] {
    return this.out.filter(o => o.id === id || o.binaryOf === id).map(o => (o.binary ? "binary" : o.type));
  }
  audioBytes(id: string): number {
    return this.out.filter(o => o.binary && o.binaryOf === id).reduce((n, o) => n + (o.bytes ?? 0), 0);
  }
}

const harness = (o: HarnessOpts = {}): Harness => new Harness(o);

/** Polls microtasks; every fake here completes through microtasks only. */
async function until(cond: () => boolean, label: string): Promise<void> {
  for (let i = 0; i < 20_000; i++) {
    if (cond()) return;
    await Promise.resolve();
  }
  throw new Error(`timed out waiting for ${label}`);
}

/** Speech whose first request yields one chunk and then waits for open() (or an abort). */
class GatedTts implements Tts {
  readonly requests: TtsRequest[] = [];
  private release!: () => void;
  private readonly gate = new Promise<void>(r => { this.release = r; });
  private held = false;

  async *synthesize(req: TtsRequest, signal: AbortSignal): AsyncGenerator<Buffer> {
    this.requests.push({ ...req });
    await Promise.resolve();
    if (signal.aborted) return;
    yield Buffer.alloc(4800);
    if (!this.held) {
      this.held = true;
      await new Promise<void>(r => { void this.gate.then(r); signal.addEventListener("abort", () => r(), { once: true }); });
      if (signal.aborted) return;
    }
    yield Buffer.alloc(4800);
  }

  open(): void { this.release(); }
}

/** Speech that holds every request, before any audio, until the test ends it with "ok" (one chunk) or "fail". */
class HeldTts implements Tts {
  readonly requests: string[] = [];
  readonly held = new Map<string, (outcome: "ok" | "fail") => void>();

  async *synthesize(req: TtsRequest, signal: AbortSignal): AsyncGenerator<Buffer> {
    this.requests.push(req.text);
    const outcome = await new Promise<"ok" | "fail" | "aborted">(r => {
      this.held.set(req.text, r);
      signal.addEventListener("abort", () => r("aborted"), { once: true });
    });
    this.held.delete(req.text);
    if (outcome === "aborted") return;
    if (outcome === "fail") throw new TtsError("tts http 500", { status: 500 });
    yield Buffer.alloc(4800);
  }

  end(text: string, outcome: "ok" | "fail"): void {
    const r = this.held.get(text);
    if (r === undefined) throw new Error(`no request held for "${text}"`);
    r(outcome);
  }
}

/** Speech that takes `ms` for every piece before its one chunk of audio. */
class SlowTts implements Tts {
  readonly requests: string[] = [];
  constructor(private readonly ms: number) {}

  async *synthesize(req: TtsRequest, signal: AbortSignal): AsyncGenerator<Buffer> {
    this.requests.push(req.text);
    await new Promise<void>(r => {
      const timer = setTimeout(r, this.ms);
      signal.addEventListener("abort", () => { clearTimeout(timer); r(); }, { once: true });
    });
    if (!signal.aborted) yield Buffer.alloc(4800);
  }
}

/** Alternatives that resolve when the test says so. */
class DeferredAlternatives implements AlternativesProvider {
  readonly calls: { req: AlternativesRequest; signal: AbortSignal; resolve: (o: string[]) => void; reject: (e: Error) => void }[] = [];
  alternatives(req: AlternativesRequest, signal: AbortSignal): Promise<string[]> {
    return new Promise((resolve, reject) => {
      this.calls.push({ req, signal, resolve, reject });
      signal.addEventListener("abort", () => reject(new Error("aborted")), { once: true });
    });
  }
}

let h: Harness;
beforeEach(() => { h = harness(); });
afterEach(async () => {
  const all = live.splice(0);
  for (const x of all) await x.session.close();
  vi.useRealTimers();
  for (const x of all) expect(x.invalid).toEqual([]);
});

// ---------------------------------------------------------------------------------------------
// Fixture replay (task-10 rulings, "Fixture replay"): the loader lives in fixtures.ts, shared with
// the server tests; here it drives the session directly.

async function runFixture(name: string, x: Harness): Promise<{ got: unknown[]; want: unknown[] }> {
  const fx = loadFixture(name, config.ttsMinChunk);
  Object.assign(x.translator.script, fx.translations);
  Object.assign(x.altScript, fx.alternatives);
  Object.assign(x.tts.failures, fx.ttsFailures);
  await fx.play({
    client: msg => x.session.handle(msg),
    audio: async () => { x.session.audio(frame()); },
    tokens: tokens => {
      const s = x.current();
      if (s === undefined) throw new Error(`${name}: no open recogniser stream for tokens`);
      s.emit(tokens);
    },
    settle: () => x.settle(),
  });
  return { got: normalize(x.out), want: fx.serverLines };
}

// ---------------------------------------------------------------------------------------------

describe("Session", () => {
  test("hello: ready, idle; an unsupported pair is fatal", async () => {
    await h.hello(); expect(h.types()).toEqual(["ready", "state"]);
    expect(h.out).toEqual([{ type: "ready", v: 1, session: "s-test", maxSeconds: 1800 }, { type: "state", phase: "idle" }]);
    const g = harness(); await g.session.handle({ ...HELLO, mine: "tr", guest: "en" });
    expect(g.out.at(-1)).toMatchObject({ type: "error", code: "unsupported_pair", fatal: true });
    expect(g.out).toEqual([{ type: "error", code: "unsupported_pair", message: "unsupported language pair", fatal: true }]);
    expect((await g.session.ended).code).toBe(4400);
  });

  test("hello must come first; audio before hello is fatal too; a second hello is a non-fatal bad_message", async () => {
    const a = harness();
    await a.session.handle({ type: "pause" });
    expect(a.out).toEqual([{ type: "error", code: "bad_message", message: "bad message", fatal: true }]);
    expect(await a.session.ended).toEqual({ code: 4400, reason: "bad hello" });
    await a.session.handle(HELLO);
    expect(a.out).toHaveLength(1); // nothing after the end

    const b = harness();
    b.session.audio(frame());
    expect(b.out).toEqual([{ type: "error", code: "bad_message", message: "bad message", fatal: true }]);
    expect(await b.session.ended).toEqual({ code: 4400, reason: "bad hello" });
    expect(b.stt.streams).toHaveLength(0);

    await h.hello();
    await h.session.handle({ ...HELLO, guest: "en" });
    expect(h.out.at(-1)).toEqual({ type: "error", code: "bad_message", message: "bad message", fatal: false });
    await h.say("مرحبا", "ar");
    expect(h.stt.streams[0]!.languages).toEqual(["ar", "tr"]); // the second hello changed nothing
  });

  test.each(["rent-dialogue", "fix-a-word", "keep-a-word", "ptt", "pause-resume", "echo-and-noise", "failures"])(
    "reproduces fixture %s", async name => {
      const { got, want } = await runFixture(name, harness()); // c2s lines into the session, scripted tokens/errors into the fakes
      expect(got).toEqual(want);                               // messages equal; binary lines compared by presence and order
    });

  test("the recogniser opens on the first audio frame, not at hello", async () => {
    await h.hello(); expect(h.stt.streams).toHaveLength(0);
    h.session.audio(Buffer.alloc(1280)); await h.settle(); expect(h.stt.streams).toHaveLength(1);
    expect(h.stt.streams[0]).toMatchObject({ languages: ["ar", "tr"], audioBytes: 1280 });
  });

  test("audio that arrives while the recogniser opens is buffered up to 3 s, oldest dropped, and sent on open", async () => {
    await h.hello();
    for (let i = 0; i < 100; i++) h.session.audio(frame(i));
    await h.settle();
    expect(h.stt.streams).toHaveLength(1);
    expect(h.stt.streams[0]!.audioBytes).toBe(96_000);
    expect(h.framesSent).toEqual(Array.from({ length: 75 }, (_, i) => i + 25));
    h.session.audio(frame(200));
    expect(h.framesSent.at(-1)).toBe(200); // open: forwarded straight away
  });

  test("odd, empty and oversized audio frames are not forwarded", async () => {
    await h.hello();
    h.session.audio(Buffer.alloc(1279));
    h.session.audio(Buffer.alloc(0));
    h.session.audio(Buffer.alloc(6402));
    await h.settle();
    expect(h.stt.streams).toHaveLength(0);
    h.session.audio(Buffer.alloc(6400)); await h.settle();
    expect(h.stt.streams[0]!.audioBytes).toBe(6400);
  });

  test("push-to-talk: audio outside a press is not forwarded; release finalises", async () => {
    await h.hello({ mode: "ptt" }); h.session.audio(Buffer.alloc(1280)); await h.settle();
    expect(h.stt.streams).toHaveLength(0);
    await h.session.handle({ type: "ptt", who: "guest", down: true }); h.session.audio(Buffer.alloc(1280)); await h.settle();
    await h.session.handle({ type: "ptt", who: "guest", down: false });
    expect(h.stt.streams[0]).toMatchObject({ audioBytes: 1280, finalized: 1 });
    h.session.audio(Buffer.alloc(1280)); await h.settle();
    expect(h.stt.streams[0]!.audioBytes).toBe(1280);
  });

  test("push-to-talk: the pressed side decides the speaker; a press without speech sends nothing", async () => {
    await h.hello({ mode: "ptt" });
    await h.session.handle({ type: "ptt", who: "guest", down: true });
    await h.session.handle({ type: "ptt", who: "guest", down: false });
    expect(h.types()).toEqual(["ready", "state"]);
    await h.session.handle({ type: "ptt", who: "guest", down: true });
    h.session.audio(frame());
    // released before the recogniser finished opening: the release still finalises once it is open
    await h.session.handle({ type: "ptt", who: "guest", down: false });
    await h.settle();
    expect(h.stt.streams[0]).toMatchObject({ audioBytes: 1280, finalized: 1 });
    h.current()!.emit([...finalTokens("مرحبا يا صديقي", "ar"), END]); // Arabic words, but the guest pressed
    await h.settle();
    expect(h.out.find(o => o.type === "final")).toMatchObject({ id: "u1", who: "guest", lang: "tr" });
  });

  test("mode changes: auto→ptt stops forwarding until a press; ptt→auto stops forcing the speaker", async () => {
    await h.hello();
    h.session.audio(frame()); await h.settle();
    h.partial("مرحبا", "ar");
    await h.session.handle({ type: "config", mode: "ptt" });
    expect(h.stt.streams[0]!.finalized).toBe(1); // what was being heard is finalised under the old mode
    h.session.audio(frame()); await h.settle();
    expect(h.stt.streams[0]!.audioBytes).toBe(1280);
    await h.session.handle({ type: "ptt", who: "guest", down: true });
    h.session.audio(frame()); await h.settle();
    expect(h.stt.streams[0]!.audioBytes).toBe(2560);
    await h.session.handle({ type: "config", mode: "auto" });
    h.session.audio(frame()); await h.settle();
    expect(h.stt.streams[0]!.audioBytes).toBe(3840);
    h.current()!.emit([...finalTokens("مرحبا يا صديقي", "ar"), END]);
    await h.settle();
    expect(h.out.filter(o => o.type === "final").at(-1)).toMatchObject({ who: "me", lang: "ar" });
  });

  test("utterances are generated strictly in order and audio never interleaves", async () => {
    await h.say("u1 text", "ar"); await h.say("u2 text", "tr"); await h.settle();
    const audio = h.out.filter(o => o.type === "audio.start" || o.type === "audio.end" || o.binary).map(o => o.id ?? o.binaryOf);
    expect(audio.join(",")).toMatch(/^(u1,)+(u2,?)+$/);
    // Opening is an event of its own even when the first tokens are already final; u2 was queued
    // while u1 ran, so translating names u1's speaker (the oldest job) until u1 is done.
    expect(h.out.filter(o => o.type === "state")).toEqual([
      { type: "state", phase: "idle" },
      { type: "state", phase: "hearing", who: "me" },
      { type: "state", phase: "translating", who: "me" },
      { type: "state", phase: "hearing", who: "guest" },
      { type: "state", phase: "translating", who: "me" },
      { type: "state", phase: "translating", who: "guest" },
      { type: "state", phase: "idle" },
    ]);
    expect(h.out.findIndex(o => o.type === "delta" && o.id === "u2"))
      .toBeGreaterThan(h.out.findIndex(o => o.type === "audio.end" && o.id === "u1"));
  });

  test("speak off: no audio at all, timing has no firstAudioMs", async () => {
    await h.hello({ speak: false });
    h.clock.t += 500;
    await h.say("مرحبا يا صديقي", "ar"); await h.settle();
    expect(h.out.some(o => o.binary || o.type === "audio.start" || o.type === "audio.end")).toBe(false);
    expect(h.tts.requests).toEqual([]);
    const timing = h.out.find(o => o.type === "timing");
    expect(timing).toEqual({ type: "timing", id: "u1", endpointMs: 500, finalMs: 500, firstTextMs: 500 });
    expect(h.types().slice(-2)).toEqual(["timing", "state"]);
  });

  test("timing is measured from hello and sent after audio.end", async () => {
    await h.hello();
    h.clock.t += 1200;
    await h.say("مرحبا يا صديقي", "ar"); await h.settle();
    expect(h.ofId("u1").filter(t => t !== "binary")).toEqual(["final", "delta", "delta", "translated", "audio.start", "audio.end", "timing"]);
    expect(h.out.find(o => o.type === "timing")).toEqual({ type: "timing", id: "u1", endpointMs: 1200, finalMs: 1200, firstTextMs: 1200, firstAudioMs: 1200 });
  });

  test("translation failure mid-stream: non-fatal error, no audio for it, the next utterance still works", async () => {
    h.translator.script["bad"] = new TranslationError("translation_failed");
    await h.say("bad", "ar"); await h.say("good", "ar"); await h.settle();
    expect(h.out).toContainEqual({ type: "error", code: "translation_failed", message: expect.any(String), id: "u1", fatal: false });
    expect(h.out.some(o => o.type === "translated" && o.id === "u2")).toBe(true);
  });

  test("a failure after some deltas keeps them on the client but out of speech, timing and context", async () => {
    h.translator.script["نص أول"] = ["Yarım ", new TranslationError("translation_declined")];
    h.translator.script["نص ثاني"] = ["Bir şey ", new Error("socket hang up")];
    await h.say("نص أول", "ar"); await h.say("نص ثاني", "ar"); await h.say("نص ثالث", "ar"); await h.settle();
    expect(h.ofId("u1")).toEqual(["final", "delta", "error"]);
    expect(h.out).toContainEqual({ type: "error", code: "translation_declined", message: "translation declined", id: "u1", fatal: false });
    expect(h.ofId("u2")).toEqual(["final", "delta", "error"]);
    expect(h.out).toContainEqual({ type: "error", code: "translation_failed", message: "translation failed", id: "u2", fatal: false });
    expect(h.tts.requests.map(r => r.text)).toEqual(["نص ثالث translated."]);
    expect(h.translator.requests[2]!.context).toEqual([]);
  });

  test("an empty translation counts as translation_failed", async () => {
    h.translator.script["مرحبا"] = [];
    await h.say("مرحبا", "ar"); await h.settle();
    expect(h.ofId("u1")).toEqual(["final", "error"]);
  });

  test("speech failure: tts_failed for that id, audio.end is still sent if audio.start was", async () => {
    h.translator.script["تجربة أولى"] = ["First sentence here. ", "Second sentence here."];
    h.tts.failures["First sentence here."] = 1;
    h.translator.script["تجربة ثانية"] = ["Nothing works today."];
    h.tts.failures["Nothing works today."] = 0;
    await h.say("تجربة أولى", "ar"); await h.say("تجربة ثانية", "ar"); await h.say("تجربة ثالثة", "ar"); await h.settle();
    expect(h.ofId("u1")).toEqual(["final", "delta", "delta", "translated", "audio.start", "binary", "audio.end", "error", "timing"]);
    expect(h.out).toContainEqual({ type: "error", code: "tts_failed", message: "speech failed", id: "u1", fatal: false });
    expect(h.tts.requests.map(r => r.text)).not.toContain("Second sentence here.");
    // failing before any audio: neither audio.start nor audio.end
    expect(h.ofId("u2")).toEqual(["final", "delta", "translated", "error", "timing"]);
    expect(h.out.find(o => o.type === "timing" && o.id === "u2")).not.toHaveProperty("firstAudioMs");
    expect(h.ofId("u3")).toContain("audio.end");
    // the translations stay and go into context
    expect(h.translator.requests[2]!.context.map(e => e.target)).toEqual(["First sentence here. Second sentence here.", "Nothing works today."]);
    // M8: the log carries the vendor's status number, never the text
    expect(h.logs.filter(l => l.event === "tts_failed").map(l => l.fields)).toEqual([
      { session: "s-test", id: "u1", status: 500 }, { session: "s-test", id: "u2", status: 500 },
    ]);
  });

  test("speech is cut into sentences with previousText, in the current voice and rate", async () => {
    h.translator.script["جملة"] = ["Kısa. Bu ikinci cümle oldukça uzun. ", "Ve sonuncusu da burada."];
    await h.hello({ voice: "clear", rate: 1.15 });
    await h.say("جملة", "ar"); await h.settle();
    expect(h.tts.requests).toEqual([
      { text: "Kısa. Bu ikinci cümle oldukça uzun.", lang: "tr", voice: "woman-clear", rate: 1.15 },
      { text: "Ve sonuncusu da burada.", lang: "tr", voice: "woman-clear", rate: 1.15, previousText: "Kısa. Bu ikinci cümle oldukça uzun." },
    ]);
    await h.session.handle({ type: "config", voice: "calm", rate: 0.85 });
    await h.say("جملة ثانية", "ar"); await h.settle();
    expect(h.tts.requests.at(-1)).toMatchObject({ voice: "man-calm", rate: 0.85 });
    await h.session.handle({ type: "config", voice: "woman-calm" });
    await h.say("جملة ثالثة", "ar"); await h.settle();
    expect(h.tts.requests.at(-1)).toMatchObject({ voice: "woman-calm", rate: 0.85 });
  });

  test("a voice change while an utterance is being spoken: the sentence in flight is whole, the next sentence of it uses the new kind", async () => {
    h.translator.script["جملة"] = ["Kısa. Bu ikinci cümle oldukça uzun. ", "Ve sonuncusu da burada."];
    await h.hello({ voice: "woman-clear" });
    const inner = h.tts.synthesize.bind(h.tts);
    let switched = false;
    h.tts.synthesize = async function* (req, signal) {
      for await (const chunk of inner(req, signal)) {
        yield chunk;
        if (!switched) { switched = true; await h.session.handle({ type: "config", voice: "man-calm" }); } // the first sentence's request exists
      }
    };
    await h.say("جملة", "ar"); await h.settle();
    expect(h.tts.requests).toEqual([
      { text: "Kısa. Bu ikinci cümle oldukça uzun.", lang: "tr", voice: "woman-clear", rate: 1 },
      { text: "Ve sonuncusu da burada.", lang: "tr", voice: "man-calm", rate: 1, previousText: "Kısa. Bu ikinci cümle oldukça uzun." },
    ]);
    // the first sentence was neither cut nor repeated: its whole audio, then the second's, in one audio.start … audio.end
    const total = (60 * 24 * 2) * ("Kısa. Bu ikinci cümle oldukça uzun.".length + "Ve sonuncusu da burada.".length);
    expect(h.ofId("u1").filter(t => t === "audio.start")).toHaveLength(1);
    expect(h.out.filter(o => o.binary === true && o.binaryOf === "u1").reduce((n, o) => n + (o.bytes as number), 0)).toBe(total);
    expect(h.invalid).toEqual([]);
  });

  test("recogniser drop: reopened once silently; a second drop within 10 s is fatal stt_unavailable with close 1011", async () => {
    await h.hello(); h.session.audio(frame()); await h.settle();
    h.stt.streams[0]!.fail(new SttError("stt closed 1006", { code: "closed" })); await h.settle();
    expect(h.stt.streams[0]!.closed).toBe(true);
    expect(h.types()).toEqual(["ready", "state"]);
    expect(h.stt.streams).toHaveLength(1); // reopens on the next audio, not at once
    h.session.audio(frame()); await h.settle();
    expect(h.stt.streams).toHaveLength(2);
    expect(h.stt.streams[1]).toMatchObject({ languages: ["ar", "tr"], audioBytes: 1280 });
    h.clock.t += 10_000;
    h.stt.streams[1]!.fail(new SttError("stt closed 1006", { code: "closed" })); await h.settle();
    expect(h.out.at(-1)).toEqual({ type: "error", code: "stt_unavailable", message: "speech recognition unavailable", fatal: true });
    expect(await h.session.ended).toEqual({ code: 1011, reason: "stt unavailable" });
    expect(h.stt.streams[1]!.closed).toBe(true);
  });

  test("a drop more than 10 s after the previous one is a first drop again; failed opens count as drops", async () => {
    await h.hello(); h.session.audio(frame()); await h.settle();
    h.stt.streams[0]!.fail(new SttError("x")); await h.settle();
    h.session.audio(frame()); await h.settle();
    h.clock.t += 10_001;
    h.stt.streams[1]!.fail(new SttError("x")); await h.settle();
    expect(h.out.some(o => o.type === "error")).toBe(false);
    h.session.audio(frame()); await h.settle();
    expect(h.stt.streams).toHaveLength(3);

    const f = harness({ failConnect: 2 });
    await f.hello();
    f.session.audio(frame()); await f.settle();
    expect(f.types()).toEqual(["ready", "state"]);
    f.clock.t += 3000;
    f.session.audio(frame()); await f.settle();
    expect(f.out.at(-1)).toMatchObject({ type: "error", code: "stt_unavailable", fatal: true });
    expect((await f.session.ended).code).toBe(1011);
  });

  test("a number alone is translated and spoken", async () => {
    const x = new Harness();
    await x.say("250.", "tr");
    await x.settle();
    expect(x.out).toContainEqual({ type: "final", id: "u1", who: "me", lang: "ar", text: "250.", flags: [] });
    expect(x.out.filter(o => o.type === "dropped")).toEqual([]);
    expect(x.translator.requests.map(r => r.source)).toEqual(["250."]);
    expect(x.out.some(o => o.type === "audio.start")).toBe(true);
  });

  test("the app's own number coming back is dropped, not translated again", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    x.translator.script["250."] = ["250."];
    await x.say("250.", "tr");
    await until(() => x.out.some(o => o.binary), "u1 audio");
    await x.say("250.", "tr");
    expect(x.out).toContainEqual({ type: "dropped", id: "u2", reason: "echo" });
    expect(x.translator.requests).toHaveLength(1);
    await x.say("300.", "tr");
    tts.open();
    await x.settle();
    expect(x.out).toContainEqual(expect.objectContaining({ type: "final", id: "u3", text: "300." }));
    expect(x.translator.requests.map(r => r.source)).toEqual(["250.", "300."]);
  });

  test("R39: a withdrawn hypothesis is dropped as noise and the phase goes back to idle; one with finals stays", async () => {
    await h.hello(); h.session.audio(frame()); await h.settle();
    h.partial("hmm", "tr");
    expect(h.out.slice(-2)).toEqual([{ type: "state", phase: "hearing", who: "guest" }, { type: "partial", id: "u1", who: "guest", lang: "tr", text: "hmm" }]);
    h.current()!.emit([]);
    expect(h.out.slice(-2)).toEqual([{ type: "dropped", id: "u1", reason: "noise" }, { type: "state", phase: "idle" }]);
    const n = h.out.length;
    h.current()!.emit(finalTokens("Merhaba arkadaşım", "tr"));
    h.current()!.emit([]);
    expect(h.out.slice(n)).toEqual([
      { type: "state", phase: "hearing", who: "guest" },
      { type: "partial", id: "u2", who: "guest", lang: "tr", text: "Merhaba arkadaşım" },
    ]);
    h.current()!.emit([END]); await h.settle();
    expect(h.ofId("u2")).toContain("translated");
  });

  test("R40: in auto mode a failed open keeps the buffered audio (bounded), and the reopen sends it first, in order", async () => {
    const x = harness({ failConnect: 1 });
    await x.hello();
    for (let i = 0; i < 60; i++) x.session.audio(frame(i)); // speech while the first open fails
    await x.settle();
    expect(x.stt.streams).toHaveLength(0);
    for (let i = 60; i < 100; i++) x.session.audio(frame(i)); // the speaker goes on; the next frame reopens
    await x.settle();
    expect(x.stt.streams).toHaveLength(1);
    expect(x.framesSent).toEqual(Array.from({ length: 75 }, (_, i) => i + 25)); // 3 s, oldest dropped first
    x.session.audio(frame(200));
    expect(x.framesSent.at(-1)).toBe(200);
  });

  test("R40: in push-to-talk a failed open discards the press's audio", async () => {
    const x = harness({ failConnect: 1 });
    await x.hello({ mode: "ptt" });
    await x.session.handle({ type: "ptt", who: "me", down: true });
    for (let i = 1; i <= 3; i++) x.session.audio(frame(i));
    await x.session.handle({ type: "ptt", who: "me", down: false });
    await x.settle();
    await x.session.handle({ type: "ptt", who: "guest", down: true });
    x.session.audio(frame(9)); await x.settle();
    expect(x.framesSent).toEqual([9]);
  });

  test("M8: recogniser drops and failed closes log the vendor's numbers, never text", async () => {
    await h.hello(); h.session.audio(frame()); await h.settle();
    h.stt.streams[0]!.fail(new SttError("stt closed 1011", { code: "closed", closeCode: 1011, detail: "private words" }));
    await h.settle();
    expect(h.logs.find(l => l.event === "stt_drop")?.fields).toMatchObject({ code: "closed", closeCode: 1011 });
    h.session.audio(frame()); await h.settle();
    h.stt.streams[1]!.close = () => Promise.reject(new SttError("stt http 503", { status: 503 }));
    await h.session.handle({ type: "pause" }); await h.settle();
    expect(h.logs.find(l => l.event === "stt_close_failed")?.fields).toMatchObject({ code: "http_503", status: 503 });
    expect(JSON.stringify(h.logs)).not.toContain("private");
  });

  test("a drop closes the open utterance with what was heard; it is translated as usual", async () => {
    await h.hello(); h.session.audio(frame()); await h.settle();
    h.partial("مرحبا يا صديقي", "ar");
    h.stt.streams[0]!.fail(new SttError("x")); await h.settle();
    expect(h.out).toContainEqual({ type: "final", id: "u1", who: "me", lang: "ar", text: "مرحبا يا صديقي", flags: [] });
    expect(h.ofId("u1")).toContain("translated");
  });

  test("fix aborts speech in progress for that utterance and runs before queued utterances", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    x.altScript["القصر"] = ["العصر", "الظهر"];
    x.translator.script["ممكن أشوفه اليوم بعد ⟦القصر⟧؟"] = ["Bugün ⟦saraydan⟧ sonra görebilir miyim?"];
    x.translator.script["ممكن أشوفه اليوم بعد العصر؟"] = ["Bugün ikindiden sonra görebilir miyim?"];
    await x.say("ممكن أشوفه اليوم بعد القصر؟", "ar", { flag: "القصر" });
    await x.say("Evet tamam olur", "tr");
    await until(() => x.out.some(o => o.binary && o.binaryOf === "u1"), "u1 audio");
    expect(x.out).toContainEqual({ type: "options", id: "u1", flag: 0, options: ["العصر", "الظهر"] });
    const at = x.out.length;
    await x.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "العصر" });
    expect(x.out.slice(at)).toEqual([
      { type: "revised", id: "u1", text: "ممكن أشوفه اليوم بعد العصر؟", flags: [] },
      { type: "audio.end", id: "u1" },
    ]);
    await x.settle();
    const after = x.out.slice(at + 2);
    const ids = after.filter(o => o.type === "translated" || o.type === "audio.start").map(o => `${o.type}:${o.id}`);
    expect(ids).toEqual(["translated:u1", "audio.start:u1", "translated:u2", "audio.start:u2"]);
    expect(after).toContainEqual({ type: "translated", id: "u1", lang: "tr", text: "Bugün ikindiden sonra görebilir miyim?", flags: [] });
    expect(after.some(o => o.type === "options")).toBe(false);
    // the re-translation reuses u1's speaker and does not see its own old exchange
    const retr = x.translator.requests.find(r => r.source === "ممكن أشوفه اليوم بعد العصر؟");
    expect(retr).toMatchObject({ from: "ar", to: "tr", context: [] });
    // after both, the context holds u1's replaced exchange first, then u2
    const z = x.translator.requests.length;
    await x.say("سؤال أخير هنا", "ar"); await x.settle();
    expect(x.translator.requests[z]!.context.map(e => e.source)).toEqual(["ممكن أشوفه اليوم بعد العصر؟", "Evet tamam olur"]);
  });

  test("fix and keep are validated: unknown id, no such flag, not final", async () => {
    await h.say("مرحبا يا صديقي", "ar"); await h.settle();
    await h.session.handle({ type: "fix", id: "u9", flag: 0, replacement: "x" });
    await h.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "x" });
    await h.session.handle({ type: "keep", id: "u1", flag: 0 });
    h.partial("لسه", "ar");
    await h.session.handle({ type: "keep", id: "u2", flag: 0 });
    const errs = h.out.filter(o => o.type === "error");
    expect(errs).toEqual([
      { type: "error", code: "bad_message", message: "bad message", id: "u9", fatal: false },
      { type: "error", code: "bad_message", message: "bad message", id: "u1", fatal: false },
      { type: "error", code: "bad_message", message: "bad message", id: "u1", fatal: false },
      { type: "error", code: "bad_message", message: "bad message", id: "u2", fatal: false },
    ]);
  });

  test("keep: unflagged, the alternatives are cancelled and options never follow; a second keep or fix is refused", async () => {
    const alts = new DeferredAlternatives();
    const x = harness({ alternatives: alts });
    await x.say("ممكن أشوفه اليوم بعد القصر؟", "ar", { flag: "القصر" });
    await until(() => x.out.some(o => o.type === "translated"), "translated");
    expect(alts.calls[0]!.req).toEqual({ lang: "ar", sentence: "ممكن أشوفه اليوم بعد القصر؟", word: "القصر", context: [] });
    await x.session.handle({ type: "keep", id: "u1", flag: 0 });
    expect(x.out.at(-1)).toEqual({ type: "unflagged", id: "u1" });
    expect(alts.calls[0]!.signal.aborted).toBe(true);
    alts.calls[0]!.resolve(["العصر", "الظهر"]);
    await x.settle();
    expect(x.out.some(o => o.type === "options")).toBe(false);
    await x.session.handle({ type: "keep", id: "u1", flag: 0 });
    await x.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "العصر" });
    expect(x.out.slice(-2).map(o => o.code)).toEqual(["bad_message", "bad_message"]);
  });

  test("options arriving after translated are sent on arrival; fewer than two are not sent; failures are only logged", async () => {
    const alts = new DeferredAlternatives();
    const x = harness({ alternatives: alts });
    await x.say("ممكن أشوفه اليوم بعد القصر؟", "ar", { flag: "القصر" });
    await until(() => x.out.some(o => o.type === "timing"), "u1 done");
    alts.calls[0]!.resolve(["العصر", "الظهر", "المغرب"]);
    await x.settle();
    expect(x.out.at(-1)).toEqual({ type: "options", id: "u1", flag: 0, options: ["العصر", "الظهر"] });
    await x.say("ممكن نشوفه بكرة الصبح", "ar", { flag: "الصبح" });
    await until(() => alts.calls.length === 2, "second call");
    alts.calls[1]!.resolve(["الظهر"]);
    await x.say("ممكن تجي يوم الخميس", "ar", { flag: "الخميس" });
    await until(() => alts.calls.length === 3, "third call");
    alts.calls[2]!.reject(new Error("alternatives request failed"));
    await x.settle();
    expect(x.out.filter(o => o.type === "options")).toHaveLength(1);
    expect(x.logs.some(l => l.event === "alternatives_failed" && l.fields.id === "u3")).toBe(true);
  });

  test("a translation keeps its target flag only when paired with the source flag", async () => {
    // markers the model adds on an unflagged utterance are stripped and give no flags
    h.translator.script["مرحبا يا صديقي"] = ["⟦Merhaba⟧ arkadaşım."];
    await h.say("مرحبا يا صديقي", "ar"); await h.settle();
    expect(h.out.find(o => o.type === "translated")).toEqual({ type: "translated", id: "u1", lang: "tr", text: "Merhaba arkadaşım.", flags: [] });
    // a flagged source whose translation forgot the closing marker: no target flag, the source flag stays
    h.altScript["القصر"] = ["العصر", "الظهر"];
    h.translator.script["ممكن أشوفه اليوم بعد ⟦القصر⟧؟"] = ["Bugün ⟦saraydan sonra ", "görebilir miyim?"];
    await h.say("ممكن أشوفه اليوم بعد القصر؟", "ar", { flag: "القصر" }); await h.settle();
    expect(h.out.find(o => o.type === "translated" && o.id === "u2")).toMatchObject({ text: "Bugün saraydan sonra görebilir miyim?", flags: [] });
    expect(h.out).toContainEqual({ type: "options", id: "u2", flag: 0, options: ["العصر", "الظهر"] });
    await h.session.handle({ type: "fix", id: "u2", flag: 0, replacement: "العصر" });
    expect(h.out.at(-2)).toMatchObject({ type: "revised", id: "u2" });
  });

  test("config{guest:'en'} reopens the recogniser with [ar,en] and clears context", async () => {
    await h.say("مرحبا يا صديقي", "ar"); await h.settle();
    h.partial("كيف", "ar");
    await h.session.handle({ type: "config", guest: "en" });
    expect(h.out.slice(-2)).toEqual([{ type: "dropped", id: "u2", reason: "noise" }, { type: "state", phase: "idle" }]);
    expect(h.stt.streams[0]!.closed).toBe(true);
    await h.say("hello my friend", "en"); await h.settle();
    expect(h.stt.streams[1]!.languages).toEqual(["ar", "en"]);
    expect(h.out).toContainEqual({ type: "final", id: "u3", who: "guest", lang: "en", text: "hello my friend", flags: [] });
    expect(h.translator.requests.at(-1)).toMatchObject({ from: "en", to: "ar", context: [] });
    await h.say("أهلا وسهلا", "ar"); await h.settle();
    expect(h.translator.requests.at(-1)).toMatchObject({ from: "ar", to: "en" });
    expect(h.translator.requests.at(-1)!.context).toHaveLength(1);
    // an unsupported guest is refused and the whole config ignored
    await h.session.handle({ type: "config", guest: "ar", speak: false });
    expect(h.out.at(-1)).toEqual({ type: "error", code: "unsupported_pair", message: "unsupported language pair", fatal: false });
    await h.say("كلام آخر", "ar"); await h.settle();
    expect(h.ofId("u5")).toContain("audio.start");
  });

  test("a guest change lets running and queued jobs finish in their own pair", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    await x.say("مرحبا يا صديقي", "ar"); await x.say("نعم أكيد", "ar");
    await until(() => x.out.some(o => o.type === "audio.start"), "u1 audio");
    await x.session.handle({ type: "config", guest: "en" });
    tts.open();
    await x.settle();
    expect(x.translator.requests.map(r => r.to)).toEqual(["tr", "tr"]);
    expect(x.ofId("u2")).toContain("audio.end");
    await x.say("hello there friend", "en"); await x.settle();
    expect(x.translator.requests.at(-1)!.context).toEqual([]); // old-pair exchanges never reach the new pair
  });

  test("speak off mid-speech ends that audio at once; timing still goes out; replays are honoured with speak off", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    await x.say("مرحبا يا صديقي", "ar"); await x.say("نعم أكيد", "ar");
    await until(() => x.out.some(o => o.binary), "u1 audio");
    const at = x.out.length;
    await x.session.handle({ type: "config", speak: false });
    expect(x.out.slice(at)).toEqual([{ type: "audio.end", id: "u1" }]);
    await x.settle();
    expect(x.ofId("u1").slice(-2)).toEqual(["audio.end", "timing"]);
    expect(x.out.find(o => o.type === "timing" && o.id === "u1")).toHaveProperty("firstAudioMs");
    expect(x.ofId("u2")).toEqual(["final", "delta", "delta", "translated", "timing"]);
    await x.session.handle({ type: "speak", id: "r1", text: "Merhaba, nasılsın?", lang: "tr" });
    await x.settle();
    expect(x.ofId("r1")).toEqual(["audio.start", "binary", "binary", "audio.end"]);
  });

  test("speak{id:'r1'} replays text as audio.start r1 … audio.end r1 without translation", async () => {
    await h.hello();
    await h.session.handle({ type: "speak", id: "r1", text: "Merhaba, nasılsın?", lang: "tr" });
    await h.settle();
    expect(h.types().slice(2).filter(t => t !== "binary")).toEqual(["audio.start", "audio.end"]);
    expect(h.ofId("r1")[0]).toBe("audio.start");
    expect(h.ofId("r1")).toContain("binary");
    expect(h.translator.requests).toEqual([]);
    expect(h.tts.requests).toEqual([{ text: "Merhaba, nasılsın?", lang: "tr", voice: "man-calm", rate: 1 }]);
    // no letter and no digit → bad_message; speech failure → tts_failed for the replay id
    await h.session.handle({ type: "speak", id: "r2", text: "⟦…⟧ ?!", lang: "tr" });
    expect(h.out.at(-1)).toEqual({ type: "error", code: "bad_message", message: "bad message", id: "r2", fatal: false });
    h.tts.failures["Tekrar söyler misin?"] = 0;
    await h.session.handle({ type: "speak", id: "r3", text: "Tekrar söyler misin?", lang: "tr" });
    await h.settle();
    expect(h.out.at(-1)).toEqual({ type: "error", code: "tts_failed", message: "speech failed", id: "r3", fatal: false });
    expect(h.out.some(o => o.type === "state" && o !== h.out[1])).toBe(false); // replays never change the phase
  });

  test("a replay of a number is spoken: digits are speech", async () => {
    await h.hello();
    await h.session.handle({ type: "speak", id: "r1", text: "250.", lang: "tr" });
    await h.settle();
    expect(h.out.filter(o => o.type === "error")).toEqual([]);
    expect(h.ofId("r1").filter(t => t !== "binary")).toEqual(["audio.start", "audio.end"]);
    expect(h.ofId("r1")).toContain("binary");
    expect(h.tts.requests.map(r => r.text)).toEqual(["250."]);
  });

  test("B5: a replay id that does not match ^r[\\w-]{1,32}$ is a bad message, never echoed back or voiced", async () => {
    await h.hello();
    for (const id of ["x1", "r", "r 1", `r${"a".repeat(33)}`]) {
      await h.session.handle({ type: "speak", id, text: "Merhaba", lang: "tr" });
      expect(h.out.at(-1)).toEqual({ type: "error", code: "bad_message", message: "bad message", fatal: false });
    }
    await h.settle();
    expect(h.tts.requests).toEqual([]);
  });

  test("R53: at most 3 replays wait or play at once; a 4th speak is a non-fatal bad_message, and ended, failed and cancelled replays free their slot", async () => {
    const tts = new HeldTts();
    const x = harness({ tts });
    await x.hello();
    const text = (n: number): string => `Tekrar söyle ${n}`;
    const speak = async (n: number): Promise<void> => { await x.session.handle({ type: "speak", id: `r${n}`, text: text(n), lang: "tr" }); };
    const refused = (n: number): unknown => ({ type: "error", code: "bad_message", message: "bad message", id: `r${n}`, fatal: false });
    const errors = (): Rec[] => x.out.filter(o => o.type === "error");

    for (const n of [1, 2, 3]) await speak(n);
    await until(() => tts.held.has(text(1)), "r1 to be synthesised");
    expect(errors()).toEqual([]);
    await speak(4);
    expect(x.out.at(-1)).toEqual(refused(4));

    // A replay whose speech ends frees its slot.
    tts.end(text(1), "ok");
    await until(() => tts.held.has(text(2)), "r2 to be synthesised");
    await speak(5);
    await speak(6);
    expect(errors()).toEqual([refused(4), refused(6)]);

    // A replay whose speech fails frees its slot.
    tts.end(text(2), "fail");
    await until(() => tts.held.has(text(3)), "r3 to be synthesised");
    await speak(7);
    await speak(8);
    expect(errors()).toEqual([refused(4), refused(6), { type: "error", code: "tts_failed", message: "speech failed", id: "r2", fatal: false }, refused(8)]);

    // Pause cancels the playing and waiting replays (r3, r5, r7), which frees every slot.
    await x.session.handle({ type: "pause" });
    await x.session.handle({ type: "resume" });
    for (const n of [9, 10, 11, 12]) await speak(n);
    expect(errors().at(-1)).toEqual(refused(12));
    expect(errors()).toHaveLength(5);

    for (const n of [9, 10, 11]) {
      await until(() => tts.held.has(text(n)), `r${n} to be synthesised`);
      tts.end(text(n), "ok");
    }
    await x.settle();
    // Refused replays were never queued: no speech request, no audio for them.
    expect(tts.requests).toEqual([1, 2, 3, 9, 10, 11].map(text));
    for (const n of [4, 6, 8, 12]) expect(x.ofId(`r${n}`)).toEqual(["error"]);
    for (const n of [1, 9, 10, 11]) expect(x.ofId(`r${n}`)).toEqual(["audio.start", "binary", "audio.end"]);
    expect(x.done()).toBe(false);
  });

  test("a replay queues behind a running utterance and its echo is registered", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    await x.say("مرحبا يا صديقي", "ar");
    await until(() => x.out.some(o => o.binary), "u1 audio");
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    tts.open();
    await x.settle();
    const audio = x.out.filter(o => o.type === "audio.start" || o.type === "audio.end").map(o => `${o.type}:${o.id}`);
    expect(audio).toEqual(["audio.start:u1", "audio.end:u1", "audio.start:r1", "audio.end:r1"]);
    // the replay played on the speaker; hearing it back is echo
    await x.say("Evet hâlâ kiralık mı", "tr"); await x.settle();
    expect(x.out.at(-2)).toEqual({ type: "dropped", id: "u2", reason: "echo" });
  });

  test("pause aborts work in progress, ends open audio, drops the heard utterance; paused refuses fix and speak", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    x.altScript["القصر"] = ["العصر", "الظهر"];
    await x.say("ممكن أشوفه اليوم بعد القصر؟", "ar", { flag: "القصر" });
    await x.say("نعم أكيد", "ar");
    await until(() => x.out.some(o => o.binary), "u1 audio");
    x.partial("وكمان", "ar");
    const at = x.out.length;
    await x.session.handle({ type: "pause" });
    expect(x.out.slice(at)).toEqual([
      { type: "audio.end", id: "u1" },
      { type: "dropped", id: "u3", reason: "noise" },
      { type: "state", phase: "paused" },
    ]);
    expect(x.stt.streams[0]!.closed).toBe(true);
    tts.open();
    await x.settle();
    expect(x.out).toHaveLength(at + 3); // nothing more for u1 or the dropped u2
    x.session.audio(frame()); await x.settle();
    expect(x.stt.streams).toHaveLength(1); // audio ignored while paused
    await x.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "العصر" });
    await x.session.handle({ type: "speak", id: "r1", text: "Merhaba", lang: "tr" });
    await x.session.handle({ type: "keep", id: "u1", flag: 0 });
    expect(x.out.slice(at + 3)).toEqual([
      { type: "error", code: "bad_message", message: "bad message", id: "u1", fatal: false },
      { type: "error", code: "bad_message", message: "bad message", id: "r1", fatal: false },
      { type: "unflagged", id: "u1" },
    ]);
    await x.session.handle({ type: "resume" });
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "idle" });
    await x.say("رجعنا", "ar"); await x.settle();
    expect(x.stt.streams).toHaveLength(2);
    expect(x.ofId("u4")).toContain("translated");
  });

  test("playback reports drive speaking; a lost ended report is capped at audio duration + 2 s", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    await x.say("مرحبا يا صديقي", "ar"); await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "speaking", who: "me" });
    await x.session.handle({ type: "playback", id: "u1", state: "ended" });
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "idle" });
    await x.say("Evet tamam olur", "tr"); await x.settle();
    const ms = x.audioBytes("u2") / 48;
    await x.session.handle({ type: "playback", id: "u2", state: "started" });
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "speaking", who: "guest" });
    await vi.advanceTimersByTimeAsync(ms + 1999);
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "speaking", who: "guest" });
    await vi.advanceTimersByTimeAsync(1);
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "idle" });
    // replay playback does not change the phase; unknown ids are ignored
    await x.session.handle({ type: "playback", id: "r7", state: "started" });
    await x.session.handle({ type: "playback", id: "u9", state: "started" });
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "idle" });
  });

  test("a replay whose ended report is lost stops counting as echo audio + 2 s after its audio.end; the phase is untouched", async () => {
    vi.useFakeTimers();
    const tts = new GatedTts();
    const x = harness({ tts, now: () => Date.now() });
    await x.hello();
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    await until(() => x.out.some(o => o.binary), "r1 audio");
    // the app starts playing it, then stops without reporting `ended` (backgrounded, interrupted)
    await x.session.handle({ type: "playback", id: "r1", state: "started" });
    tts.open(); await x.settle();
    const ms = x.audioBytes("r1") / 48;
    const at = x.out.length;
    await vi.advanceTimersByTimeAsync(ms + 2000 + config.echoTailMs - 1);
    expect(x.out).toHaveLength(at); // the cap went off inside this span and sent nothing: no state
    await x.say("Evet hâlâ kiralık mı", "tr"); await x.settle();
    expect(x.out).toContainEqual({ type: "dropped", id: "u1", reason: "echo" }); // window still open: cap + tail
    await vi.advanceTimersByTimeAsync(1);
    await x.say("Evet hâlâ kiralık mı", "tr"); await x.settle();
    expect(x.ofId("u2")).toContain("translated"); // closed: the same words are heard as speech again
    expect(x.out.filter(o => o.type === "dropped")).toHaveLength(1);
  });

  test("R37: an echo whose final arrives 1.5 s after playback ended is dropped, because it opened during playback", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    x.translator.script["مرحبا يا صديقي"] = ["Merhaba ", "arkadaşım nasılsın?"];
    await x.say("مرحبا يا صديقي", "ar"); await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await vi.advanceTimersByTimeAsync(800);
    x.partial("Merhaba arkadaşım", "tr"); // the app's own voice, heard while it plays
    await vi.advanceTimersByTimeAsync(700);
    await x.session.handle({ type: "playback", id: "u1", state: "ended" });
    await vi.advanceTimersByTimeAsync(1500); // endpointing silence and the network
    x.current()!.emit([...finalTokens("Merhaba arkadaşım nasılsın", "tr"), END]);
    await x.settle();
    expect(x.ofId("u2")).toEqual(["partial", "dropped"]);
    expect(x.out).toContainEqual({ type: "dropped", id: "u2", reason: "echo" });
    expect(x.translator.requests).toHaveLength(1);
  });

  test("R37: an utterance that opens 1 s after the echo window closed is translated", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    x.translator.script["مرحبا يا صديقي"] = ["Merhaba ", "arkadaşım nasılsın?"];
    await x.say("مرحبا يا صديقي", "ar"); await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await vi.advanceTimersByTimeAsync(1500);
    await x.session.handle({ type: "playback", id: "u1", state: "ended" });
    await vi.advanceTimersByTimeAsync(config.echoTailMs + 1000);
    await x.say("Merhaba arkadaşım nasılsın", "tr"); await x.settle();
    expect(x.ofId("u2")).toContain("translated");
    expect(x.out.some(o => o.type === "dropped")).toBe(false);
  });

  test("R37: an echo heard and finished before its audio.end is dropped (the window opens at audio.start)", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    x.translator.script["مرحبا يا صديقي"] = ["Merhaba ", "arkadaşım nasılsın?"];
    await x.say("مرحبا يا صديقي", "ar");
    await until(() => x.out.some(o => o.binary), "u1 audio");
    await x.say("Merhaba arkadaşım nasılsın", "tr");
    expect(x.out).toContainEqual({ type: "dropped", id: "u2", reason: "echo" });
    tts.open(); await x.settle();
    expect(x.ofId("u1").at(-1)).toBe("timing");
    expect(x.translator.requests).toHaveLength(1);
  });

  test("R38: a one-word translation heard back is echo, so 'Evet' does not ping-pong", async () => {
    const x = harness();
    x.translator.script["Evet"] = ["نعم"];
    await x.say("Evet", "tr"); await x.settle();
    expect(x.ofId("u1")).toContain("audio.end");
    await x.say("نعم", "ar"); await x.settle();
    expect(x.out).toContainEqual({ type: "dropped", id: "u2", reason: "echo" });
    expect(x.translator.requests).toHaveLength(1);
    // one heard word that is only part of a longer translation is a real reply
    h.translator.script["Evet, hâlâ kiralık"] = ["نعم، ما زال للإيجار"];
    await h.say("Evet, hâlâ kiralık", "tr"); await h.settle();
    await h.session.handle({ type: "playback", id: "u1", state: "started" });
    h.clock.t += 2500; // later than this the first word of a translation is not taken for its echo
    await h.say("نعم", "ar"); await h.settle();
    expect(h.ofId("u2")).toContain("translated");
  });

  test("the last word of a translation, opened while it plays, is echo", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    x.translator.script["مرحبا يا صديقي"] = ["Yarın sabah saat onda ", "sizi bekliyorum."];
    await x.say("مرحبا يا صديقي", "ar"); await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await vi.advanceTimersByTimeAsync(2000);
    x.partial("Bekliyorum", "tr"); // the app's own voice, heard while it plays
    await vi.advanceTimersByTimeAsync(500);
    await x.session.handle({ type: "playback", id: "u1", state: "ended" });
    await vi.advanceTimersByTimeAsync(1000);
    x.current()!.emit([...finalTokens("Bekliyorum.", "tr"), END]);
    await x.settle();
    expect(x.ofId("u2")).toEqual(["partial", "dropped"]);
    expect(x.out).toContainEqual({ type: "dropped", id: "u2", reason: "echo" });
    expect(x.translator.requests).toHaveLength(1);
    const dropped = x.logs.filter(l => l.event === "dropped");
    expect(dropped).toHaveLength(1);
    expect(dropped[0]!.fields).toMatchObject({ id: "u2", code: "echo", words: 1 });
  });

  test("echo sentences at the start of a turn are removed before it is translated", async () => {
    const x = harness();
    const X = "حسناً سأكون عندك غداً الساعة العاشرة";
    x.translator.script["Merhaba arkadaşım nasılsın"] = [X];
    await x.say("Merhaba arkadaşım nasılsın", "tr"); await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await x.say(`${X}. طيب، بستناك عند الباب بعد الظهر.`, "ar", { flag: "بستناك" }); await x.settle();
    const final = x.out.find(o => o.type === "final" && o.id === "u2")!;
    expect(final.text).toBe("طيب، بستناك عند الباب بعد الظهر.");
    const flag = (final.flags as { n: number; start: number; end: number }[])[0]!;
    expect((final.text as string).slice(flag.start, flag.end)).toBe("بستناك");
    expect(x.translator.requests.at(-1)!.source).toContain("طيب، ⟦بستناك⟧ عند الباب بعد الظهر.");
    expect(x.translator.requests.at(-1)!.source).not.toContain("سأكون");
    const trimmed = x.logs.filter(l => l.event === "echo_trimmed");
    expect(trimmed).toHaveLength(1);
    expect(trimmed[0]!.fields).toMatchObject({ id: "u2", tail: 0 });
    expect(trimmed[0]!.fields.head as number).toBeGreaterThan(0);
  });

  test("a piece split from a turn is echo-tested by the turn's open time", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    const X = "حسناً سأكون عندك غداً الساعة العاشرة";
    x.translator.script["Merhaba arkadaşım nasılsın"] = [X];
    await x.say("Merhaba arkadaşım nasılsın", "tr"); await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await vi.advanceTimersByTimeAsync(500);
    x.partial("Faturayı bu hafta", "tr"); // the turn opens while X plays
    await vi.advanceTimersByTimeAsync(500);
    await x.session.handle({ type: "playback", id: "u1", state: "ended" });
    await vi.advanceTimersByTimeAsync(config.echoTailMs + 1000); // the window is closed, the commit comes late
    x.current()!.emit([
      ...finalTokens("Faturayı bu hafta ödemeniz gerekiyor.", "tr"),
      ...finalTokens(`${X}.`, "ar").map((t, i) => (i === 0 ? { ...t, text: ` ${t.text}` } : t)),
      END,
    ]);
    await x.settle();
    const finals = x.out.filter(o => o.type === "final" && o.id !== "u1");
    expect(finals).toHaveLength(1);
    expect(finals[0]).toMatchObject({ who: "guest", lang: "tr", text: "Faturayı bu hafta ödemeniz gerekiyor." });
    expect(x.out.filter(o => o.type === "dropped")).toEqual([{ type: "dropped", id: "u3", reason: "echo" }]);
  });

  test("a piece cut off a turn that began before the app spoke is still echo-tested", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    const X = "حسناً سأكون عندك غداً الساعة العاشرة";
    x.translator.script["Merhaba arkadaşım nasılsın"] = [X];
    await x.say("Merhaba arkadaşım nasılsın", "tr"); await x.settle();
    await vi.advanceTimersByTimeAsync(10_000); // u1's window is closed
    x.partial("Faturayı bu hafta", "tr"); // the turn begins
    await vi.advanceTimersByTimeAsync(2000);
    await x.session.handle({ type: "playback", id: "u1", state: "started" }); // X plays now
    await vi.advanceTimersByTimeAsync(2000);
    x.current()!.emit([
      ...finalTokens("Faturayı bu hafta ödemeniz gerekiyor.", "tr"),
      ...finalTokens(`${X}.`, "ar").map((t, i) => (i === 0 ? { ...t, text: ` ${t.text}` } : t)),
      END,
    ]);
    await x.settle();
    const finals = x.out.filter(o => o.type === "final" && o.id !== "u1");
    expect(finals).toHaveLength(1);
    expect(finals[0]).toMatchObject({ who: "guest", lang: "tr", text: "Faturayı bu hafta ödemeniz gerekiyor." });
    expect(x.out.filter(o => o.type === "dropped")).toEqual([{ type: "dropped", id: "u3", reason: "echo" }]);
  });

  test("a commit of several turns reaches the client as one partial, then one final per turn, each translated after its own final", async () => {
    const x = harness();
    await x.hello(); x.session.audio(frame()); await x.settle();
    x.partial("Merhaba tamam evet", "tr");
    x.current()!.emit([
      ...finalTokens("Merhaba ben ev sahibiyim.", "tr"),
      ...finalTokens(" تمام.", "ar").map((t, i) => (i === 0 ? { ...t, text: ` ${t.text.trim()}` } : t)),
      ...finalTokens(" Evet.", "tr").map((t, i) => (i === 0 ? { ...t, text: ` ${t.text.trim()}` } : t)),
      END,
    ]);
    await x.settle();
    const seq = x.out.filter(o => ["partial", "final", "translated"].includes(o.type as string)).map(o => `${o.type}:${o.id}`);
    expect(seq).toEqual(["partial:u1", "final:u1", "final:u2", "final:u3", "translated:u1", "translated:u2", "translated:u3"]);
    expect(x.out.find(o => o.type === "partial")).toMatchObject({ id: "u1", text: "Merhaba tamam evet" });
    const finals = x.out.filter(o => o.type === "final");
    expect(finals.map(f => [f.id, f.who, f.text])).toEqual([
      ["u1", "guest", "Merhaba ben ev sahibiyim."], ["u2", "me", "تمام."], ["u3", "guest", "Evet."]]);
    for (const f of finals.slice(1)) expect(x.out[x.out.indexOf(f) - 1]).toMatchObject({ type: "state" }); // each new turn is announced
    for (const id of ["u1", "u2", "u3"]) {
      expect(x.out.findIndex(o => o.type === "translated" && o.id === id)).toBeGreaterThan(x.out.findIndex(o => o.type === "final" && o.id === id));
    }
  });

  test("pause closes the echo windows of everything reported playing, utterances and replays alike", async () => {
    const x = harness();
    x.translator.script["مرحبا يا صديقي"] = ["Merhaba ", "arkadaşım nasılsın?"];
    await x.say("مرحبا يا صديقي", "ar"); await x.settle();
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await x.session.handle({ type: "playback", id: "r1", state: "started" });
    // the app stops the audio on pause; no `ended` report ever comes for either
    await x.session.handle({ type: "pause" });
    await x.session.handle({ type: "resume" });
    x.clock.t += config.echoTailMs + 10_000;
    await x.say("Merhaba arkadaşım nasılsın", "tr"); await x.settle();
    await x.say("Evet hâlâ kiralık mı", "tr"); await x.settle();
    expect(x.out.filter(o => o.type === "dropped")).toEqual([]);
    expect(x.ofId("u2")).toContain("translated");
    expect(x.ofId("u3")).toContain("translated");
  });

  test("speaking yields to hearing and translating", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    await x.say("مرحبا يا صديقي", "ar");
    await until(() => x.out.some(o => o.binary), "u1 audio");
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    expect(x.out.filter(o => o.type === "state").at(-1)).toMatchObject({ phase: "translating" }); // still running
    tts.open(); await x.settle();
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "speaking", who: "me" });
    x.partial("Evet", "tr");
    expect(x.out.slice(-2)).toEqual([{ type: "state", phase: "hearing", who: "guest" }, { type: "partial", id: "u2", who: "guest", lang: "tr", text: "Evet" }]);
  });

  test("keepalive after STT_KEEPALIVE_MS without audio to an open stream", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    await x.hello(); x.session.audio(frame()); await x.settle();
    await vi.advanceTimersByTimeAsync(9_000);
    expect(x.stt.streams[0]!.keepAlives).toBe(0);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(x.stt.streams[0]!.keepAlives).toBe(1);
    x.session.audio(frame());
    await vi.advanceTimersByTimeAsync(9_000);
    expect(x.stt.streams[0]!.keepAlives).toBe(1);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(x.stt.streams[0]!.keepAlives).toBe(2);
  });

  test("R42: IDLE_S without audio ends the session with 4408 and no error; audio restarts the idle clock", async () => {
    vi.useFakeTimers();
    const a = harness({ now: () => Date.now() });
    await a.hello();
    await vi.advanceTimersByTimeAsync(100_000);
    a.session.audio(frame()); // audio restarts the idle clock
    await vi.advanceTimersByTimeAsync(119_000);
    const n = a.out.length;
    await vi.advanceTimersByTimeAsync(1_000);
    expect(await a.session.ended).toEqual({ code: 4408, reason: "session over" });
    expect(a.out).toHaveLength(n); // no error before a 4408
    expect(a.out.some(o => o.type === "error")).toBe(false);
    expect(a.stt.streams.every(s => s.closed)).toBe(true);
    expect(vi.getTimerCount()).toBe(0);
  });

  test("R42: SESSION_MAX_S reached while idle ends the session at once with 4408 and no error", async () => {
    vi.useFakeTimers();
    const b = harness({ now: () => Date.now() });
    await b.hello();
    for (let i = 0; i < 29; i++) { b.session.audio(frame()); await vi.advanceTimersByTimeAsync(60_000); }
    b.session.audio(frame());
    await vi.advanceTimersByTimeAsync(59_000);
    expect(b.done()).toBe(false);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(await b.session.ended).toEqual({ code: 4408, reason: "session over" });
    expect(b.out.some(o => o.type === "error")).toBe(false);
    expect(b.stt.streams.every(s => s.closed)).toBe(true);
    expect(vi.getTimerCount()).toBe(0);
  });

  test("R42: SESSION_MAX_S reached while hearing waits for the utterance to be translated and voiced, then 4408", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    await x.hello();
    for (let i = 0; i < 29; i++) { x.session.audio(frame()); await vi.advanceTimersByTimeAsync(60_000); }
    x.session.audio(frame()); await vi.advanceTimersByTimeAsync(59_000);
    x.partial("مرحبا يا", "ar"); // someone is speaking when the session's time is up
    await vi.advanceTimersByTimeAsync(5_000);
    expect(x.done()).toBe(false);
    expect(x.out.at(-1)).toEqual({ type: "partial", id: "u1", who: "me", lang: "ar", text: "مرحبا يا" });
    x.session.audio(frame());
    x.current()!.emit([...finalTokens("مرحبا يا صديقي", "ar"), END]);
    await x.settle();
    // translated and voiced, then idle, then the end: the sentence is not cut
    expect(x.ofId("u1").filter(t => t !== "binary")).toEqual(["partial", "final", "delta", "delta", "translated", "audio.start", "audio.end", "timing"]);
    expect(x.out.at(-1)).toEqual({ type: "state", phase: "idle" });
    expect(await x.session.ended).toEqual({ code: 4408, reason: "session over" });
    expect(x.out.some(o => o.type === "error")).toBe(false);
  });

  test("R42: a session whose time is up and that never goes quiet ends 30 s later", async () => {
    vi.useFakeTimers();
    const x = harness({ now: () => Date.now() });
    await x.hello();
    for (let i = 0; i < 29; i++) { x.session.audio(frame()); await vi.advanceTimersByTimeAsync(60_000); }
    x.session.audio(frame()); await vi.advanceTimersByTimeAsync(59_000);
    x.partial("مرحبا", "ar");
    await vi.advanceTimersByTimeAsync(1_000); // the cap is reached here, while hearing
    for (let i = 0; i < 29; i++) { x.session.audio(frame()); await vi.advanceTimersByTimeAsync(1_000); }
    expect(x.done()).toBe(false);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(await x.session.ended).toEqual({ code: 4408, reason: "session over" });
    expect(x.out.some(o => o.type === "error")).toBe(false);
  });

  test("R42: the daily remainder ends the session with error limit_reached and 4429, waiting for quiet like any time cap", async () => {
    vi.useFakeTimers();
    const limit = { type: "error", code: "limit_reached", message: "limit reached", fatal: true };
    const a = harness({ now: () => Date.now(), dailyRemainingS: 90 });
    await a.hello();
    a.session.audio(frame()); await vi.advanceTimersByTimeAsync(89_000);
    expect(a.done()).toBe(false);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(a.out.at(-1)).toEqual(limit);
    expect(await a.session.ended).toEqual({ code: 4429, reason: "limit reached" });

    // while hearing it waits; paused time does not count against the day (M-f)
    const b = harness({ now: () => Date.now(), dailyRemainingS: 90 });
    await b.hello();
    await b.session.handle({ type: "pause" });
    await vi.advanceTimersByTimeAsync(300_000);
    expect(b.done()).toBe(false);
    await b.session.handle({ type: "resume" });
    b.session.audio(frame()); await b.settle();
    await vi.advanceTimersByTimeAsync(80_000);
    b.partial("مرحبا", "ar");
    b.session.audio(frame());
    await vi.advanceTimersByTimeAsync(15_000);
    expect(b.done()).toBe(false); // over its 90 s, but someone is speaking
    b.current()!.emit([...finalTokens("مرحبا يا صديقي", "ar"), END]);
    await b.settle();
    expect(b.out.slice(-2)).toEqual([{ type: "state", phase: "idle" }, limit]);
    expect(await b.session.ended).toEqual({ code: 4429, reason: "limit reached" });
  });

  test("R34 + R42: a pause stops the idle clock and resume restarts it; SESSION_MAX_S still runs while paused", async () => {
    vi.useFakeTimers();
    const a = harness({ now: () => Date.now() });
    await a.hello();
    await vi.advanceTimersByTimeAsync(60_000); // 60 s without audio before the pause
    await a.session.handle({ type: "pause" });
    await vi.advanceTimersByTimeAsync(300_000); // a pause far longer than IDLE_S
    expect(a.done()).toBe(false);
    await a.session.handle({ type: "resume" });
    expect(a.out.at(-1)).toEqual({ type: "state", phase: "idle" });
    await vi.advanceTimersByTimeAsync(119_000); // the clock starts again at resume: the 60 s before do not count
    expect(a.done()).toBe(false);
    await vi.advanceTimersByTimeAsync(1_000); // IDLE_S of silence after resume
    expect(await a.session.ended).toEqual({ code: 4408, reason: "session over" });
    expect(a.out.some(o => o.type === "error")).toBe(false);

    const b = harness({ now: () => Date.now() });
    await b.hello();
    await b.session.handle({ type: "pause" });
    await vi.advanceTimersByTimeAsync(1_799_000);
    expect(b.done()).toBe(false);
    await vi.advanceTimersByTimeAsync(1_000); // paused is quiet: the end comes at once
    expect(await b.session.ended).toEqual({ code: 4408, reason: "session over" });
    expect(b.out.some(o => o.type === "error")).toBe(false);
    expect(vi.getTimerCount()).toBe(0);
  });

  test("M-f: pausedMs counts the time spent paused, also a pause still running at the end", async () => {
    await h.hello();
    expect(h.session.pausedMs()).toBe(0);
    await h.session.handle({ type: "pause" });
    h.clock.t += 60_000;
    expect(h.session.pausedMs()).toBe(60_000);
    await h.session.handle({ type: "resume" });
    h.clock.t += 40_000;
    await h.session.handle({ type: "pause" });
    h.clock.t += 5_000;
    await h.session.close();
    h.clock.t += 9_000; // after the end, nothing more counts
    expect(h.session.pausedMs()).toBe(65_000);
  });

  test("a recogniser stream's note is logged as it is; one from a stream already closed is not", async () => {
    await h.hello(); h.session.audio(frame()); await h.settle();
    h.notes[0]!("stt_second_try", { ms: 480, bytes: 96000, result: "text" });
    const lines = (): Harness["logs"] => h.logs.filter(l => l.event === "stt_second_try");
    expect(lines()).toEqual([{ event: "stt_second_try", fields: { session: "s-test", ms: 480, bytes: 96000, result: "text" } }]);
    await h.session.handle({ type: "pause" }); await h.settle();
    h.notes[0]!("stt_second_try", { ms: 1, bytes: 2, result: "empty" });
    expect(lines()).toHaveLength(1);
  });

  test("hello logs the pair's guest language, the mode and the voice", async () => {
    await h.hello();
    expect(h.logs.find(l => l.event === "hello")!.fields).toEqual({ session: "s-test", guest: "tr", mode: "auto", speak: true, voice: "man-calm", rate: 1 });
  });

  test("a final logs its language, speaker, word count and whether the app was speaking", async () => {
    await h.say("Merhaba, ben geldim.", "tr"); await h.settle();
    const finals = (): Harness["logs"] => h.logs.filter(l => l.event === "final");
    expect(finals()[0]!.fields).toMatchObject({ id: "u1", lang: "tr", who: "guest", words: 3, play: false, split: false });
    // the app is speaking (u1's translation) when this one opens, and it is not echo
    await h.session.handle({ type: "playback", id: "u1", state: "started" });
    await h.say("نص مختلف تماماً هنا", "ar"); await h.settle();
    expect(finals()[1]!.fields).toMatchObject({ id: "u2", lang: "ar", who: "me", words: 4, play: true, split: false });
  });

  test("a final logs how long it was open", async () => {
    await h.hello();
    h.session.audio(frame()); await h.settle();
    h.partial("Merhaba", "tr");
    h.clock.t += 1700;
    await h.say("Merhaba, ben geldim.", "tr"); await h.settle();
    expect(h.logs.find(l => l.event === "final")!.fields).toMatchObject({ id: "u1", ms: 1700 });
  });

  test("a playback report the session accepts is logged, for an utterance and for a replay; others are not", async () => {
    await h.say("Merhaba, ben geldim.", "tr"); await h.settle();
    await h.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" }); await h.settle();
    for (const id of ["u1", "u9", "r1", "r2"]) {
      for (const state of ["started", "ended"] as const) await h.session.handle({ type: "playback", id, state });
    }
    expect(h.logs.filter(l => l.event === "playback").map(l => l.fields)).toEqual([
      { session: "s-test", id: "u1", state: "started" }, { session: "s-test", id: "u1", state: "ended" },
      { session: "s-test", id: "r1", state: "started" }, { session: "s-test", id: "r1", state: "ended" },
    ]);
  });

  test("a dropped utterance logs how long it was open and whether the app was speaking", async () => {
    await h.hello();
    h.session.audio(frame()); await h.settle();
    h.partial("Merhaba arkadaşım", "tr");
    h.clock.t += 700;
    await h.session.handle({ type: "pause" }); await h.settle();
    expect(h.logs.find(l => l.event === "dropped")!.fields).toMatchObject({ id: "u1", code: "noise", words: 0, play: false, ms: 700 });
    // a drop of an utterance that never opened: 0 ms
    await h.session.handle({ type: "resume" }); await h.settle();
    (h.session as unknown as { onSegEvent(ev: unknown): void }).onSegEvent({ kind: "dropped", id: "never", reason: "noise" });
    expect(h.logs.filter(l => l.event === "dropped").at(-1)!.fields).toMatchObject({ code: "noise", play: false, ms: 0 });
  });

  test("the session's end logs the audio it received", async () => {
    await h.hello();
    h.session.audio(frame()); h.session.audio(frame());
    const loud = Buffer.alloc(1280);
    for (let i = 0; i < loud.length; i += 2) loud.writeInt16LE(3277, i);
    h.session.audio(loud);
    await h.session.handle({ type: "bye" }); await h.settle();
    const ev = h.logs.map(l => l.event);
    expect(h.logs.find(l => l.event === "audio_in")!.fields).toEqual({ session: "s-test", s: 0.1, activeS: 0, peakDb: -20 });
    expect(ev.indexOf("audio_in")).toBeLessThan(ev.indexOf("end"));
    expect(ev.filter(e => e === "audio_in")).toHaveLength(1);
  });

  test("audio_in counts frames while paused, and a silent session logs -96", async () => {
    await h.hello();
    await h.session.handle({ type: "pause" });
    const loud = Buffer.alloc(1280, 0x7f); // every sample 32639
    for (let i = 0; i < 25; i++) h.session.audio(loud); // 1 s
    await h.session.handle({ type: "bye" }); await h.settle();
    expect(h.logs.find(l => l.event === "audio_in")!.fields).toMatchObject({ s: 1, activeS: 1, peakDb: 0 });
    const q = harness(); await q.hello(); q.session.audio(frame());
    await q.session.handle({ type: "bye" });
    expect(q.logs.find(l => l.event === "audio_in")!.fields).toMatchObject({ activeS: 0, peakDb: -96 });
    const none = harness();
    await none.session.handle({ type: "bye" }).catch(() => undefined);
    expect(none.logs.some(l => l.event === "audio_in")).toBe(false);
  });

  test("a final whose event has a splitFrom the session does not know is a normal final, opened now", async () => {
    await h.hello();
    h.session.audio(frame()); await h.settle();
    expect(() => (h.session as unknown as { onSegEvent(ev: unknown): void }).onSegEvent({
      kind: "final", id: "zz", who: "guest", lang: "tr", text: "Merhaba, ben geldim.", flags: [], splitFrom: "nope",
    })).not.toThrow();
    await h.settle();
    expect(h.out.find(o => o.type === "final")).toMatchObject({ id: "u1", who: "guest", lang: "tr", text: "Merhaba, ben geldim." });
    expect(h.logs.find(l => l.event === "final")!.fields).toMatchObject({ split: true, play: false });
  });

  test("an echoed sentence removed from the start of a final takes its flag with it", async () => {
    const x = harness();
    const X = "حسناً سأكون عندك غداً الساعة العاشرة";
    x.translator.script["Merhaba arkadaşım nasılsın"] = [X];
    await x.say("Merhaba arkadaşım nasılsın", "tr"); await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await x.say(`${X}. طيب، بستناك عند الباب بعد الظهر.`, "ar", { flag: "سأكون" }); await x.settle();
    const final = x.out.find(o => o.type === "final" && o.id === "u2")!;
    expect(final.text).toBe("طيب، بستناك عند الباب بعد الظهر.");
    expect(final.flags).toEqual([]);
    expect(x.logs.filter(l => l.event === "final").at(-1)!.fields).toMatchObject({ flagged: false });
  });

  test("no log line carries the utterance's text", async () => {
    h.translator.script["Faturayı bu hafta ödemeniz gerekiyor"] = ["عليك دفع الفاتورة هذا الأسبوع"];
    await h.say("Faturayı bu hafta ödemeniz gerekiyor", "tr"); await h.settle();
    await h.say("حسناً سأدفع غداً", "ar"); await h.settle();
    await h.session.handle({ type: "bye" });
    const words = ["Faturayı", "hafta", "ödemeniz", "gerekiyor", "عليك", "الفاتورة", "الأسبوع", "حسناً", "سأدفع", "غداً"];
    for (const { fields } of h.logs) {
      for (const v of Object.values(fields)) {
        for (const w of words) expect(String(v)).not.toContain(w);
        if (typeof v === "string") expect(v).toMatch(/^[\w.-]*$/);
      }
    }
    expect(h.logs.some(l => l.event === "audio_in")).toBe(true);
  });

  test("logs never contain utterance text", async () => {
    await h.say("نص سري جداً", "ar"); await h.settle();
    expect(JSON.stringify(h.logs)).not.toContain("سري");
    h.altScript["القصر"] = ["العصر", "الظهر"];
    h.translator.script["كلام ⟦القصر⟧ مهم"] = ["Önemli ", new TranslationError("translation_failed")];
    await h.say("كلام القصر مهم", "ar", { flag: "القصر" }); await h.settle();
    await h.session.handle({ type: "fix", id: "u2", flag: 0, replacement: "العصر" });
    await h.session.handle({ type: "speak", id: "r1", text: "Gizli metin burada", lang: "tr" });
    await h.settle();
    const all = JSON.stringify(h.logs);
    for (const word of ["سري", "كلام", "القصر", "العصر", "Önemli", "Gizli"]) expect(all).not.toContain(word);
    for (const { event, fields } of h.logs) {
      expect(event).toMatch(/^[a-z_]+$/);
      for (const v of Object.values(fields)) if (typeof v === "string") expect(v).toMatch(/^[\w.-]*$/);
    }
  });

  test("close() aborts everything and closes the recogniser", async () => {
    const tts = new GatedTts();
    const x = harness({ tts });
    await x.say("مرحبا يا صديقي", "ar"); await x.say("نعم أكيد", "ar");
    await until(() => x.out.some(o => o.binary), "u1 audio");
    const n = x.out.length;
    await x.session.close();
    expect(x.stt.streams[0]!.closed).toBe(true);
    expect(await x.session.ended).toEqual({ code: 1000, reason: "closed" });
    tts.open();
    await x.settle();
    x.session.audio(frame());
    await x.session.handle({ type: "speak", id: "r1", text: "Merhaba", lang: "tr" });
    await x.settle();
    expect(x.out).toHaveLength(n);
    await x.session.close(); // idempotent
    // the server's close of the socket after a fatal end does not change the code
    const g = harness(); await g.session.handle({ type: "bye" });
    await g.session.close();
    expect(await g.session.ended).toEqual({ code: 4400, reason: "bad hello" });
  });

  test("bye ends the session with 1000 and sends nothing more", async () => {
    await h.say("مرحبا يا صديقي", "ar"); await h.settle();
    const n = h.out.length;
    await h.session.handle({ type: "bye" });
    expect(await h.session.ended).toEqual({ code: 1000, reason: "bye" });
    expect(h.out).toHaveLength(n);
    expect(h.stt.streams[0]!.closed).toBe(true);
  });

  test("a throwing step inside a recogniser callback becomes a fatal internal error instead of escaping", async () => {
    let boom = false;
    const x = harness({ now: () => { if (boom) { boom = false; throw new Error("clock failed"); } return 1_000_000; } });
    await x.hello(); x.session.audio(frame()); await x.settle();
    boom = true;
    expect(() => x.current()!.emit([{ text: "مرحبا", isFinal: false, language: "ar" }])).not.toThrow();
    expect(x.out.at(-1)).toEqual({ type: "error", code: "internal", message: "internal error", fatal: true });
    expect(await x.session.ended).toEqual({ code: 1011, reason: "internal error" });
  });

  test("marker characters heard from the recogniser or sent in a fix never reach the client", async () => {
    await h.hello(); h.session.audio(frame()); await h.settle();
    h.altScript["القصر"] = ["⟦العصر⟧", "الظهر"];
    h.current()!.emit([...finalTokens("ممكن ⟦أشوفه⟧ بعد القصر؟", "ar", (a, b) => "ممكن ⟦أشوفه⟧ بعد القصر؟".slice(a, b).includes("القصر")), END]);
    await h.settle();
    expect(h.out.find(o => o.type === "final")).toMatchObject({ text: "ممكن أشوفه بعد القصر؟" });
    expect(h.out).toContainEqual({ type: "options", id: "u1", flag: 0, options: ["العصر", "الظهر"] });
    await h.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "⟦العصر⟧" });
    expect(h.out.find(o => o.type === "revised")).toEqual({ type: "revised", id: "u1", text: "ممكن أشوفه بعد العصر؟", flags: [] });
    await h.settle();
  });
});

describe("early sentences: a finished sentence goes out before the recogniser's commit", () => {
  const FIRST = "Merhaba, ben ev sahibiyim.";
  const REST = "Yarın sabah daireye bakmaya gelirim.";

  /** The hypothesis of a speaker who goes on after `FIRST`: it has stood for 1 s when two more words follow it. */
  async function speak(h: Harness): Promise<void> {
    h.session.audio(frame());
    await h.settle();
    for (const [ms, text] of [[0, FIRST], [400, `${FIRST} Yarın sabah`], [600, `${FIRST} Yarın sabah daireye bakmaya`]] as const) {
      h.clock.t += ms;
      h.current()!.emit(finalTokens(text, "tr").map(t => ({ ...t, isFinal: false })));
    }
    await h.settle();
  }

  async function commit(h: Harness): Promise<void> {
    h.current()!.emit([...finalTokens(`${FIRST} ${REST}`, "tr"), END]);
    await h.settle();
  }

  const finals = (h: Harness) => h.out.filter(o => o.type === "final");
  const finalLogs = (h: Harness) => h.logs.filter(l => l.event === "final").map(l => l.fields);
  const scripted = (o: HarnessOpts = {}): Harness => {
    const h = harness({ config: { earlySentences: "on", ...o.config } });
    h.translator.script[FIRST] = ["مرحبا، أنا صاحب البيت."];
    h.translator.script[REST] = ["سآتي غدا صباحا لرؤية الشقة."];
    return h;
  };

  test("a sentence is translated before the recogniser's commit when the speaker goes on", async () => {
    const h = scripted();
    await h.hello();
    await speak(h);
    expect(finals(h)).toEqual([{ type: "final", id: "u1", who: "guest", lang: "tr", text: FIRST, flags: [] }]);
    expect(h.ofId("u1")).toContain("translated");

    await commit(h);
    expect(finals(h).slice(1)).toEqual([{ type: "final", id: "u2", who: "guest", lang: "tr", text: REST, flags: [] }]);
    expect(h.translator.requests.map(r => r.source)).toEqual([FIRST, REST]);
    expect(finalLogs(h)).toMatchObject([{ id: "u1", early: true }, { id: "u2", early: false }]);
    expect(h.invalid).toEqual([]);
  });

  test.each([
    ["EARLY_SENTENCES=off", { earlySentences: "off" }],
    ["another recogniser, with EARLY_SENTENCES=on", { sttVendor: "soniox", earlySentences: "on" }],
  ] as const)("with %s the same partials give one final at the commit", async (_name, over) => {
    const h = harness({ config: over });
    await h.hello();
    await speak(h);
    expect(finals(h)).toEqual([]);
    await commit(h);
    expect(finals(h)).toMatchObject([{ id: "u1", text: `${FIRST} ${REST}` }]);
    expect(finalLogs(h)).toMatchObject([{ id: "u1", early: false }]);
  });

  test("in push-to-talk nothing is final before the release", async () => {
    const h = scripted();
    await h.hello({ mode: "ptt" });
    await h.session.handle({ type: "ptt", who: "guest", down: true });
    await speak(h);
    expect(finals(h)).toEqual([]);
    await h.session.handle({ type: "ptt", who: "guest", down: false });
    await commit(h);
    expect(finals(h)).toMatchObject([{ id: "u1", who: "guest", text: `${FIRST} ${REST}` }]);
  });

  describe("speech that began over the app's voice sends nothing early", () => {
    const SOURCE = "مرحبا، أنا صاحب البيت.";
    /** The running text of the open utterance `ms` later. */
    const hear = (h: Harness, ms: number, text: string): void => {
      h.clock.t += ms;
      h.current()!.emit(finalTokens(text, "tr").map(t => ({ ...t, isFinal: false })));
    };
    /** `me` said `SOURCE`; its translation `spoken` is u1 and is playing on the phone. */
    async function playing(spoken: string): Promise<Harness> {
      const h = harness({ config: { earlySentences: "on" } });
      h.translator.script[SOURCE] = [spoken];
      await h.say(SOURCE, "ar");
      await h.settle();
      await h.session.handle({ type: "playback", id: "u1", state: "started" });
      return h;
    }
    const dropped = (h: Harness) => h.out.filter(o => o.type === "dropped");

    test("an echo whose first sentence is one word is dropped whole, not translated back", async () => {
      const ECHO = "Merhaba. Ben ev sahibiyim. Yarın sabah gelirim.";
      const h = await playing(ECHO);
      hear(h, 500, "Merhaba. Ben ev");
      hear(h, 1000, "Merhaba. Ben ev sahibiyim."); // «Merhaba.» has stood for 1 s with three words after it
      hear(h, 500, ECHO);
      h.current()!.emit([...finalTokens(ECHO, "tr"), END]);
      await h.settle();
      expect(dropped(h)).toEqual([{ type: "dropped", id: "u2", reason: "echo" }]);
      expect(finals(h).map(o => o.id)).toEqual(["u1"]);
      expect(h.translator.requests.map(r => r.source)).toEqual([SOURCE]);
      expect(h.logs.filter(l => l.event === "dropped").map(l => l.fields)).toMatchObject([{ id: "u2", code: "echo", play: true }]);
    });

    test("an echo of three sentences whose middle one is revised late, and whose commit comes after the window closed, is dropped whole", async () => {
      const A = "Merhaba, ben ev sahibiyim.", B = "Yarın sabah daireye gelirim.", C = "Saat onda sizi bekliyorum.";
      const h = await playing(`${A} ${B} ${C}`);
      hear(h, 300, `${A} Yarın sabah`);
      hear(h, 1000, `${A} Yarın sabah daireye geliriz.`);
      hear(h, 300, `${A} Yarın sabah daireye geliriz. Saat onda`);
      await h.session.handle({ type: "playback", id: "u1", state: "ended" });
      h.clock.t += config.echoTailMs + 100; // the window is closed
      hear(h, 0, `${A} ${B} Saat onda`); // the middle sentence's last word is revised: its 900 ms start again
      hear(h, 1000, `${A} ${B} Saat onda sizi`);
      h.clock.t += 1000;
      h.current()!.emit([...finalTokens(`${A} ${B} ${C}`, "tr"), END]);
      await h.settle();
      expect(dropped(h)).toEqual([{ type: "dropped", id: "u2", reason: "echo" }]);
      expect(finals(h).map(o => o.id)).toEqual(["u1"]);
      expect(h.translator.requests.map(r => r.source)).toEqual([SOURCE]);
    });

    test("a reply that begins over the app's voice waits for the pause, whole; the next one sends early again", async () => {
      const h = await playing("Merhaba, ben ev sahibiyim.");
      h.translator.script[`${FIRST} ${REST}`] = ["مرحبا، أنا صاحب البيت. سآتي غدا صباحا لرؤية الشقة."];
      h.translator.script[FIRST] = ["مرحبا، أنا صاحب البيت."];
      const reply = "Tamam, anladım efendim. Peki yarın sabah";
      hear(h, 300, reply);
      hear(h, 1000, reply);
      hear(h, 1000, `${reply} görüşürüz.`);
      expect(finals(h).map(o => o.id)).toEqual(["u1"]);
      h.current()!.emit([...finalTokens(`${reply} görüşürüz.`, "tr"), END]);
      await h.settle();
      expect(finals(h).slice(1)).toEqual([{ type: "final", id: "u2", who: "guest", lang: "tr", text: `${reply} görüşürüz.`, flags: [] }]);
      expect(finalLogs(h).at(-1)).toMatchObject({ id: "u2", play: true, early: false });
      // the phone stopped playing long ago: the next utterance is not held
      await h.session.handle({ type: "playback", id: "u1", state: "ended" });
      await h.session.handle({ type: "playback", id: "u2", state: "ended" });
      h.clock.t += 60_000;
      await speak(h);
      expect(finals(h).at(-1)).toMatchObject({ id: "u3", text: FIRST });
      expect(finalLogs(h).at(-1)).toMatchObject({ id: "u3", play: false, early: true });
    });

    test("an utterance that is whole when it first appears holds nothing back after it", async () => {
      const h = await playing("Merhaba, ben ev sahibiyim.");
      h.translator.script[FIRST] = ["مرحبا، أنا صاحب البيت."];
      // a commit with no partial before it, while the app speaks: its utterance opens and ends at once
      await h.say("Tamam, anladım efendim.", "tr");
      await h.settle();
      expect(finalLogs(h).at(-1)).toMatchObject({ id: "u2", play: true });
      await h.session.handle({ type: "playback", id: "u1", state: "ended" });
      await h.session.handle({ type: "playback", id: "u2", state: "ended" });
      h.clock.t += 60_000;
      await speak(h);
      expect(finals(h).at(-1)).toMatchObject({ id: "u3", text: FIRST });
      expect(finalLogs(h).at(-1)).toMatchObject({ id: "u3", play: false, early: true });
    });

    test("a piece cut off a held utterance at its endpoint does not hold the utterance that opens after it", async () => {
      const h = await playing("Merhaba, ben ev sahibiyim.");
      h.translator.script[FIRST] = ["مرحبا، أنا صاحب البيت."];
      hear(h, 300, "Tamam, anladım"); // u2 opens over the app's voice
      await h.session.handle({ type: "playback", id: "u1", state: "ended" });
      h.clock.t += config.echoTailMs + 100;
      // one push: the commit of two turns (u3 is cut off u2, so it began when u2 did), the endpoint, and the next speech
      h.current()!.emit([
        ...finalTokens("Tamam, anladım efendim.", "tr"),
        ...finalTokens("تمام يا صديقي العزيز.", "ar").map((t, i) => (i === 0 ? { ...t, text: ` ${t.text}` } : t)),
        END,
        ...finalTokens(`${FIRST} Yarın sabah`, "tr").map(t => ({ ...t, isFinal: false })),
      ]);
      expect(finalLogs(h)).toMatchObject([{ id: "u1" }, { id: "u2", play: true, split: false }, { id: "u3", play: true, split: true }]);
      hear(h, 900, `${FIRST} Yarın sabah`);
      expect(finals(h).at(-1)).toMatchObject({ id: "u4", text: FIRST });
      expect(finalLogs(h).at(-1)).toMatchObject({ id: "u4", play: false, early: true });
      await h.settle();
    });

    test("the rest after an early sentence opens when that sentence goes out, and is not held though the app speaks by then", async () => {
      const h = scripted({ config: { speakInGaps: "off" } });
      await h.hello();
      await speak(h); // u1 went out and is spoken over the speaker (the wait for a gap is off); u2 is open with the rest
      await h.session.handle({ type: "playback", id: "u1", state: "started" });
      const more = `${FIRST} ${REST} Saat onda`;
      hear(h, 400, more);
      hear(h, 900, `${more} olur`);
      await h.settle();
      expect(finals(h).slice(1)).toMatchObject([{ id: "u2", text: REST }]);
      expect(finalLogs(h).at(-1)).toMatchObject({ id: "u2", play: false, early: true });
      // the rest after that one opens while the app speaks, but a sentence of this run has gone out: it is not held either
      const on = `${more} olur. Peki tamam`;
      hear(h, 400, on);
      hear(h, 900, on);
      await h.settle();
      expect(finals(h).slice(2)).toMatchObject([{ id: "u3", text: "Saat onda olur." }]);
      expect(finalLogs(h).at(-1)).toMatchObject({ id: "u3", play: true, early: true });
    });
  });

  test("an endpoint at which words had gone out early logs what it did with them, in numbers", async () => {
    const h = scripted();
    await h.hello();
    await speak(h);
    const lines = () => h.logs.filter(l => l.event === "early_reconciled").map(l => l.fields);
    expect(lines()).toEqual([]);
    await commit(h);
    expect(lines()).toEqual([{ session: "s-test", sent: 4, removed: 4, whole: false, frozen: false }]);
    // an utterance of which nothing went out early logs none
    await h.say("Tamam.", "tr");
    await h.settle();
    expect(lines()).toHaveLength(1);
    const order = h.logs.map(l => l.event).filter(e => e === "early_reconciled" || e === "final");
    expect(order).toEqual(["final", "early_reconciled", "final", "final"]);
  });
});

describe("speaking in the gaps", () => {
  const A = "مرحبا يا صديقي";
  const B = "Evet şimdi sana anlatıyorum";

  beforeEach(() => { vi.useFakeTimers(); });

  /** Settings as given, the clock and the timers driven together, hello done and the recogniser open. */
  async function ready(o: HarnessOpts = {}, hello: Partial<Hello> = {}): Promise<Harness> {
    const x = harness({ now: () => Date.now(), ...o });
    await x.hello(hello);
    x.session.audio(frame());
    await x.settle();
    return x;
  }
  const pass = (ms: number): Promise<unknown> => vi.advanceTimersByTimeAsync(ms);
  const held = (x: Harness) => x.logs.filter(l => l.event === "speech_held").map(l => l.fields);
  const line = (id: string, ms: number, why: string) => ({ session: "s-test", id, ms, why });
  const at = (x: Harness, type: string, id: string): number => x.out.findIndex(o => o.type === type && o.id === id);

  /** A is final and B opens before A's translation is finished; then the translation arrives. */
  async function overlap(x: Harness, b = B): Promise<void> {
    await x.say(A, "ar");
    x.partial(b, "tr");
    expect(at(x, "translated", "u1")).toBe(-1);
    await pass(0);
    expect(at(x, "translated", "u1")).toBeGreaterThan(at(x, "partial", "u2"));
  }
  /** B's text changes every 300 ms for `ms`. */
  async function talkOn(x: Harness, ms: number): Promise<void> {
    for (let t = 300, text = B; t <= ms; t += 300) {
      await pass(300);
      text += " ve";
      x.partial(text, "tr");
    }
  }
  const commit = (x: Harness, text = B): void => { x.current()!.emit([...finalTokens(text, "tr"), END]); };

  test("held while another utterance is changing, spoken once that one is final and translated, and before its audio", async () => {
    const x = await ready();
    await overlap(x);
    await talkOn(x, 2400);
    expect(x.ofId("u1")).toEqual(["final", "delta", "delta", "translated"]);
    expect(x.tts.requests).toEqual([]);
    expect(held(x)).toEqual([]);
    commit(x);
    await x.settle();
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "final", "u2"));
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "translated", "u2"));
    expect(at(x, "audio.start", "u2")).toBeGreaterThan(at(x, "audio.end", "u1"));
    expect(held(x)).toEqual([line("u1", 2400, "free")]);
  });

  test("nothing open: the audio follows the text at once and nothing is logged", async () => {
    const x = await ready();
    await x.say(A, "ar");
    await x.settle(); // the clock does not move
    expect(at(x, "audio.start", "u1")).toBe(at(x, "translated", "u1") + 1);
    expect(held(x)).toEqual([]);
  });

  test("an open utterance whose text stops changing is stale 1500 ms after its last change", async () => {
    const x = await ready();
    await overlap(x);
    await pass(400);
    x.partial(`${B} ve`, "tr");
    await pass(1000);
    // the same text once more, now tagged with the other language: an event, but not a change of the text
    const partials = x.ofId("u2").length;
    x.partial(`${B} ve`, "ar");
    expect(x.ofId("u2")).toHaveLength(partials + 1);
    await pass(499);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    await pass(1);
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(-1);
    expect(held(x)).toEqual([line("u1", 1900, "stale")]);
  });

  test("an utterance that is already stale when a translation is ready holds nothing", async () => {
    const tts = new HeldTts();
    const x = await ready({ tts });
    // the replay keeps the queue busy, so A is translated only when it ends
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    await x.say(A, "ar");
    x.partial(B, "tr"); // never changing again
    await pass(1500);
    tts.end("Evet, hâlâ kiralık mı?", "ok");
    await pass(0);
    expect(at(x, "translated", "u1")).toBeGreaterThan(-1);
    expect(tts.requests).toHaveLength(2); // A's audio was asked for at once
    expect(held(x)).toEqual([]);
    expect(vi.getTimerCount()).toBe(1); // the session's own tick
  });

  test("text that never stops changing holds the audio for 6000 ms at most", async () => {
    const x = await ready();
    await overlap(x);
    await talkOn(x, 5700);
    await pass(299);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    await pass(1);
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(-1);
    await talkOn(x, 4000);
    expect(held(x)).toEqual([line("u1", 6000, "max")]);
    expect(x.ofId("u1").filter(t => t === "audio.start")).toHaveLength(1);
  });

  test("the wait still ends when the clock stands still", async () => {
    const x = await ready({ now: () => 5 });
    await overlap(x);
    await pass(5999);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    await pass(1);
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(-1);
  });

  test("an utterance dropped as noise frees the floor at once", async () => {
    const x = await ready();
    await overlap(x);
    await pass(300);
    x.partial("", "tr"); // the recogniser withdrew it
    await x.settle();
    expect(x.out).toContainEqual({ type: "dropped", id: "u2", reason: "noise" });
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "dropped", "u2"));
    expect(held(x)).toEqual([line("u1", 300, "free")]);
  });

  test("a guest change discards the open utterance and frees the floor", async () => {
    const x = await ready();
    await overlap(x);
    await pass(300);
    await x.session.handle({ type: "config", guest: "en" });
    await x.settle();
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "dropped", "u2"));
    expect(held(x)).toEqual([line("u1", 300, "free")]);
  });

  test("a recogniser drop closes the open utterance and frees the floor", async () => {
    const x = await ready();
    await overlap(x);
    await pass(300);
    x.current()!.fail(new SttError("gone"));
    await x.settle();
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "final", "u2"));
    expect(held(x)).toEqual([line("u1", 300, "free")]);
  });

  test("a new utterance that opens as the other one closes keeps the floor taken", async () => {
    const x = await ready();
    await overlap(x);
    await pass(300);
    commit(x);
    x.partial("Bir şey daha", "tr");
    await pass(1499);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    await pass(1);
    await x.settle();
    expect(held(x)).toEqual([line("u1", 1800, "stale"), line("u2", 1500, "stale")]);
    expect(at(x, "audio.start", "u2")).toBeGreaterThan(at(x, "audio.end", "u1"));
  });

  test("speak turned off during the wait: no audio, no log line, nothing later, no timer left", async () => {
    const x = await ready();
    const timers = vi.getTimerCount();
    await overlap(x);
    await pass(300);
    expect(vi.getTimerCount()).toBeGreaterThan(timers);
    await x.session.handle({ type: "config", speak: false });
    await x.settle();
    expect(vi.getTimerCount()).toBe(timers);
    expect(x.ofId("u1")).toEqual(["final", "delta", "delta", "translated", "timing"]);
    const sent = x.ofId("u1").length;
    await x.session.handle({ type: "config", speak: true }); // as today, speech that was stopped does not come back
    await pass(10_000);
    expect(x.ofId("u1")).toHaveLength(sent);
    expect(x.tts.requests).toEqual([]);
    expect(held(x)).toEqual([]);
  });

  test("pause during the wait: no audio, no timing, no log line, no timer left", async () => {
    const x = await ready();
    const timers = vi.getTimerCount();
    await overlap(x);
    await x.session.handle({ type: "pause" });
    await x.settle();
    expect(vi.getTimerCount()).toBeLessThanOrEqual(timers);
    await pass(10_000);
    expect(x.ofId("u1")).toEqual(["final", "delta", "delta", "translated"]);
    expect(x.tts.requests).toEqual([]);
    expect(held(x)).toEqual([]);
  });

  test("bye during the wait: the session closes, with no audio, no error and no timer left", async () => {
    const x = await ready();
    await overlap(x);
    const sent = x.out.length;
    await x.session.handle({ type: "bye" });
    expect(await x.session.ended).toEqual({ code: 1000, reason: "bye" });
    await x.settle();
    expect(vi.getTimerCount()).toBe(0);
    await pass(10_000);
    expect(x.out).toHaveLength(sent);
    expect(x.tts.requests).toEqual([]);
    expect(held(x)).toEqual([]);
    expect(x.logs.some(l => l.event === "internal")).toBe(false);
  });

  test("a fix of the parked utterance discards its audio; only the new translation is spoken", async () => {
    const x = await ready();
    await x.say(A, "ar", { flag: "صديقي" });
    x.partial(B, "tr");
    await pass(300);
    expect(at(x, "translated", "u1")).toBeGreaterThan(-1);
    await x.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "أخي" });
    await pass(300);
    expect(x.ofId("u1").filter(t => t === "translated")).toHaveLength(2);
    expect(x.tts.requests).toEqual([]);
    commit(x);
    await x.settle();
    expect(x.ofId("u1").filter(t => t === "audio.start")).toHaveLength(1);
    expect(x.tts.requests[0]!.text).toContain("أخي");
    expect(held(x)).toEqual([line("u1", 300, "free")]);
  });

  test("the text of the next utterance is not held with the audio, and the audio comes in order", async () => {
    const x = await ready();
    await x.say(A, "ar"); await x.say("كيف حالك اليوم", "ar");
    x.partial(B, "tr");
    await pass(0); // the clock does not move
    expect(at(x, "translated", "u1")).toBeGreaterThan(-1);
    expect(at(x, "translated", "u2")).toBeGreaterThan(at(x, "translated", "u1"));
    await talkOn(x, 1800);
    expect(x.tts.requests).toEqual([]);
    commit(x);
    await x.settle();
    const order = x.out.filter(o => /^audio\.|^timing$/u.test(o.type ?? "") || (o.type === "translated" && o.id === "u3")).map(o => `${o.type} ${o.id}`);
    expect(order).toEqual([
      "translated u3", "audio.start u1", "audio.end u1", "timing u1",
      "audio.start u2", "audio.end u2", "timing u2", "audio.start u3", "audio.end u3", "timing u3",
    ]);
    expect(held(x)).toEqual([line("u1", 1800, "free"), line("u2", 1800, "free")]);
  });

  /** One speaker, 27 words in 8 short sentences, a word every 500 ms, then the commit 800 ms later; when each message was sent. */
  async function longTalk(o: HarnessOpts) {
    const spoken = ["Merhaba efendim nasılsınız.", "Ben ev sahibiyim burada.", "Daire hâlâ boş duruyor.", "Kira on beş bin.",
      "Depozito iki kira bedeli.", "Aidat ayrıca ödeniyor tabii.", "Yarın sabah gelebilirsiniz isterseniz.", "Anahtar kapıcıda duruyor zaten."];
    const x = await ready({ ...o, config: { earlySentences: "on", ...o.config } });
    const t0 = Date.now();
    const translated: Record<string, number> = {}, audio: Record<string, number> = {};
    let seen = 0;
    const note = (): void => {
      for (const m of x.out.slice(seen)) {
        if (m.type === "translated") translated[m.id!] = Date.now() - t0;
        if (m.type === "audio.start") audio[m.id!] = Date.now() - t0;
      }
      seen = x.out.length;
    };
    const go = async (ms: number): Promise<void> => { for (let t = 0; t < ms; t += 100) { await pass(100); note(); } };
    const words = spoken.join(" ").split(" ");
    for (let n = 1; n <= words.length; n++) {
      await go(500);
      x.current()!.emit(finalTokens(words.slice(0, n).join(" "), "tr").map(k => ({ ...k, isFinal: false })));
      await pass(0);
      note();
    }
    await go(800);
    commit(x, spoken.join(" "));
    await pass(0);
    note();
    await go(30_000);
    return { x, translated, audio };
  }

  test("one speaker who goes on in short sentences: every translation's text comes when it would without the wait", async () => {
    const off = await longTalk({ config: { speakInGaps: "off" } }), on = await longTalk({});
    expect(Object.keys(on.translated).length).toBeGreaterThanOrEqual(7);
    expect(on.translated).toEqual(off.translated);
    expect(Object.keys(on.audio)).toEqual(Object.keys(off.audio)); // all of it, in order
    expect(off.audio).toEqual(off.translated);
    expect(held(off.x)).toEqual([]);
    expect(held(on.x).length).toBeGreaterThan(0);
    for (const l of held(on.x)) expect(l.ms).toBeLessThanOrEqual(6000);
  });

  test("a backlog of parked audio does not hold up the text of the last sentence, with speech that takes time", async () => {
    const off = await longTalk({ tts: new SlowTts(600), config: { speakInGaps: "off" } }), on = await longTalk({ tts: new SlowTts(600) });
    const oneAudio = 1200; // two pieces a translation
    expect(off.translated).toEqual({ u1: 2500, u2: 4500, u3: 6500, u4: 8500, u5: 10500, u6: 12500, u7: 14500, u8: 16300 });
    // u4 to u6 and u8 were final just as audio began to be sent, and waited for that one
    expect(on.translated).toEqual({ u1: 2500, u2: 4500, u3: 6500, u4: 9700, u5: 11700, u6: 13700, u7: 14500, u8: 16900 });
    for (const [id, t] of Object.entries(on.translated)) expect(t, id).toBeLessThanOrEqual(off.translated[id]! + oneAudio);
    // the parking order, one after the other
    expect(Object.entries(on.audio)).toEqual([["u1", 9100], ["u2", 11100], ["u3", 13100], ["u4", 16300], ["u5", 17500], ["u6", 18700], ["u7", 19900], ["u8", 21100]]);
  });

  test("two finals parked: the next final's text comes before both, and the audio keeps its order", async () => {
    const x = await ready({ tts: new SlowTts(600) });
    await x.say(A, "ar"); await x.say("كيف حالك اليوم", "ar");
    x.partial(B, "tr");
    await talkOn(x, 5700);
    await pass(200);
    commit(x);
    await pass(20_000);
    const order = x.out.filter(o => o.type === "audio.start" || o.type === "audio.end" || o.type === "translated").map(o => `${o.type} ${o.id}`);
    expect(order).toEqual([
      "translated u1", "translated u2", "translated u3", "audio.start u1", "audio.end u1",
      "audio.start u2", "audio.end u2", "audio.start u3", "audio.end u3",
    ]);
    expect(held(x).map(l => [l.id, l.why])).toEqual([["u1", "free"], ["u2", "free"], ["u3", "free"]]);
  });

  test("the end of a turn: the new sentence's text first, then the waiting audio, then the new sentence's", async () => {
    const x = await ready({ tts: new SlowTts(600), translateMs: 500 });
    await x.say(A, "ar");
    x.partial(B, "tr");
    await talkOn(x, 900); // u1 is translated and parked at 500
    commit(x);
    await pass(499);
    expect(at(x, "translated", "u2")).toBe(-1);
    expect(x.tts.requests).toEqual([]);
    await pass(20_000);
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "translated", "u2"));
    expect(at(x, "audio.start", "u2")).toBeGreaterThan(at(x, "audio.end", "u1"));
    expect(held(x)).toMatchObject([{ id: "u1", ms: 900, why: "free" }, { id: "u2", why: "free" }]);
  });

  test("a speaker in three pieces with pauses of a second is not spoken over; then the audio of the three, in order", async () => {
    const x = await ready({ tts: new SlowTts(600), translateMs: 700 });
    for (const piece of ["Yarın sabah erken geliyorum", "Daireye birlikte bakarız", "Sonra kirayı konuşuruz"]) {
      const words = piece.split(" ");
      for (let n = 1; n <= words.length; n++) {
        x.partial(words.slice(0, n).join(" "), "tr");
        await pass(300);
      }
      await pass(500); // 800 ms of silence end the piece
      commit(x, piece);
      if (piece !== "Sonra kirayı konuşuruz") await pass(200); // he goes on before the translation is there
    }
    expect(x.out.filter(o => o.type === "final")).toHaveLength(3);
    expect(x.out.filter(o => o.type === "audio.start")).toEqual([]);
    await pass(20_000);
    expect(x.out.filter(o => o.type === "audio.start" || o.type === "translated").map(o => `${o.type} ${o.id}`)).toEqual([
      "translated u1", "translated u2", "translated u3", "audio.start u1", "audio.start u2", "audio.start u3",
    ]);
  });

  test("someone who starts to talk while the ending sentence is translated keeps the waiting audio waiting", async () => {
    const x = await ready({ translateMs: 700 });
    await x.say(A, "ar");
    x.partial(B, "tr");
    await talkOn(x, 900);
    commit(x);
    await pass(300);
    x.partial("Bir şey daha", "tr");
    await pass(400);
    expect(at(x, "translated", "u2")).toBeGreaterThan(-1);
    await pass(800);
    expect(x.tts.requests).toEqual([]);
    x.partial("", "tr");
    await pass(0);
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "dropped", "u3"));
    expect(at(x, "audio.start", "u2")).toBeGreaterThan(at(x, "audio.end", "u1"));
  });

  test("a sentence that becomes final while the audio waits behind another one's translation is translated first too", async () => {
    const x = await ready({ translateMs: 700 });
    await x.say(A, "ar");
    x.partial(B, "tr");
    await talkOn(x, 900);
    commit(x);
    await x.say("Tamam geliyorum", "tr");
    await pass(20_000);
    expect(x.out.filter(o => o.type === "audio.start" || o.type === "translated").map(o => `${o.type} ${o.id}`)).toEqual([
      "translated u1", "translated u2", "translated u3", "audio.start u1", "audio.start u2", "audio.start u3",
    ]);
  });

  test("released by the longest wait while someone still talks; the final that comes during it is translated before the next one", async () => {
    const x = await ready({ tts: new SlowTts(600) });
    await x.say(A, "ar"); await x.say("كيف حالك اليوم", "ar");
    x.partial(B, "tr");
    await talkOn(x, 6300);
    expect(held(x)).toEqual([line("u1", 6000, "max")]);
    commit(x); // u1's audio is being sent
    await pass(0);
    expect(at(x, "translated", "u3")).toBe(-1);
    await pass(20_000);
    expect(x.out.filter(o => /^audio\.(start|end)$/u.test(o.type ?? "") || (o.type === "translated" && o.id === "u3")).map(o => `${o.type} ${o.id}`)).toEqual([
      "audio.start u1", "audio.end u1", "translated u3", "audio.start u2", "audio.end u2", "audio.start u3", "audio.end u3",
    ]);
  });

  test("the app's own last word, heard while the next audio waits behind it, is echo and frees the floor", async () => {
    const x = await ready();
    x.translator.script[A] = ["Daireyi yarın sabah görebilirsiniz."];
    await x.say(A, "ar");
    await x.settle();
    await x.session.handle({ type: "playback", id: "u1", state: "started" });
    await pass(1500);
    x.translator.script["كيف حالك اليوم"] = ["Bugün nasılsınız efendim?"];
    await x.say("كيف حالك اليوم", "ar");
    x.partial("Görebilirsiniz", "tr"); // opens before u2 is translated
    await pass(300);
    expect(at(x, "translated", "u2")).toBeGreaterThan(-1);
    await x.session.handle({ type: "playback", id: "u1", state: "ended" });
    await pass(500);
    expect(at(x, "audio.start", "u2")).toBe(-1);
    commit(x, "Görebilirsiniz.");
    await x.settle();
    expect(x.out).toContainEqual({ type: "dropped", id: "u3", reason: "echo" });
    expect(x.logs.find(l => l.event === "dropped")!.fields).toMatchObject({ id: "u3", code: "echo", words: 1 });
    expect(at(x, "audio.start", "u2")).toBeGreaterThan(at(x, "dropped", "u3"));
    expect(held(x)).toEqual([line("u2", 800, "free")]);
    expect(x.translator.requests).toHaveLength(2);
  });

  test("speech that fails for audio that waited: one error and its timing, and the next one is still spoken", async () => {
    const tts = new HeldTts();
    const x = await ready({ tts });
    await x.say(A, "ar"); await x.say("كيف حالك اليوم", "ar");
    x.partial(B, "tr");
    await pass(300);
    x.partial("", "tr");
    await pass(0);
    tts.end(tts.requests[0]!, "fail");
    await pass(0);
    expect(tts.requests).toHaveLength(2);
    tts.end(tts.requests[1]!, "ok");
    await x.settle();
    expect(x.out.filter(o => o.type === "error")).toEqual([{ type: "error", code: "tts_failed", message: expect.any(String), id: "u1", fatal: false }]);
    expect(x.ofId("u1").slice(-2)).toEqual(["error", "timing"]);
    expect(x.ofId("u2").slice(-4)).toEqual(["audio.start", "binary", "audio.end", "timing"]);
  });

  test("audio discarded while it waits is logged with the reason, once each, and spoken audio is not", async () => {
    const lost = (x: Harness) => x.logs.filter(l => l.event === "speech_dropped").map(l => l.fields);
    const parked = async (): Promise<Harness> => {
      const x = await ready();
      await x.say(A, "ar", { flag: "صديقي" }); await x.say("كيف حالك اليوم", "ar");
      x.partial(B, "tr");
      await pass(300);
      return x;
    };
    const both = (why: string) => ["u1", "u2"].map(id => ({ session: "s-test", id, why }));
    for (const [why, msg] of [
      ["speak_off", { type: "config", speak: false }], ["pause", { type: "pause" }], ["end", { type: "bye" }],
    ] as const) {
      const x = await parked();
      await x.session.handle(msg);
      await x.settle();
      await x.session.close();
      expect(lost(x)).toEqual(both(why));
    }
    const x = await parked();
    await x.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "أخي" });
    expect(lost(x)).toEqual(both("fix").slice(0, 1));
    await pass(300);
    x.partial("", "tr");
    await x.settle();
    await x.session.close();
    expect(x.out.filter(o => o.type === "audio.start").map(o => o.id)).toEqual(["u2", "u1"]);
    expect(lost(x)).toHaveLength(1);
  });

  const SIX = ["مرحبا يا صديقي", "كيف حالك اليوم", "أين البيت الجديد", "كم الإيجار الشهري", "متى نلتقي غدا", "شكرا جزيلا لك"];
  /** Runs for `ms`, `step` ms at a time, and gives when each `translated` and `audio.start` was sent, in order. */
  async function timeline(x: Harness, ms: number, during: (t: number) => void = () => {}, step = 50): Promise<[string, number][]> {
    const t0 = Date.now();
    const seen: [string, number][] = [];
    let from = x.out.length;
    for (let t = 0; t < ms; t += step) {
      during(t);
      await pass(step);
      for (const o of x.out.slice(from)) if (o.type === "translated" || o.type === "audio.start") seen.push([`${o.type} ${o.id}`, Date.now() - t0]);
      from = x.out.length;
    }
    return seen;
  }
  /** "T" for a translation and "A" for an audio, in order. */
  const shape = (seen: [string, number][]): string => seen.map(([e]) => (e.startsWith("audio") ? "A" : "T")).join("");
  const audioIds = (seen: [string, number][]): string[] => seen.filter(([e]) => e.startsWith("audio")).map(([e]) => e.split(" ")[1]!);

  test("a burst of finals, then a phantom utterance: the audio starts before the third translation, and takes turns with the rest", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 900 });
    for (const text of SIX) await x.say(text, "ar");
    x.partial("Evet.", "tr"); // never changes and never ends
    const seen = await timeline(x, 20_000);
    expect(seen).toEqual([
      ["translated u1", 900], ["translated u2", 1800], // u1's audio is released at 1500, when the phantom is stale
      ["audio.start u1", 2100], ["translated u3", 3000], ["audio.start u2", 3300], ["translated u4", 4200],
      ["audio.start u3", 4500], ["translated u5", 5400], ["audio.start u4", 5700], ["translated u6", 6600],
      ["audio.start u5", 6900], ["audio.start u6", 7200],
    ]);
  });

  test("a phantom that becomes final while four translations wait: the audio waits for the running one and the next, not for all", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 900 });
    for (const text of SIX) await x.say(text, "ar");
    x.partial("Evet.", "tr");
    const seen = await timeline(x, 20_000, t => { if (t === 1000) commit(x, "Evet."); }); // u1 is parked, u2 is being translated
    expect(seen).toEqual([
      ["translated u1", 900], ["translated u2", 1800], ["translated u3", 2700],
      ["audio.start u1", 3000], ["translated u4", 3900], ["audio.start u2", 4200], ["translated u5", 5100],
      ["audio.start u3", 5400], ["translated u6", 6300], ["audio.start u4", 6600], ["translated u7", 7500],
      ["audio.start u5", 7800], ["audio.start u6", 8100], ["audio.start u7", 8400],
    ]);
  });

  test("a final while one translation runs and nothing waits: the audio follows that final's own translation", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 900 });
    await x.say(A, "ar"); await x.say("كيف حالك اليوم", "ar");
    x.partial(B, "tr");
    const seen = await timeline(x, 20_000, t => { if (t === 1200) commit(x); }); // u1 is parked, u2 is being translated
    expect(seen.map(([e]) => e)).toEqual(["translated u1", "translated u2", "translated u3", "audio.start u1", "audio.start u2", "audio.start u3"]);
  });

  test("three audios parked and three sentences to translate when the floor frees: one and one, in turn", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 900 });
    for (const text of SIX) await x.say(text, "ar");
    x.partial("Evet", "tr");
    const seen = await timeline(x, 20_000, t => {
      if (t > 0 && t < 2700 && t % 300 === 0) x.partial(`Evet${" ve".repeat(t / 300)}`, "tr");
      if (t === 2750) x.partial("", "tr"); // u1 to u3 are parked, u4 is being translated
    });
    expect(shape(seen)).toBe("TTTTATATAAAA");
    expect(audioIds(seen)).toEqual(["u1", "u2", "u3", "u4", "u5", "u6"]);
  });

  test("a translator slower than the talk does not keep the waiting audio out until the talk ends", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 1650 });
    let n = 0;
    const seen = await timeline(x, 80_000, t => {
      if (t >= 30_000) return;
      const at = t % 1500;
      if (at === 0) n++;
      const text = `Cümle${" ve".repeat(n)}`;
      if (at < 1450 && at % 300 === 0) x.partial(text + " daha".repeat(at / 300), "tr");
      if (at === 1450) commit(x, text);
    });
    const parkedAt = seen[0]![1];
    const first = seen.find(([e]) => e.startsWith("audio"))!;
    expect(first[0]).toBe("audio.start u1");
    expect(first[1]).toBeLessThanOrEqual(parkedAt + 6000 + 2 * 1650);
    expect(audioIds(seen)).toEqual(Array.from({ length: 20 }, (_, i) => `u${i + 1}`));
    expect(shape(seen)).not.toMatch(/TA{2,}T/u);
  });

  test("audio that has waited its longest is not passed by a new final", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 900 });
    await x.say(A, "ar");
    x.partial(B, "tr");
    await talkOn(x, 6600); // u1 is parked at 900: its longest wait ends at 6900
    commit(x); // u2's translation runs to 7500; u1 is released behind it
    x.partial("Bir", "tr");
    await pass(200);
    x.partial("Bir şey", "tr");
    await pass(200); // 7000: u1 has waited its longest
    commit(x, "Bir şey daha");
    await pass(20_000);
    expect(x.out.filter(o => o.type === "audio.start" || o.type === "translated").map(o => `${o.type} ${o.id}`)).toEqual([
      "translated u1", "translated u2", "audio.start u1", "translated u3", "audio.start u2", "audio.start u3",
    ]);
  });

  test("audio that one final after another puts back is spoken once it has waited its longest, not after them all", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 1500 });
    await x.say(A, "ar");
    x.partial(B, "tr");
    await talkOn(x, 5700); // u1 is parked at 1500: its longest wait ends at 7500
    commit(x);
    for (const text of SIX.slice(1)) await x.say(text, "ar"); // each puts u1 back; after all of them it would wait until 14700
    const seen = await timeline(x, 20_000);
    expect(seen.slice(0, 4).map(([e]) => e)).toEqual(["translated u2", "translated u3", "audio.start u1", "translated u4"]);
    expect(audioIds(seen)).toEqual(["u1", "u2", "u3", "u4", "u5", "u6", "u7"]);
    expect(shape(seen)).not.toMatch(/TA{2,}T/u);
  });

  test("a new final goes behind the sentences that wait, and puts released audio behind the first of them", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 900 });
    for (const text of SIX.slice(0, 4)) await x.say(text, "ar");
    x.partial(B, "tr");
    await pass(1500); // stale: u1 is released, behind u2, which is being translated, and ahead of u3 and u4
    // the final moves it behind u3
    commit(x);
    const seen = await timeline(x, 20_000);
    expect(seen.map(([e]) => e)).toEqual([
      "translated u2", "translated u3", "audio.start u1", "translated u4", "audio.start u2", "translated u5",
      "audio.start u3", "audio.start u4", "audio.start u5",
    ]);
  });

  test("a talker who goes on after a commit of three sentences is not spoken over in his pauses", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 1800 });
    for (const text of SIX.slice(0, 3)) await x.say(text, "ar");
    const talks = [{ from: 300, to: 2000 }, { from: 3000, to: 5200 }, { from: 6200, to: 8400 }];
    const seen = await timeline(x, 30_000, t => {
      for (const [i, { from, to }] of talks.entries()) {
        const text = `Cümle${" ve".repeat(i)}`;
        if (t >= from && t < to && (t - from) % 300 === 0) x.partial(text + " daha".repeat((t - from) / 300), "tr");
        if (t === to) commit(x, text);
      }
    });
    expect(seen).toEqual([
      ["translated u1", 1800], ["translated u2", 3600], ["translated u3", 5400], ["translated u4", 7200],
      ["translated u5", 9000], ["audio.start u1", 9300], ["translated u6", 11100], // longest wait over at 7800: the final at 8400 does not pass u1
      ["audio.start u2", 11400], ["audio.start u3", 11700], ["audio.start u4", 12000], ["audio.start u5", 12300], ["audio.start u6", 12600],
    ]);
    expect(held(x)[0]).toMatchObject({ id: "u1", ms: 7200 });
  });

  test("after speak is turned off and on, a released audio that was discarded does not hold up the next one", async () => {
    const x = await ready({ tts: new SlowTts(300), translateMs: 900 });
    await x.say(A, "ar");
    x.partial(B, "tr");
    await pass(1200); // u1 is parked
    commit(x); // u1 is released behind u2
    await x.session.handle({ type: "config", speak: false });
    await x.session.handle({ type: "config", speak: true });
    let n = 2;
    const seen = await timeline(x, 20_000, t => { // finals faster than the translator, nobody talking between them
      if (t < 5000 && t % 500 === 0) { x.partial(`Cümle ${"ve ".repeat(++n)}`, "tr"); commit(x, `Cümle ${"ve ".repeat(n)}`); }
    });
    expect(audioIds(seen)).toEqual(Array.from({ length: 11 }, (_, i) => `u${i + 2}`)); // all but u1
    // the discarded one ends at its turn, right after u2's translation; finals do not push it back
    expect(at(x, "timing", "u1")).toBeGreaterThan(at(x, "translated", "u2"));
    expect(at(x, "timing", "u1")).toBeLessThan(at(x, "translated", "u3"));
    // u2's audio then waits by its own rules only
    expect(seen.findIndex(([e]) => e === "audio.start u2")).toBeLessThan(seen.findIndex(([e]) => e === "translated u9"));
  });

  test("speak turned off in the moment a job parks its audio: the next utterance is still translated", async () => {
    const x = await ready();
    await x.say(A, "ar"); await x.say("كيف حالك اليوم", "ar");
    x.partial(B, "tr");
    // one microtask at a time: u1's `translated` is out and its job has parked, but the queue has not seen it end
    await until(() => at(x, "translated", "u1") !== -1, "u1 translated");
    expect(at(x, "translated", "u2")).toBe(-1);
    await x.session.handle({ type: "config", speak: false });
    await pass(0);
    expect(at(x, "translated", "u2")).toBeGreaterThan(-1);
    expect(x.ofId("u1").filter(t => t === "timing")).toHaveLength(1);
    expect(x.tts.requests).toEqual([]);
    expect(vi.getTimerCount()).toBe(1);
  });

  test("each parked audio has its own longest wait", async () => {
    const x = await ready();
    await overlap(x); // u1 is parked at 0
    await talkOn(x, 1800);
    await pass(200);
    commit(x, "Evet tamam"); // u2 ends and the speaker goes on in the same moment: u2 is parked at 2000
    x.partial(B, "tr");
    await talkOn(x, 3900);
    await pass(99);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    await pass(1);
    expect(at(x, "audio.end", "u1")).toBeGreaterThan(-1);
    await talkOn(x, 1800);
    await pass(199);
    expect(at(x, "audio.start", "u2")).toBe(-1);
    await pass(1);
    expect(at(x, "audio.start", "u2")).toBeGreaterThan(-1);
    expect(held(x)).toEqual([line("u1", 6000, "max"), line("u2", 6000, "max")]);
  });

  test("someone who starts to talk during the first parked audio keeps the second one parked", async () => {
    const tts = new HeldTts();
    const x = await ready({ tts });
    await x.say(A, "ar"); await x.say("كيف حالك اليوم", "ar");
    x.partial("", "tr");
    x.partial(B, "tr");
    await pass(300);
    x.partial("", "tr"); // withdrawn: the floor is free
    await pass(0);
    expect(tts.requests).toHaveLength(1);
    x.partial("Bir dakika", "tr");
    tts.end(tts.requests[0]!, "ok");
    await pass(0);
    expect(at(x, "timing", "u1")).toBeGreaterThan(-1);
    expect(tts.requests).toHaveLength(1);
    await pass(700);
    x.partial("", "tr");
    await pass(0);
    expect(tts.requests).toHaveLength(2);
    tts.end(tts.requests[1]!, "ok");
    await x.settle();
    expect(held(x)).toEqual([line("u1", 300, "free"), line("u2", 1000, "free")]);
  });

  test("a replay asked for while audio is parked is spoken at once, the parked audio after it", async () => {
    const x = await ready();
    await overlap(x);
    await talkOn(x, 300);
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    await x.settle(); // the clock does not move
    expect(at(x, "audio.end", "r1")).toBeGreaterThan(-1);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    commit(x);
    await x.settle();
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "audio.end", "r1"));
    expect(at(x, "audio.start", "u2")).toBeGreaterThan(at(x, "audio.end", "u1"));
  });

  test("audio released during a replay waits again when someone is talking by the time the replay ends", async () => {
    const tts = new HeldTts();
    const x = await ready({ tts });
    await overlap(x);
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    await pass(300);
    x.partial("", "tr"); // free: u1 is released, behind the running replay
    x.partial("Bir dakika", "tr");
    tts.end("Evet, hâlâ kiralık mı?", "ok");
    await pass(0);
    expect(tts.requests).toHaveLength(1);
    await pass(1500);
    expect(tts.requests).toHaveLength(2);
    expect(held(x)).toEqual([line("u1", 1800, "stale")]);
  });

  test("speak turned off while released audio waits behind a replay: it is not spoken, also after speak is on again", async () => {
    const tts = new HeldTts();
    const x = await ready({ tts });
    await overlap(x);
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    await pass(300);
    x.partial("", "tr");
    await x.session.handle({ type: "config", speak: false });
    await x.session.handle({ type: "config", speak: true });
    tts.end("Evet, hâlâ kiralık mı?", "ok");
    await x.settle();
    expect(at(x, "audio.end", "r1")).toBeGreaterThan(-1);
    expect(x.ofId("u1")).toEqual(["final", "delta", "delta", "translated", "timing"]);
    expect(tts.requests).toHaveLength(1);
    expect(held(x)).toEqual([]);
    expect(x.logs.filter(l => l.event === "speech_dropped").map(l => l.fields)).toEqual([{ session: "s-test", id: "u1", why: "speak_off" }]);
    expect(vi.getTimerCount()).toBe(1);
  });

  test("a fix of another utterance is translated at once while audio is parked", async () => {
    const x = await ready();
    await x.say("كلام القصر مهم", "ar", { flag: "القصر" });
    await x.settle(); // u1 is translated and spoken
    await x.say(A, "ar");
    x.partial(B, "tr");
    await pass(0); // u2 is parked
    await x.session.handle({ type: "fix", id: "u1", flag: 0, replacement: "العصر" });
    await pass(0); // the clock does not move
    expect(x.ofId("u1").filter(t => t === "translated")).toHaveLength(2);
    expect(x.ofId("u1").filter(t => t === "audio.start")).toHaveLength(1);
    await pass(300);
    commit(x);
    await x.settle();
    expect(x.out.filter(o => o.type === "audio.start").map(o => o.id)).toEqual(["u1", "u2", "u1", "u3"]);
  });

  test("a time cap reached while audio is parked: the session ends after its grace, with no audio", async () => {
    const x = await ready({ config: { sessionMaxS: 5, speakHoldMaxMs: 30000 } });
    await pass(4000);
    x.partial("Evet", "tr"); // open when the cap comes at 5 s, so the session goes on, to 35 s at most
    await pass(6000);
    x.current()!.emit([...finalTokens("Evet", "tr"), END]);
    x.partial(B, "tr"); // u1 is parked at 10 s: its longest wait ends at 40 s
    await talkOn(x, 24_900);
    expect(at(x, "translated", "u1")).toBeGreaterThan(-1);
    expect(x.done()).toBe(false);
    await pass(100);
    expect(await x.session.ended).toEqual({ code: 4408, reason: "session over" });
    await x.settle();
    expect(vi.getTimerCount()).toBe(0);
    expect(x.tts.requests).toEqual([]);
    expect(held(x)).toEqual([]);
  });

  test("a time cap does not cut parked audio off when the floor frees: it is spoken, then the session ends", async () => {
    const x = await ready({ config: { sessionMaxS: 1 } });
    await overlap(x);
    await talkOn(x, 1200); // the cap is reached
    x.partial("", "tr");
    expect(await x.session.ended).toEqual({ code: 4408, reason: "session over" });
    expect(x.ofId("u1").at(-1)).toBe("timing");
    expect(at(x, "audio.end", "u1")).toBeGreaterThan(-1);
  });

  test("a fatal second recogniser drop while audio is parked: the error, and no audio", async () => {
    const x = await ready();
    x.current()!.fail(new SttError("gone"));
    x.session.audio(frame());
    await x.settle();
    await overlap(x);
    await pass(300);
    x.current()!.fail(new SttError("gone"));
    expect(await x.session.ended).toEqual({ code: 1011, reason: "stt unavailable" });
    await x.settle();
    expect(x.out.at(-1)).toMatchObject({ type: "error", code: "stt_unavailable", fatal: true });
    expect(vi.getTimerCount()).toBe(0);
    await pass(10_000);
    expect(x.tts.requests).toEqual([]);
    expect(held(x)).toEqual([]);
  });

  test("a replay is not held", async () => {
    const x = await ready();
    x.partial(B, "tr");
    await x.session.handle({ type: "speak", id: "r1", text: "Evet, hâlâ kiralık mı?", lang: "tr" });
    await x.settle(); // the clock does not move
    expect(at(x, "audio.start", "r1")).toBeGreaterThan(-1);
    expect(held(x)).toEqual([]);
  });

  test("push-to-talk: held while the other side is pressed and speaking, until the release's final", async () => {
    const x = await ready({}, { mode: "ptt" });
    await x.session.handle({ type: "ptt", who: "me", down: true });
    x.session.audio(frame());
    await x.settle();
    await x.say(A, "ar");
    await x.session.handle({ type: "ptt", who: "me", down: false });
    await x.session.handle({ type: "ptt", who: "guest", down: true });
    x.partial(B, "tr");
    await talkOn(x, 1800);
    expect(at(x, "translated", "u1")).toBeGreaterThan(-1);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    await x.session.handle({ type: "ptt", who: "guest", down: false });
    expect(at(x, "audio.start", "u1")).toBe(-1);
    commit(x);
    await x.settle();
    expect(at(x, "audio.start", "u1")).toBeGreaterThan(at(x, "final", "u2"));
    expect(held(x)).toEqual([line("u1", 1800, "free")]);
  });

  test("SPEAK_IN_GAPS=off: the audio follows the text at once, whoever is talking", async () => {
    const x = await ready({ config: { speakInGaps: "off" } });
    await overlap(x);
    expect(at(x, "audio.start", "u1")).toBe(at(x, "translated", "u1") + 1);
    expect(held(x)).toEqual([]);
  });

  test("SPEAK_HOLD_MAX_MS sets the longest wait", async () => {
    const x = await ready({ config: { speakHoldMaxMs: 1000 } });
    await overlap(x);
    await pass(999);
    expect(at(x, "audio.start", "u1")).toBe(-1);
    await pass(1);
    expect(held(x)).toEqual([line("u1", 1000, "max")]);
  });
});
