import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { loadConfig } from "../src/config.js";
import { clientMsgSchema, encodeServerMsg, serverMsgSchema, type ClientMsg, type Flag, type Lang, type ServerMsg } from "../src/protocol.js";
import { Session } from "../src/session/session.js";
import { scriptedFactory, type ScriptedStt } from "../src/stt/fake.js";
import { SttError, type SttFactory, type SttToken } from "../src/stt/types.js";
import { wrapFlag } from "../src/text/markers.js";
import { SentenceChunker } from "../src/text/sentences.js";
import { ScriptedAlternatives, ScriptedTranslator } from "../src/translate/fake.js";
import { TranslationError, type AlternativesProvider, type AlternativesRequest, type TranslateRequest } from "../src/translate/types.js";
import { ScriptedTts } from "../src/tts/fake.js";
import type { Tts, TtsRequest } from "../src/tts/types.js";

// ---------------------------------------------------------------------------------------------
// Harness

type Hello = Extract<ClientMsg, { type: "hello" }>;
const HELLO: Hello = { type: "hello", v: 1, mine: "ar", guest: "tr", mode: "auto", speak: true, voice: "calm", rate: 1 };
const FRAME = 1280;
const frame = (fill = 0): Buffer => Buffer.alloc(FRAME, fill);
const END: SttToken = { text: "", isFinal: true, endpoint: true };
// Dummy values: loadConfig insists on every secret being set; nothing here talks to a vendor.
const config = loadConfig({
  SONIOX_API_KEY: "test", ANTHROPIC_API_KEY: "test", ELEVENLABS_API_KEY: "test",
  APP_TOKEN: "test", VOICE_CALM_ID: "calm", VOICE_CLEAR_ID: "clear",
});

/** One recorded output: a server message, or `{ binary: true }` for a sendAudio call. */
interface Rec { type?: string; id?: string; binary?: true; bytes?: number; binaryOf?: string; [k: string]: unknown }

interface HarnessOpts {
  now?: () => number;
  tts?: Tts;
  alternatives?: AlternativesProvider;
  failConnect?: number;
}

/** One word per token with a leading space, as the recogniser sends finals; `flagged` gets confidence 0.3. */
function finalTokens(text: string, lang: string, flagged?: (start: number, end: number) => boolean): SttToken[] {
  let pos = 0;
  return text.split(" ").map((w, i) => {
    const t = i === 0 ? w : ` ${w}`;
    const start = pos;
    pos += t.length;
    return { text: t, isFinal: true, language: lang, confidence: flagged?.(start, pos) ? 0.3 : 0.95 };
  });
}

const live: Harness[] = [];

class Harness {
  readonly clock = { t: 1_000_000 };
  readonly stt: { factory: SttFactory; streams: ScriptedStt[] };
  /** First byte of every audio frame sent to any recogniser stream, in order. */
  readonly framesSent: number[] = [];
  readonly translator: { script: Record<string, (string | Error)[] | Error>; requests: TranslateRequest[] };
  readonly altScript: Record<string, string[]> = {};
  readonly tts = new ScriptedTts();
  readonly out: Rec[] = [];
  readonly logs: { event: string; fields: Record<string, string | number | boolean> }[] = [];
  /** Wire-level violations seen by the fake socket: invalid messages, markers, odd or stray audio. */
  readonly invalid: string[] = [];
  readonly session: Session;
  private greeted = false;

  constructor(o: HarnessOpts = {}) {
    const stt = scriptedFactory({ failConnect: o.failConnect ?? 0 });
    const factory: SttFactory = async cfg => {
      const s = await stt.factory(cfg);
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
        return inner.translate(req, signal);
      },
    };
    let audioOf: string | undefined;
    this.session = new Session({
      stt: factory,
      translator,
      alternatives: o.alternatives ?? new ScriptedAlternatives(this.altScript),
      tts: o.tts ?? this.tts,
      config,
      now: o.now ?? (() => this.clock.t),
      sessionId: "s-test",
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
// Fixture replay (task-10 rulings, "Fixture replay")

type FxLine = { dir: "c2s"; msg: ClientMsg } | { dir: "s2c"; msg: ServerMsg } | { dir: "s2c"; binary: number };
type Step = { kind: "client"; msg: ClientMsg } | { kind: "audio" } | { kind: "tokens"; tokens: SttToken[] };

function parseLine(raw: unknown): FxLine {
  const o = raw as { dir?: unknown; msg?: unknown; binary?: unknown };
  if (o.dir === "c2s") return { dir: "c2s", msg: clientMsgSchema.parse(o.msg) };
  if (typeof o.binary === "number") return { dir: "s2c", binary: o.binary };
  return { dir: "s2c", msg: serverMsgSchema.parse(o.msg) };
}

/** Runs of binary frames become one `{ binary: true }`; `timing` is left out; everything else is compared as is. */
function normalize(items: Rec[]): unknown[] {
  const res: unknown[] = [];
  let lastBinary = false;
  for (const it of items) {
    if (it.binary) {
      if (!lastBinary) res.push({ binary: true });
      lastBinary = true;
      continue;
    }
    lastBinary = false;
    if (it.type === "timing") continue;
    res.push(it);
  }
  return res;
}

/** The fixture deltas with ⟦ ⟧ put back at the translated flag ranges, each marker inside the delta holding it. */
function withMarkers(deltas: string[], flags: Flag[]): string[] {
  const offsets: number[] = [];
  let pos = 0;
  for (const d of deltas) { offsets.push(pos); pos += d.length; }
  const inserts: { at: number; ch: string }[][] = deltas.map(() => []);
  const holder = (p: number, closing: boolean): number => deltas.findIndex((d, i) => {
    const a = offsets[i]!;
    return closing ? p > a && p <= a + d.length : p >= a && p < a + d.length;
  });
  for (const f of flags) {
    const a = holder(f.start, false);
    const b = holder(f.end, true);
    if (a < 0 || b < 0) throw new Error("flag outside the deltas");
    inserts[a]!.push({ at: f.start - offsets[a]!, ch: "⟦" });
    inserts[b]!.push({ at: f.end - offsets[b]!, ch: "⟧" });
  }
  return deltas.map((d, i) => inserts[i]!
    .sort((x, y) => y.at - x.at || (x.ch === "⟦" ? -1 : 1))
    .reduce((s, x) => s.slice(0, x.at) + x.ch + s.slice(x.at), d));
}

function loadFixture(name: string) {
  const path = fileURLToPath(new URL(`../../protocol/fixtures/${name}.jsonl`, import.meta.url));
  const lines = readFileSync(path, "utf8").split("\n").filter(l => l.trim() !== "").map(l => parseLine(JSON.parse(l)));

  const translations: Record<string, (string | Error)[] | Error> = {};
  const alternatives: Record<string, string[]> = {};
  const ttsFailures: Record<string, number> = {};
  const steps: Step[] = [];
  interface U { lang: Lang; heard: boolean; lastPartial?: string; text?: string; flags: Flag[]; source?: string; deltas: string[]; spoken?: string[] }
  const utts = new Map<string, U>();
  const utt = (id: string, lang?: Lang): U => {
    let u = utts.get(id);
    if (u === undefined) { u = { lang: lang ?? "ar", heard: false, flags: [], deltas: [] }; utts.set(id, u); }
    if (lang !== undefined) u.lang = lang;
    return u;
  };
  // Audio is what opens the recogniser: one frame before an utterance's first token.
  const heard = (u: U): void => { if (!u.heard) { steps.push({ kind: "audio" }); u.heard = true; } };
  const script = (u: U, entry: (string | Error)[] | Error): void => {
    if (u.source === undefined) throw new Error(`${name}: translation without a source`);
    if (Object.hasOwn(translations, u.source)) throw new Error(`${name}: one source scripted twice`);
    translations[u.source] = entry;
  };

  let prev: FxLine | undefined;
  for (const line of lines) {
    if (line.dir === "c2s") {
      steps.push({ kind: "client", msg: line.msg });
    } else if ("msg" in line) {
      const m = line.msg;
      switch (m.type) {
        case "partial": {
          const u = utt(m.id, m.lang);
          heard(u);
          steps.push({ kind: "tokens", tokens: [{ text: m.text, isFinal: false, language: m.lang }] });
          u.lastPartial = m.text;
          break;
        }
        case "final": {
          const u = utt(m.id, m.lang);
          heard(u);
          const flag = m.flags[0];
          steps.push({ kind: "tokens", tokens: [...finalTokens(m.text, m.lang, (a, b) => flag !== undefined && flag.start >= a && flag.start < b), END] });
          u.text = m.text;
          u.flags = m.flags;
          u.source = flag === undefined ? m.text : wrapFlag(m.text, flag);
          u.deltas = [];
          break;
        }
        case "dropped": {
          // Right after a client message (pause, guest change) the drop is that message's doing.
          if (prev?.dir === "c2s") break;
          const u = utt(m.id);
          if (u.lastPartial === undefined) throw new Error(`${name}: dropped ${m.id} without a partial`);
          heard(u);
          steps.push({ kind: "tokens", tokens: [...finalTokens(u.lastPartial, u.lang), END] });
          break;
        }
        case "revised": {
          const u = utt(m.id);
          u.text = m.text;
          u.flags = m.flags;
          u.source = m.text;
          u.deltas = [];
          break;
        }
        case "delta":
          utt(m.id).deltas.push(m.text);
          break;
        case "translated": {
          const u = utt(m.id);
          if (u.deltas.join("") !== m.text) throw new Error(`${name}: deltas of ${m.id} do not add up to translated`);
          script(u, withMarkers(u.deltas, m.flags));
          u.spoken = [...u.deltas];
          break;
        }
        case "options": {
          const u = utt(m.id);
          const f = u.flags.find(x => x.n === m.flag);
          if (f === undefined || u.text === undefined) throw new Error(`${name}: options for an unflagged word`);
          alternatives[u.text.slice(f.start, f.end)] = [...m.options];
          break;
        }
        case "error": {
          if (m.id === undefined) break;
          const u = utt(m.id);
          if (m.code === "translation_failed" || m.code === "translation_declined") {
            const err = new TranslationError(m.code);
            script(u, u.deltas.length > 0 ? [...u.deltas, err] : err);
          } else if (m.code === "tts_failed") {
            // The same chunking the session uses: the first sentence fails before any audio.
            const chunker = new SentenceChunker(config.ttsMinChunk);
            const sentences = [...(u.spoken ?? []).flatMap(d => chunker.push(d)), ...chunker.flush()];
            for (const s of sentences) ttsFailures[s] = 0;
          }
          break;
        }
        default:
          break;
      }
    }
    prev = line;
  }

  const serverLines = normalize(lines.flatMap((l): Rec[] => {
    if (l.dir === "c2s") return [];
    return "binary" in l ? [{ binary: true }] : [{ ...l.msg }];
  }));

  return {
    serverLines,
    async run(x: Harness): Promise<unknown[]> {
      Object.assign(x.translator.script, translations);
      Object.assign(x.altScript, alternatives);
      Object.assign(x.tts.failures, ttsFailures);
      for (const step of steps) {
        if (step.kind === "client") await x.session.handle(step.msg);
        else if (step.kind === "audio") x.session.audio(frame());
        else {
          const s = x.current();
          if (s === undefined) throw new Error(`${name}: no open recogniser stream for tokens`);
          s.emit(step.tokens);
        }
        await x.settle();
      }
      return normalize(x.out);
    },
  };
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
      const fx = loadFixture(name);                // drives c2s lines into the session and scripted tokens/errors into the fakes
      expect(await fx.run(harness())).toEqual(fx.serverLines);   // messages equal; binary lines compared by presence and order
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
  });

  test("speech is cut into sentences with previousText, in the current voice and rate", async () => {
    h.translator.script["جملة"] = ["Kısa. Bu ikinci cümle oldukça uzun. ", "Ve sonuncusu da burada."];
    await h.hello({ voice: "clear", rate: 1.15 });
    await h.say("جملة", "ar"); await h.settle();
    expect(h.tts.requests).toEqual([
      { text: "Kısa. Bu ikinci cümle oldukça uzun.", lang: "tr", voice: "clear", rate: 1.15 },
      { text: "Ve sonuncusu da burada.", lang: "tr", voice: "clear", rate: 1.15, previousText: "Kısa. Bu ikinci cümle oldukça uzun." },
    ]);
    await h.session.handle({ type: "config", voice: "calm", rate: 0.85 });
    await h.say("جملة ثانية", "ar"); await h.settle();
    expect(h.tts.requests.at(-1)).toMatchObject({ voice: "calm", rate: 0.85 });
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
    expect(h.tts.requests).toEqual([{ text: "Merhaba, nasılsın?", lang: "tr", voice: "calm", rate: 1 }]);
    // not letters → bad_message; speech failure → tts_failed for the replay id
    await h.session.handle({ type: "speak", id: "r2", text: "123 ...", lang: "tr" });
    expect(h.out.at(-1)).toEqual({ type: "error", code: "bad_message", message: "bad message", id: "r2", fatal: false });
    h.tts.failures["Tekrar söyler misin?"] = 0;
    await h.session.handle({ type: "speak", id: "r3", text: "Tekrar söyler misin?", lang: "tr" });
    await h.settle();
    expect(h.out.at(-1)).toEqual({ type: "error", code: "tts_failed", message: "speech failed", id: "r3", fatal: false });
    expect(h.out.some(o => o.type === "state" && o !== h.out[1])).toBe(false); // replays never change the phase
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

  test("idle 120 s and total 1800 s end the session with limit_reached and close 4429", async () => {
    vi.useFakeTimers();
    const a = harness({ now: () => Date.now() });
    await a.hello();
    await a.session.handle({ type: "pause" });
    await vi.advanceTimersByTimeAsync(100_000);
    a.session.audio(frame()); // counts while paused
    await vi.advanceTimersByTimeAsync(119_000);
    expect(a.out.some(o => o.type === "error")).toBe(false);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(a.out.at(-1)).toEqual({ type: "error", code: "limit_reached", message: "limit reached", fatal: true });
    expect(await a.session.ended).toEqual({ code: 4429, reason: "limit reached" });

    const b = harness({ now: () => Date.now() });
    await b.hello();
    for (let i = 0; i < 29; i++) { b.session.audio(frame()); await vi.advanceTimersByTimeAsync(60_000); }
    b.session.audio(frame());
    await vi.advanceTimersByTimeAsync(59_000);
    expect(b.out.some(o => o.type === "error")).toBe(false);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(b.out.at(-1)).toEqual({ type: "error", code: "limit_reached", message: "limit reached", fatal: true });
    expect(await b.session.ended).toEqual({ code: 4429, reason: "limit reached" });
    expect(b.stt.streams.every(s => s.closed)).toBe(true);
    expect(vi.getTimerCount()).toBe(0);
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
