import http from "node:http";
import net from "node:net";
import type { AddressInfo } from "node:net";
import { WebSocketServer, WebSocket } from "ws";
import { loadConfig, type Config } from "../src/config.js";
import type { ClientMsg, ServerMsg } from "../src/protocol.js";
import { Recogniser } from "../src/session/recogniser.js";
import { Session } from "../src/session/session.js";
import { elevenLabsSttFactory, elevenLabsSttUrl } from "../src/stt/elevenlabs.js";
import { SttError, type SttStream, type SttToken } from "../src/stt/types.js";
import { ScriptedAlternatives, ScriptedTranslator } from "../src/translate/fake.js";
import type { Translator } from "../src/translate/types.js";
import { ScriptedTts } from "../src/tts/fake.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

const KEY = "key-eleven-secret";
const ENV = { GEMINI_API_KEY: "b", ELEVENLABS_API_KEY: KEY, APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" };
/** Small timeouts so no test waits long. */
const OPTS = { connectTimeoutMs: 500, closeTimeoutMs: 200, finalizeTimeoutMs: 300 };
const END = { text: "", isFinal: true, endpoint: true };

/** One connection the test server accepted. */
interface Conn {
  ws: WebSocket;
  url: URL;
  headers: http.IncomingHttpHeaders;
  /** Every frame received, in order. */
  frames: { data: Buffer; binary: boolean }[];
  /** Set when the socket is gone, with the code the server saw. */
  closed?: number;
}
/**
 * What the server does with the n-th upgrade: send session_started at once (default), stay silent,
 * refuse, or send session_started and `then` in one socket write (one read on the client).
 */
type Plan = "start" | "silent" | { status: number } | { then: Record<string, unknown> };

let http_: http.Server;
let wss: WebSocketServer;
let cfg: Config;
let port: number;
let conns: Conn[];
let upgrades: number;
let plans: Plan[];
const hung: net.Socket[] = [];

const until = async (cond: () => boolean, ms = 2000) => {
  const t0 = Date.now();
  while (!cond()) { if (Date.now() - t0 > ms) throw new Error("timeout waiting"); await new Promise(r => setTimeout(r, 5)); }
};
const sleep = (ms: number) => new Promise(r => setTimeout(r, ms));

const json = (c: Conn) => c.frames.filter(f => !f.binary).map(f => JSON.parse(f.data.toString("utf8")) as Record<string, unknown>);
const chunks = (c: Conn) => json(c).filter(m => m["message_type"] === "input_audio_chunk");
/** Every PCM byte a connection received, decoded from its audio messages. */
const audioOf = (c: Conn) => Buffer.concat(chunks(c).map(m => Buffer.from(String(m["audio_base_64"]), "base64")));
const send = (c: Conn, msg: unknown) => c.ws.send(JSON.stringify(msg));
const started = (c: Conn) => send(c, { message_type: "session_started", session_id: "s1", config: {} });
const partial = (c: Conn, text: string) => send(c, { message_type: "partial_transcript", text });
interface W { text: string; type?: string; start?: number; end?: number; logprob?: number }
/** A timestamped commit whose words are joined by spacing items; `end` and `logprob` only where a test gives them. */
const commit = (c: Conn, words: W[], text = words.map(w => w.text).join(" ")) => {
  const items: Record<string, unknown>[] = [];
  words.forEach((w, i) => {
    if (i > 0) items.push({ text: " ", type: "spacing", speaker_id: "speaker_0", characters: null, channel_index: 0 });
    items.push({ type: "word", speaker_id: "speaker_0", characters: null, channel_index: 0, ...w });
  });
  send(c, { message_type: "committed_transcript_with_timestamps", text, language_code: null, words: items });
};
const emptyCommit = (c: Conn) => send(c, { message_type: "committed_transcript_with_timestamps", text: "", language_code: null, words: [] });
/** PCM whose every byte is its index mod 251, offset by `seed`, so slices are recognisable. */
const pcm = (n: number, seed = 0) => Buffer.from(Array.from({ length: n }, (_, i) => (i + seed) % 251));

beforeEach(async () => {
  conns = []; upgrades = 0; plans = [];
  wss = new WebSocketServer({ noServer: true });
  http_ = http.createServer();
  http_.on("upgrade", (req, socket, head) => {
    const plan = plans[upgrades++] ?? "start";
    if (typeof plan === "object" && "status" in plan) {
      socket.end(`HTTP/1.1 ${plan.status} Nope\r\nContent-Length: 0\r\nConnection: close\r\n\r\n`);
      return;
    }
    wss.handleUpgrade(req, socket, head, ws => {
      const c: Conn = { ws, url: new URL(req.url ?? "/", "http://x"), headers: req.headers, frames: [] };
      ws.on("message", (data, binary) => { c.frames.push({ data: data as Buffer, binary }); });
      ws.on("close", code => { c.closed = code; });
      conns.push(c);
      if (plan === "start") started(c);
      if (typeof plan === "object") {
        const raw = (ws as unknown as { _socket: net.Socket })._socket;
        raw.cork();
        started(c);
        send(c, plan.then);
        raw.uncork();
      }
    });
  });
  await new Promise<void>(r => http_.listen(0, "127.0.0.1", r));
  port = (http_.address() as AddressInfo).port;
  cfg = loadConfig({ ...ENV, ELEVENLABS_BASE_URL: `http://127.0.0.1:${port}` });
});

afterEach(async () => {
  for (const c of wss.clients) c.terminate();
  for (const s of hung.splice(0)) s.destroy();
  await new Promise<void>(r => wss.close(() => r()));
  await new Promise<void>(r => { http_.close(() => r()); http_.closeAllConnections(); });
});

async function open(languages: ["ar", "tr"] | ["ar", "en"] | ["tr", "ar"] = ["ar", "tr"]): Promise<SttStream> {
  const s = await elevenLabsSttFactory(cfg, OPTS)({ languages });
  await until(() => conns.length === 1);
  return s;
}
function collect(s: SttStream) {
  const tokens: SttToken[][] = []; const errors: Error[] = [];
  s.onTokens(t => tokens.push(t)); s.onError(e => errors.push(e));
  return { tokens, errors };
}
const leaks = (e: unknown) => { const x = e as SttError; return `${x.message} ${x.detail ?? ""}`.includes(KEY); };

describe("address", () => {
  test("path, the eight query values and nothing else; https maps to wss and http to ws", () => {
    const c = loadConfig({ ...ENV, ELEVENLABS_STT_MODEL: "scribe_x", STT_SILENCE_MS: "800" });
    const u = new URL(elevenLabsSttUrl(c, ["ar", "tr"]));
    expect(u.protocol).toBe("wss:");
    expect(u.host).toBe("api.elevenlabs.io");
    expect(u.pathname).toBe("/v1/speech-to-text/realtime");
    expect([...u.searchParams]).toEqual([
      ["model_id", "scribe_x"], ["audio_format", "pcm_16000"], ["commit_strategy", "vad"], ["vad_silence_threshold_secs", "0.8"],
      ["include_timestamps", "true"], ["language_code", "ar"], ["secondary_languages", "tr"], ["multilang_mode", "true"],
    ]);
    expect(elevenLabsSttUrl(c, ["ar", "tr"])).not.toContain(KEY);
    const local = new URL(elevenLabsSttUrl(loadConfig({ ...ENV, ELEVENLABS_BASE_URL: "http://127.0.0.1:9", STT_SILENCE_MS: "2500" }), ["en", "ar"]));
    expect(local.protocol).toBe("ws:");
    expect(local.host).toBe("127.0.0.1:9");
    expect(local.searchParams.get("vad_silence_threshold_secs")).toBe("2.5");
    expect(local.searchParams.get("language_code")).toBe("en");
    expect(local.searchParams.get("secondary_languages")).toBe("ar");
  });

  test("the server sees the path, the query, the key header, and no frame at opening", async () => {
    await open();
    await sleep(30);
    const c = conns[0]!;
    expect(c.url.pathname).toBe("/v1/speech-to-text/realtime");
    expect(c.url.searchParams.get("model_id")).toBe("scribe_v3_live");
    expect(c.url.searchParams.get("language_code")).toBe("ar");
    expect(c.headers["xi-api-key"]).toBe(KEY);
    expect(c.headers.authorization).toBeUndefined();
    expect(c.frames).toEqual([]);
  });
});

describe("opening", () => {
  test("the factory resolves only after session_started", async () => {
    plans = ["silent"];
    let done = false;
    const p = elevenLabsSttFactory(cfg, OPTS)({ languages: ["ar", "tr"] }).then(s => { done = true; return s; });
    await until(() => conns.length === 1);
    await sleep(50);
    expect(done).toBe(false);
    started(conns[0]!);
    const s = await p;
    expect(done).toBe(true);
    await s.close();
  });

  test("an HTTP status other than 101 rejects with stt http <status>", async () => {
    plans = [{ status: 503 }];
    const err = await elevenLabsSttFactory(cfg, OPTS)({ languages: ["ar", "tr"] }).catch(e => e);
    expect(err).toBeInstanceOf(SttError);
    expect(err.message).toBe("stt http 503");
    expect(err.status).toBe(503);
    expect(leaks(err)).toBe(false);
  });

  test("an error message before session_started rejects with its type; the vendor's text goes in detail only", async () => {
    plans = ["silent"];
    const p = elevenLabsSttFactory(cfg, OPTS)({ languages: ["ar", "tr"] }).catch(e => e);
    await until(() => conns.length === 1);
    send(conns[0]!, { message_type: "auth_error", error: "Invalid API key" });
    conns[0]!.ws.close(1000);
    const err = await p;
    expect(err).toBeInstanceOf(SttError);
    expect(err.message).toBe("stt error auth_error");
    expect(err.code).toBe("auth_error");
    expect(err.detail).toBe("Invalid API key");
    expect(leaks(err)).toBe(false);
  });

  test("a close before session_started rejects with stt connect failed", async () => {
    plans = ["silent"];
    const p = elevenLabsSttFactory(cfg, OPTS)({ languages: ["ar", "tr"] }).catch(e => e);
    await until(() => conns.length === 1);
    conns[0]!.ws.close(1008);
    const err = await p;
    expect(err).toBeInstanceOf(SttError);
    expect(err.message).toBe("stt connect failed");
    expect(leaks(err)).toBe(false);
  });

  test("a refused socket rejects with stt connect failed and a cause", async () => {
    const dead = http.createServer(); await new Promise<void>(r => dead.listen(0, "127.0.0.1", r));
    const deadPort = (dead.address() as AddressInfo).port; await new Promise<void>(r => dead.close(() => r()));
    const c = loadConfig({ ...ENV, ELEVENLABS_BASE_URL: `http://127.0.0.1:${deadPort}` });
    const err = await elevenLabsSttFactory(c, OPTS)({ languages: ["ar", "tr"] }).catch(e => e);
    expect(err).toBeInstanceOf(SttError);
    expect(err.message).toBe("stt connect failed");
    expect(err.cause).toBeDefined();
    expect(leaks(err)).toBe(false);
  });

  test("the timeout covers the upgrade and the wait for session_started", async () => {
    // The upgrade never answered.
    const tcp = net.createServer(sock => { hung.push(sock); });
    await new Promise<void>(r => tcp.listen(0, "127.0.0.1", r));
    const c = loadConfig({ ...ENV, ELEVENLABS_BASE_URL: `http://127.0.0.1:${(tcp.address() as AddressInfo).port}` });
    let t0 = Date.now();
    let err = await elevenLabsSttFactory(c, { connectTimeoutMs: 80 })({ languages: ["ar", "tr"] }).catch(e => e);
    expect(err).toBeInstanceOf(SttError);
    expect(err.message).toBe("stt connect timeout");
    expect(Date.now() - t0).toBeLessThan(1500);
    for (const s of hung.splice(0)) s.destroy();
    await new Promise<void>(r => tcp.close(() => r()));
    // The upgrade answered, session_started never came; the socket is let go.
    plans = ["silent"];
    t0 = Date.now();
    err = await elevenLabsSttFactory(cfg, { connectTimeoutMs: 80 })({ languages: ["ar", "tr"] }).catch(e => e);
    expect(err.message).toBe("stt connect timeout");
    expect(leaks(err)).toBe(false);
    await until(() => conns[0]!.closed !== undefined);
  });
});

describe("one link", () => {
  test("audio goes up as a JSON text frame whose base64 round-trips; commit false, sample_rate 16000", async () => {
    const s = await open();
    const a = pcm(1280), b = pcm(640, 7);
    s.sendAudio(a); s.sendAudio(Buffer.alloc(0)); s.sendAudio(b);
    await until(() => chunks(conns[0]!).length === 2);
    const c = conns[0]!;
    expect(c.frames.every(f => !f.binary)).toBe(true);
    expect(json(c)).toEqual([
      { message_type: "input_audio_chunk", audio_base_64: a.toString("base64"), commit: false, sample_rate: 16000 },
      { message_type: "input_audio_chunk", audio_base_64: b.toString("base64"), commit: false, sample_rate: 16000 },
    ]);
    expect(Object.keys(json(c)[0]!)).toEqual(["message_type", "audio_base_64", "commit", "sample_rate"]);
    expect(audioOf(c).equals(Buffer.concat([a, b]))).toBe(true);
    await s.close();
  });

  test("a partial gives non-final tokens with leading spaces and the language of each word's script", async () => {
    const s = await open(); const { tokens } = collect(s);
    const c = conns[0]!;
    partial(c, "  مرحبا  بك ");
    partial(c, "merhaba nasılsın");
    partial(c, "مرحبا OK 2024 abcمرحبا");
    await until(() => tokens.length === 3);
    expect(tokens[0]).toEqual([{ text: "مرحبا", isFinal: false, language: "ar" }, { text: " بك", isFinal: false, language: "ar" }]);
    expect(tokens[1]).toEqual([{ text: "merhaba", isFinal: false, language: "tr" }, { text: " nasılsın", isFinal: false, language: "tr" }]);
    // No letters, or letters of both scripts: no language.
    expect(tokens[2]).toEqual([{ text: "مرحبا", isFinal: false, language: "ar" }, { text: " OK", isFinal: false, language: "tr" },
      { text: " 2024", isFinal: false }, { text: " abcمرحبا", isFinal: false }]);
    expect(Object.keys(tokens[2]![2]!)).toEqual(["text", "isFinal"]);
    await s.close();
  });

  test("Latin words take the pair's other language; a pair without Arabic gives none", async () => {
    const s = await open(["ar", "en"]); const { tokens } = collect(s);
    partial(conns[0]!, "hello يا");
    await until(() => tokens.length === 1);
    expect(tokens[0]).toEqual([{ text: "hello", isFinal: false, language: "en" }, { text: " يا", isFinal: false, language: "ar" }]);
    await s.close();
    const t = await elevenLabsSttFactory(cfg, OPTS)({ languages: ["tr", "en"] as never });
    const got = collect(t);
    await until(() => conns.length === 2);
    partial(conns[1]!, "hello يا");
    await until(() => got.tokens.length === 1);
    expect(got.tokens[0]).toEqual([{ text: "hello", isFinal: false }, { text: " يا", isFinal: false }]);
    await t.close();
  });

  test("an empty partial delivers an empty list (R39); a missing text counts as empty", async () => {
    const s = await open(); const { tokens } = collect(s);
    partial(conns[0]!, "  ");
    send(conns[0]!, { message_type: "partial_transcript" });
    await until(() => tokens.length === 2);
    expect(tokens).toEqual([[], []]);
    await s.close();
  });

  test("a commit gives finals with spaces, confidence and script languages, then the endpoint, in one call", async () => {
    const s = await open(); const { tokens } = collect(s);
    const c = conns[0]!;
    s.sendAudio(pcm(32000));
    // The plain committed_transcript is ignored whether it comes first or second.
    send(c, { message_type: "committed_transcript", text: "مرحبا merhaba" });
    commit(c, [{ text: "مرحبا", end: 0.5, logprob: Math.log(0.5) }, { text: "merhaba", end: 0.9, logprob: 0.2 }, { text: "x-1", end: 1, logprob: Number.NaN }]);
    send(c, { message_type: "committed_transcript", text: "مرحبا merhaba x-1" });
    await until(() => tokens.length === 1);
    await sleep(30);
    expect(tokens).toHaveLength(1);
    expect(tokens[0]).toEqual([
      { text: "مرحبا", isFinal: true, language: "ar", confidence: 0.5 },
      { text: " merhaba", isFinal: true, language: "tr", confidence: 1 },
      { text: " x-1", isFinal: true, language: "tr" },
      END,
    ]);
    expect(tokens[0]![0]!.confidence).toBeCloseTo(0.5, 12);
    await s.close();
  });

  test("items of other types are skipped; a commit whose words yield nothing falls back to its text", async () => {
    const s = await open(); const { tokens } = collect(s);
    const c = conns[0]!;
    s.sendAudio(pcm(3200));
    send(c, { message_type: "committed_transcript_with_timestamps", text: " İyi  günler ", language_code: "en",
      words: [{ text: "(laughs)", type: "audio_event", start: 0, end: 0.1 }] });
    await until(() => tokens.length === 1);
    expect(tokens[0]).toEqual([{ text: "İyi", isFinal: true, language: "tr" }, { text: " günler", isFinal: true, language: "tr" }, END]);
    await s.close();
  });

  test("an empty commit delivers the endpoint alone and opens no second connection", async () => {
    const s = await open(); const { tokens, errors } = collect(s);
    s.sendAudio(pcm(3200));
    emptyCommit(conns[0]!);
    await until(() => tokens.length === 1);
    expect(tokens[0]).toEqual([END]);
    s.sendAudio(pcm(640));
    await until(() => chunks(conns[0]!).length === 2);
    await sleep(50);
    expect(conns).toHaveLength(1);
    expect(conns[0]!.closed).toBeUndefined();
    expect(errors).toEqual([]);
    await s.close();
  });

  test.each([
    ["a binary frame", (c: Conn) => c.ws.send(Buffer.from([1, 2, 3]))],
    ["a non-JSON text frame", (c: Conn) => c.ws.send("not json {")],
    ["a JSON text frame that is not an object", (c: Conn) => c.ws.send("[1,2]")],
  ])("%s fails the stream with stt bad frame", async (_name, act) => {
    const s = await open(); const { errors } = collect(s);
    act(conns[0]!);
    await until(() => errors.length === 1);
    expect(errors[0]).toBeInstanceOf(SttError);
    expect(errors[0]!.message).toBe("stt bad frame");
    expect((errors[0] as SttError).code).toBe("bad_frame");
    await s.close();
  });

  test("messages of other types without an error are ignored", async () => {
    const s = await open(); const { tokens, errors } = collect(s);
    send(conns[0]!, { message_type: "something_new", text: "x" });
    send(conns[0]!, { message_type: "session_started", session_id: "again" });
    partial(conns[0]!, "a");
    await until(() => tokens.length === 1);
    expect(errors).toEqual([]);
    expect(tokens).toHaveLength(1);
    await s.close();
  });
});

/** A frame of `n` zero bytes. */
const zeros = (n: number) => Buffer.alloc(n);
/** Sends `total` bytes of recognisable PCM in `size`-byte chunks; returns what was sent. */
function feed(s: SttStream, total: number, size = 3200, seed = 0): Buffer {
  const all = pcm(total, seed);
  for (let at = 0; at < total; at += size) s.sendAudio(all.subarray(at, Math.min(total, at + size)));
  return all;
}
const toks = (...texts: string[]) => texts.map((t, i) => ({ text: (i === 0 ? "" : " ") + t, isFinal: false }));

describe("rotation: a new link per utterance", () => {
  test("after a non-empty commit the first link is closed and a second opens; it hears the replay, then the audio sent meanwhile", async () => {
    plans = ["start", "silent"];
    const s = await open(); const { tokens, errors } = collect(s);
    const c0 = conns[0]!;
    const sent = feed(s, 32000); // one second
    await until(() => audioOf(c0).length === 32000);
    commit(c0, [{ text: "bir", end: 0.2 }, { text: "iki", end: 0.6 }]);
    // Anything more from the finished link is not used.
    partial(c0, "late");
    commit(c0, [{ text: "late", end: 0.9 }]);
    await until(() => conns.length === 2);
    const framesOfFirst = c0.frames.length;
    const meanwhile = [pcm(6400, 3), pcm(6400, 5)];
    for (const m of meanwhile) s.sendAudio(m);
    started(conns[1]!);
    const c1 = conns[1]!;
    await until(() => audioOf(c1).length === 12800 + 12800);
    // The replay: exactly the bytes sent on the first link from 0.6 s (byte 19 200) on.
    expect(audioOf(c1).equals(Buffer.concat([sent.subarray(19200), ...meanwhile]))).toBe(true);
    // The queue went up joined, in messages of at most 32 000 bytes: here one.
    expect(chunks(c1)).toHaveLength(1);
    // Audio after the open goes straight to the new link.
    s.sendAudio(pcm(640, 9));
    await until(() => chunks(c1).length === 2);
    await until(() => c0.closed !== undefined);
    expect(c0.closed).toBe(1000);
    expect(c0.frames).toHaveLength(framesOfFirst);
    expect(tokens).toEqual([[{ text: "bir", isFinal: true, language: "tr" }, { text: " iki", isFinal: true, language: "tr" }, END]]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("a last word end older than the ring replays the whole ring: the last 64 000 bytes", async () => {
    const s = await open(); collect(s);
    const sent = feed(s, 96000, 6000); // three seconds
    await until(() => audioOf(conns[0]!).length === 96000);
    commit(conns[0]!, [{ text: "a", end: 0.5 }]);
    await until(() => conns.length === 2 && audioOf(conns[1]!).length === 64000);
    expect(audioOf(conns[1]!).equals(sent.subarray(32000))).toBe(true);
    expect(chunks(conns[1]!).map(m => Buffer.from(String(m["audio_base_64"]), "base64").length)).toEqual([32000, 32000]);
    await s.close();
  });

  test.each([
    ["no end", {}],
    ["a negative end", { end: -1 }],
    ["an end that is not a number", { end: "0.2" as unknown as number }],
    ["an end at or past the bytes sent", { end: 1 }],
  ])("%s on the last word: no replay", async (_name, w) => {
    const s = await open(); collect(s);
    feed(s, 32000);
    await until(() => audioOf(conns[0]!).length === 32000);
    send(conns[0]!, { message_type: "committed_transcript_with_timestamps", text: "a b", words: [
      { text: "a", type: "word", end: 0.1 }, { text: " ", type: "spacing" }, { text: "b", type: "word", ...w }] });
    await until(() => conns.length === 2);
    await sleep(50);
    expect(conns[1]!.frames).toEqual([]);
    // Not dirty: a release costs nothing.
    s.finalize();
    await sleep(30);
    expect(conns[1]!.frames).toEqual([]);
    expect(conns).toHaveLength(2);
    await s.close();
  });

  test("keepalive bytes count on the link's clock and go into the ring", async () => {
    const s = await open(); collect(s);
    const sent = feed(s, 32000);
    s.keepAlive();
    await until(() => audioOf(conns[0]!).length === 35200);
    commit(conns[0]!, [{ text: "a", end: 0.9 }]);
    await until(() => conns.length === 2 && audioOf(conns[1]!).length === 6400);
    expect(audioOf(conns[1]!).equals(Buffer.concat([sent.subarray(28800), zeros(3200)]))).toBe(true);
    await s.close();
  });

  test("rotations in automatic mode keep no finished link behind (no growth over a long session)", async () => {
    const s = await open(); const { tokens } = collect(s);
    for (let i = 0; i < 5; i++) {
      s.sendAudio(pcm(3200));
      commit(conns[i]!, [{ text: `w${i}` }]);
      await until(() => conns.length === i + 2 && tokens.length === i + 1);
    }
    // Internal state on purpose: what a finished link keeps (its slot, its 2 s ring) is not observable otherwise.
    expect((s as unknown as { slots: unknown[] }).slots).toHaveLength(1);
    await s.close();
  });

  test("the pending queue holds at most 160 000 bytes; the oldest whole chunks go first", async () => {
    plans = ["start", "silent"];
    const s = await open(); collect(s);
    s.sendAudio(pcm(3200));
    commit(conns[0]!, [{ text: "a" }]); // no end: no replay
    await until(() => conns.length === 2);
    const all = Array.from({ length: 30 }, (_, i) => pcm(6400, i));
    for (const a of all) s.sendAudio(a); // 192 000 bytes
    started(conns[1]!);
    await until(() => audioOf(conns[1]!).length === 160000);
    expect(audioOf(conns[1]!).equals(Buffer.concat(all.slice(5)))).toBe(true);
    expect(chunks(conns[1]!).map(m => Buffer.from(String(m["audio_base_64"]), "base64").length)).toEqual([32000, 32000, 32000, 32000, 32000]);
    await s.close();
  });
});

describe("finalize and keepAlive", () => {
  test("finalize on a dirty link: one frame of 12 800 zero bytes with commit true; a new link opens; the retiring link's commit is delivered and it is closed", async () => {
    const s = await open(); const { tokens, errors } = collect(s);
    const c0 = conns[0]!;
    s.sendAudio(pcm(6400));
    s.finalize();
    await until(() => chunks(c0).length === 2);
    expect(json(c0)[1]).toEqual({ message_type: "input_audio_chunk", audio_base_64: zeros(12800).toString("base64"), commit: true, sample_rate: 16000 });
    await until(() => conns.length === 2);
    const c1 = conns[1]!;
    // Audio after the release goes to the new link, not the retiring one; no replay.
    s.sendAudio(pcm(640, 1));
    await until(() => chunks(c1).length === 1);
    expect(audioOf(c1).equals(pcm(640, 1))).toBe(true);
    // The retiring link's partials are handled as usual.
    partial(c0, "merhaba");
    await until(() => tokens.length === 1);
    // The new link's token lists that arrive before the retiring link's commit come after it.
    partial(c1, "yeni");
    await sleep(30);
    expect(tokens).toHaveLength(1);
    commit(c0, [{ text: "merhaba", end: 0.2 }]);
    await until(() => tokens.length === 3);
    expect(tokens).toEqual([
      [{ text: "merhaba", isFinal: false, language: "tr" }],
      [{ text: "merhaba", isFinal: true, language: "tr" }, END],
      [{ text: "yeni", isFinal: false, language: "tr" }],
    ]);
    await until(() => c0.closed !== undefined);
    expect(c0.closed).toBe(1000);
    expect(chunks(c0)).toHaveLength(2);
    // After the retiring link finished, the new link's lists flow at once.
    partial(c1, "yeni gün");
    await until(() => tokens.length === 4);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("an empty commit ends a retiring link too: the endpoint alone, then the link is closed", async () => {
    const s = await open(); const { tokens, errors } = collect(s);
    s.sendAudio(pcm(6400));
    s.finalize();
    await until(() => conns.length === 2);
    emptyCommit(conns[0]!);
    await until(() => tokens.length === 1);
    expect(tokens).toEqual([[END]]);
    await until(() => conns[0]!.closed !== undefined);
    expect(conns[0]!.closed).toBe(1000);
    // The current link is the new one and is not dirty: no third link.
    s.finalize();
    await sleep(50);
    expect(conns).toHaveLength(2);
    expect(conns[1]!.frames).toEqual([]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("a newer link's commit rotates at once, but its lists wait for the older retiring link's commit", async () => {
    const s = await open(); const { tokens, errors } = collect(s);
    const c0 = conns[0]!;
    s.sendAudio(pcm(6400));
    s.finalize();
    await until(() => conns.length === 2);
    const c1 = conns[1]!;
    s.sendAudio(pcm(16000, 2));
    await until(() => audioOf(c1).length === 16000);
    partial(c1, "p1");
    commit(c1, [{ text: "c1", end: 0.25 }]);
    await until(() => conns.length === 3);
    await until(() => c1.closed !== undefined);
    // The replay of the newer link reached the third link at once.
    await until(() => audioOf(conns[2]!).length === 8000);
    partial(conns[2]!, "p2");
    await sleep(30);
    expect(tokens).toEqual([]);
    commit(c0, [{ text: "c0" }]);
    await until(() => tokens.length === 4);
    expect(tokens).toEqual([
      [{ text: "c0", isFinal: true, language: "tr" }, END],
      [{ text: "p1", isFinal: false, language: "tr" }],
      [{ text: "c1", isFinal: true, language: "tr" }, END],
      [{ text: "p2", isFinal: false, language: "tr" }],
    ]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("two retiring links: the newer one's commit waits for the older one's", async () => {
    const s = await open(); const { tokens, errors } = collect(s);
    s.sendAudio(pcm(6400));
    s.finalize();
    await until(() => conns.length === 2);
    s.sendAudio(pcm(6400, 1));
    await until(() => chunks(conns[1]!).length === 1);
    s.finalize();
    await until(() => conns.length === 3 && chunks(conns[1]!).length === 2);
    commit(conns[1]!, [{ text: "two" }]);
    await sleep(30);
    expect(tokens).toEqual([]);
    commit(conns[0]!, [{ text: "one" }]);
    await until(() => tokens.length === 2);
    expect(tokens.map(t => t[0]!.text)).toEqual(["one", "two"]);
    // Both finalize timers were cancelled by the commits.
    await sleep(OPTS.finalizeTimeoutMs + 50);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("finalize on a link that is not dirty sends nothing and opens nothing; a second finalize right after the first does nothing", async () => {
    const s = await open(); const { errors } = collect(s);
    s.finalize();
    await sleep(50);
    expect(conns).toHaveLength(1);
    expect(conns[0]!.frames).toEqual([]);
    s.sendAudio(pcm(3200));
    s.finalize(); s.finalize();
    await until(() => conns.length === 2);
    await sleep(50);
    expect(chunks(conns[0]!).filter(m => m["commit"] === true)).toHaveLength(1);
    expect(conns).toHaveLength(2);
    expect(conns[1]!.frames).toEqual([]);
    emptyCommit(conns[0]!);
    await sleep(30);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("an empty commit makes the current link clean: a release after it costs nothing", async () => {
    const s = await open(); const { tokens } = collect(s);
    s.sendAudio(pcm(3200));
    emptyCommit(conns[0]!);
    await until(() => tokens.length === 1);
    s.finalize();
    await sleep(50);
    expect(chunks(conns[0]!)).toHaveLength(1);
    expect(conns).toHaveLength(1);
    await s.close();
  });

  test("finalize while a link opens with pending audio is applied right after that audio", async () => {
    plans = ["start", "silent"];
    const s = await open(); const { errors } = collect(s);
    s.sendAudio(pcm(3200));
    commit(conns[0]!, [{ text: "a" }]); // no replay
    await until(() => conns.length === 2);
    s.sendAudio(pcm(6400, 4));
    s.finalize();
    s.sendAudio(pcm(640, 8)); // still pending: it goes up before the commit too
    started(conns[1]!);
    const c1 = conns[1]!;
    await until(() => chunks(c1).length === 2);
    expect(audioOf(c1).subarray(0, 7040).equals(Buffer.concat([pcm(6400, 4), pcm(640, 8)]))).toBe(true);
    expect(chunks(c1).map(m => m["commit"])).toEqual([false, true]);
    expect(Buffer.from(String(chunks(c1)[1]!["audio_base_64"]), "base64").equals(zeros(12800))).toBe(true);
    await until(() => conns.length === 3);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("finalize while a link opens with nothing pending does nothing", async () => {
    plans = ["start", "silent"];
    const s = await open(); const { errors } = collect(s);
    s.sendAudio(pcm(3200));
    commit(conns[0]!, [{ text: "a" }]);
    await until(() => conns.length === 2);
    s.finalize();
    started(conns[1]!);
    await sleep(50);
    expect(conns[1]!.frames).toEqual([]);
    expect(conns).toHaveLength(2);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("a retiring link with no commit within finalizeTimeoutMs fails the stream once with stt finalize timeout", async () => {
    const s = await open(); const { errors, tokens } = collect(s);
    s.sendAudio(pcm(3200));
    s.finalize();
    await until(() => conns.length === 2);
    await until(() => errors.length === 1, 1000);
    await sleep(100);
    expect(errors).toHaveLength(1);
    expect(errors[0]).toBeInstanceOf(SttError);
    expect(errors[0]!.message).toBe("stt finalize timeout");
    expect((errors[0] as SttError).code).toBe("finalize_timeout");
    await until(() => conns.every(c => c.closed !== undefined));
    expect(tokens).toEqual([]);
    await s.close();
  });

  test("keepAlive sends 3 200 zero bytes with commit false and does not make the link dirty; without a current link it does nothing", async () => {
    plans = ["start", "silent"];
    const s = await open(); const { errors } = collect(s);
    s.keepAlive();
    await until(() => chunks(conns[0]!).length === 1);
    expect(json(conns[0]!)[0]).toEqual({ message_type: "input_audio_chunk", audio_base_64: zeros(3200).toString("base64"), commit: false, sample_rate: 16000 });
    s.finalize();
    await sleep(50);
    expect(chunks(conns[0]!)).toHaveLength(1);
    expect(conns).toHaveLength(1);
    s.sendAudio(pcm(3200));
    commit(conns[0]!, [{ text: "a" }]);
    await until(() => conns.length === 2);
    s.keepAlive(); // the second link is still opening
    started(conns[1]!);
    await sleep(50);
    expect(conns[1]!.frames).toEqual([]);
    expect(errors).toEqual([]);
    await s.close();
  });
});

/** PCM s16le, 16 kHz: a 300 Hz sine loud enough to be speech, `ms` long. */
function speech(ms: number): Buffer {
  const out = Buffer.alloc(ms * 32);
  for (let i = 0; i < out.length / 2; i++) out.writeInt16LE(Math.round(8000 * Math.sin((2 * Math.PI * 300 * i) / 16_000)), i * 2);
  return out;
}

describe("a second try after an empty commit", () => {
  type Note = { event: string; fields: Record<string, string | number | boolean> };
  /** 3 s of silence, 0.5 s of speech, 1 s of silence: the span is the last 3 s. */
  const HEARD = Buffer.concat([zeros(96_000), speech(500), zeros(32_000)]);
  const SPAN = HEARD.subarray(HEARD.length - 96_000);
  /** The silence after the speech: 0.6 s more than the 0.8 s the vendor waits for. */
  const PAD = 44_800;
  const noTry = (reason: string): Note => ({ event: "stt_empty_commit", fields: { tried: false, reason } });
  const said = (text: string) => [{ text, isFinal: true, language: "tr" }, END];
  const maybe = (text: string) => [{ text, isFinal: false, language: "tr" }];

  async function rig(over: Partial<Config> = {}, opts: Parameters<typeof elevenLabsSttFactory>[1] = OPTS) {
    const s = await elevenLabsSttFactory({ ...cfg, ...over }, opts)({ languages: ["ar", "tr"] });
    await until(() => conns.length === 1);
    const notes: Note[] = [];
    s.onNote?.((event, fields) => notes.push({ event, fields }));
    return { s, notes, ...collect(s) };
  }
  const say = (s: SttStream, all = HEARD) => { for (let at = 0; at < all.length; at += 6400) s.sendAudio(all.subarray(at, at + 6400)); };
  /** Says HEARD on the first link, which shows a partial and then commits nothing. Gives the two links opened then. */
  async function lose(s: SttStream): Promise<{ retry: Conn; mic: Conn }> {
    say(s);
    await until(() => audioOf(conns[0]!).length === HEARD.length);
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    await until(() => conns.length === 3 && conns.some((c, i) => i > 0 && audioOf(c).length === SPAN.length + PAD));
    const retry = conns.slice(1).find(c => c.frames.length > 0)!;
    return { retry, mic: conns.slice(1).find(c => c !== retry)! };
  }

  test("an empty commit after a partial is tried once more on a new link, and the words come out", async () => {
    const { s, tokens, errors, notes } = await rig();
    const { retry, mic } = await lose(s);
    expect(audioOf(retry).equals(Buffer.concat([SPAN, zeros(PAD)]))).toBe(true);
    expect(chunks(retry).every(m => m["commit"] === false && Buffer.from(String(m["audio_base_64"]), "base64").length <= 32_000)).toBe(true);
    await until(() => conns[0]!.closed === 1000);
    // The empty commit was not delivered; the retry link's partials are, as usual.
    expect(tokens).toEqual([maybe("Tamam.")]);
    expect(notes).toEqual([]);
    partial(retry, "Tam");
    commit(retry, [{ text: "Tamam.", end: 1.9 }]);
    await until(() => tokens.length === 3);
    expect(tokens).toEqual([maybe("Tamam."), maybe("Tam"), said("Tamam.")]);
    await until(() => retry.closed === 1000);
    await sleep(30);
    expect(notes).toEqual([{ event: "stt_second_try", fields: { ms: expect.any(Number), bytes: SPAN.length, result: "text" } }]);
    expect(Number.isInteger(notes[0]!.fields["ms"])).toBe(true);
    // The microphone's link heard none of it and is still the current one.
    expect(mic.frames).toEqual([]);
    expect(conns).toHaveLength(3);
    expect(errors).toEqual([]);
    expect((s as unknown as { slots: unknown[] }).slots).toHaveLength(1);
    await s.close();
  });

  test("audio that arrives during the second try comes out after the recovered words", async () => {
    const { s, tokens, errors } = await rig();
    const { retry, mic } = await lose(s);
    s.sendAudio(pcm(6400, 3));
    await until(() => audioOf(mic).length === 6400);
    expect(audioOf(mic).equals(pcm(6400, 3))).toBe(true);
    commit(mic, [{ text: "Evet." }]);
    await until(() => conns.length === 4);
    await sleep(30);
    expect(tokens).toEqual([maybe("Tamam.")]);
    commit(retry, [{ text: "Tamam." }]);
    await until(() => tokens.length === 3);
    await sleep(30);
    expect(tokens).toEqual([maybe("Tamam."), said("Tamam."), said("Evet.")]);
    expect(audioOf(retry)).toHaveLength(SPAN.length + PAD);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("speech that started again before the empty commit reaches the microphone's new link whole", async () => {
    const { s, tokens, errors, notes } = await rig();
    // 3 s silence, 1 s speech, 1 s silence, 0.3 s speech: again is 1.5–4.7 s, later the last 0.6 s.
    const heard = Buffer.concat([zeros(96_000), speech(1000), zeros(32_000), speech(300)]);
    const again = heard.subarray(48_000, 150_400), later = heard.subarray(150_400);
    say(s, heard);
    await until(() => audioOf(conns[0]!).length === heard.length);
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    await until(() => conns.length === 3);
    const after = [pcm(6400, 3), pcm(6400, 5)];
    for (const a of after) s.sendAudio(a);
    const whole = Buffer.concat([later, ...after]);
    await until(() => conns.slice(1).some(c => audioOf(c).length === again.length + PAD)
      && conns.slice(1).some(c => audioOf(c).length === whole.length));
    const retry = conns.slice(1).find(c => audioOf(c).length === again.length + PAD)!;
    const mic = conns.slice(1).find(c => c !== retry)!;
    expect(audioOf(retry).equals(Buffer.concat([again, zeros(PAD)]))).toBe(true);
    expect(audioOf(mic).equals(whole)).toBe(true);
    commit(mic, [{ text: "Evet." }]);
    await until(() => conns.length === 4);
    await sleep(30);
    expect(tokens).toEqual([maybe("Tamam.")]);
    commit(retry, [{ text: "Tamam." }]);
    await until(() => tokens.length === 3);
    expect(tokens).toEqual([maybe("Tamam."), said("Tamam."), said("Evet.")]);
    expect(notes.map(n => n.fields["bytes"])).toEqual([again.length]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test.each([
    ["an empty answer", (c: Conn) => emptyCommit(c), "empty"],
    ["a close", (c: Conn) => c.ws.close(1011), "failed"],
    ["a vendor error", (c: Conn) => send(c, { message_type: "transcriber_error", error: "x" }), "failed"],
    ["a timeout", (_c: Conn) => {}, "timeout"],
  ])("%s of the second try gives the endpoint alone and keeps the stream alive", async (_name, act, result) => {
    const { s, tokens, errors, notes } = await rig({}, { ...OPTS, secondTryTimeoutMs: 250 });
    const { retry, mic } = await lose(s);
    partial(mic, "Evet"); // held until the second try is over
    await sleep(20);
    act(retry);
    await until(() => tokens.length === 3);
    expect(tokens).toEqual([maybe("Tamam."), [END], maybe("Evet")]);
    await until(() => retry.closed !== undefined);
    s.sendAudio(pcm(640, 5));
    await until(() => audioOf(mic).length === 640);
    commit(mic, [{ text: "Evet" }]);
    await until(() => tokens.length === 4);
    await sleep(300); // past the second try's timer
    expect(tokens).toHaveLength(4);
    expect(tokens[3]).toEqual(said("Evet"));
    expect(notes.map(n => n.fields["result"])).toEqual([result]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("a second try whose connection is refused gives the endpoint alone", async () => {
    plans = ["start", "start", { status: 503 }];
    const { s, tokens, errors, notes } = await rig();
    say(s);
    s.finalize();
    await until(() => conns.length === 2);
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    await until(() => tokens.length === 2);
    expect(tokens).toEqual([maybe("Tamam."), [END]]);
    expect(notes.map(n => n.fields["result"])).toEqual(["failed"]);
    expect(errors).toEqual([]);
    s.sendAudio(pcm(640));
    await until(() => audioOf(conns[1]!).length === 640);
    await s.close();
  });

  test("no second try without a partial, without speech in the ring, or twice for one utterance", async () => {
    const { s, tokens, notes } = await rig();
    const c = conns[0]!;
    // Speech, but no partial since the last commit (an empty partial is none).
    say(s);
    await until(() => audioOf(c).length === HEARD.length);
    partial(c, "");
    emptyCommit(c);
    await until(() => tokens.length === 2);
    // A partial, but the ring (the last 8 s) holds no speech any more.
    for (let i = 0; i < 40; i++) s.sendAudio(zeros(6400));
    await until(() => audioOf(c).length === HEARD.length + 256_000);
    partial(c, "x");
    emptyCommit(c);
    await until(() => tokens.length === 4);
    // That commit used the partial up: speech with no new one is not tried again.
    say(s);
    emptyCommit(c);
    await until(() => tokens.length === 5);
    await sleep(30);
    expect(tokens).toEqual([[], [END], maybe("x"), [END], [END]]);
    expect(conns).toHaveLength(1);
    // only an empty commit that follows a partial is worth a note
    expect(notes).toEqual([noTry("no_speech")]);
    await s.close();

    // The second try itself shows a partial and commits nothing: that is the end of it.
    conns = [];
    const again = await rig();
    const { retry } = await lose(again.s);
    partial(retry, "Tamam.");
    emptyCommit(retry);
    await until(() => again.tokens.length === 3);
    await sleep(50);
    expect(again.tokens).toEqual([maybe("Tamam."), maybe("Tamam."), [END]]);
    expect(conns).toHaveLength(3);
    expect(again.notes).toEqual([noTry("already_tried"), { event: "stt_second_try", fields: { ms: expect.any(Number), bytes: SPAN.length, result: "empty" } }]);
    await again.s.close();
  });

  test("speech that is still running when the empty commit comes, with nothing before it, gets no second try", async () => {
    const { s, tokens, notes } = await rig();
    const heard = Buffer.concat([zeros(96_000), speech(1000)]);
    say(s, heard);
    await until(() => audioOf(conns[0]!).length === heard.length);
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    await until(() => tokens.length === 2);
    await sleep(30);
    expect(tokens).toEqual([maybe("Tamam."), [END]]);
    expect(conns).toHaveLength(1);
    expect(notes).toEqual([noTry("still_running")]);
    await s.close();
  });

  test("an empty partial on the second try's link is not delivered: it would withdraw the utterance that waits for it", async () => {
    const { s, tokens, errors } = await rig();
    const { retry } = await lose(s);
    partial(retry, ""); // a new link's first partial can be empty
    partial(retry, "Tam");
    commit(retry, [{ text: "Tamam." }]);
    await until(() => tokens.length >= 3);
    await sleep(30);
    expect(tokens).toEqual([maybe("Tamam."), maybe("Tam"), said("Tamam.")]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("the silence after the speech follows the silence the vendor waits for: 0.6 s more, and 1 s at least", async () => {
    for (const [sttSilenceMs, ms] of [[1200, 1800], [3000, 3600], [300, 1000]] as const) {
      conns = [];
      const { s } = await rig({ sttSilenceMs });
      expect(conns[0]!.url.searchParams.get("vad_silence_threshold_secs")).toBe(String(sttSilenceMs / 1000));
      say(s);
      await until(() => audioOf(conns[0]!).length === HEARD.length);
      partial(conns[0]!, "Tamam.");
      emptyCommit(conns[0]!);
      await until(() => conns.length === 3 && conns.slice(1).some(c => audioOf(c).length >= SPAN.length + ms * 32));
      await sleep(30);
      const retry = conns.slice(1).find(c => c.frames.length > 0)!;
      expect(audioOf(retry).equals(Buffer.concat([SPAN, zeros(ms * 32)])), `${sttSilenceMs} ms`).toBe(true);
      await s.close();
    }
  });

  test("newer speech longer than the pending queue: its last 5 s wait for the microphone's link, and the queue's bound then takes only the oldest of it", async () => {
    plans = ["start", "silent", "silent"];
    const { s, tokens, errors } = await rig();
    // 0.2 s of silence, 0.5 s of speech, 1 s of silence, then 6 s of speech that is still running: `later` is its 6.3 s
    const heard = Buffer.concat([zeros(6_400), speech(500), zeros(32_000), speech(6000)]);
    const again = heard.subarray(0, 44_800), later = heard.subarray(44_800);
    expect(later).toHaveLength(201_600);
    say(s, heard);
    await until(() => audioOf(conns[0]!).length === heard.length);
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    await until(() => conns.length === 3);
    // both new links are still opening when two more frames arrive
    const after = [pcm(6400, 3), pcm(6400, 5)];
    for (const a of after) s.sendAudio(a);
    for (const c of conns.slice(1)) started(c);
    await until(() => conns.slice(1).some(c => audioOf(c).length === again.length + PAD) && conns.slice(1).some(c => audioOf(c).length >= 160_000));
    await sleep(30);
    const retry = conns.slice(1).find(c => audioOf(c).length === again.length + PAD)!;
    const mic = conns.slice(1).find(c => c !== retry)!;
    expect(audioOf(retry).equals(Buffer.concat([again, zeros(PAD)]))).toBe(true);
    // 5 s in all: the two frames pushed the oldest 0.4 s of what was kept out, and nothing else
    expect(audioOf(mic)).toHaveLength(160_000);
    expect(audioOf(mic).equals(Buffer.concat([later.subarray(later.length - 160_000 + 12_800), ...after]))).toBe(true);
    commit(retry, [{ text: "Tamam." }]);
    await until(() => tokens.length === 2);
    expect(tokens).toEqual([maybe("Tamam."), said("Tamam.")]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("two second tries at once: the microphone's new link is itself answered with an empty commit", async () => {
    const { s, tokens, errors, notes } = await rig();
    const first = await lose(s);
    say(s);
    await until(() => audioOf(first.mic).length === HEARD.length);
    partial(first.mic, "Evet.");
    emptyCommit(first.mic);
    await until(() => conns.length === 5 && conns.slice(3).some(c => audioOf(c).length === SPAN.length + PAD));
    const retry = conns.slice(3).find(c => c.frames.length > 0)!;
    const mic = conns.slice(3).find(c => c !== retry)!;
    s.sendAudio(pcm(640, 7));
    await until(() => audioOf(mic).length === 640);
    partial(mic, "Peki");
    // the newer second try answers first: its words, and the newest link's, wait for the older one
    commit(retry, [{ text: "Evet." }]);
    await sleep(40);
    expect(tokens).toEqual([maybe("Tamam.")]);
    commit(first.retry, [{ text: "Tamam." }]);
    await until(() => tokens.length === 5);
    expect(tokens).toEqual([maybe("Tamam."), said("Tamam."), maybe("Evet."), said("Evet."), maybe("Peki")]);
    expect(notes.map(n => [n.event, n.fields["result"]])).toEqual([["stt_second_try", "text"], ["stt_second_try", "text"]]);
    expect(errors).toEqual([]);
    await until(() => first.retry.closed === 1000 && retry.closed === 1000);
    expect((s as unknown as { slots: unknown[] }).slots).toHaveLength(1);
    await s.close();
  });

  test("finalize() and keepAlive() during a second try act on the microphone's link only", async () => {
    const { s, tokens, errors, notes } = await rig({}, { ...OPTS, finalizeTimeoutMs: 2000, secondTryTimeoutMs: 800 });
    const { retry, mic } = await lose(s);
    // Internal state on purpose: the microphone's new link must have opened for a keepalive to go anywhere.
    await until(() => (s as unknown as { current?: unknown }).current !== undefined);
    s.keepAlive();
    s.sendAudio(pcm(6400, 3));
    s.finalize();
    await until(() => conns.length === 4 && chunks(mic).length === 3);
    await sleep(30);
    expect(audioOf(retry)).toHaveLength(SPAN.length + PAD);
    expect(audioOf(mic).equals(Buffer.concat([zeros(3_200), pcm(6400, 3), zeros(12_800)]))).toBe(true);
    expect(chunks(mic).map(m => m["commit"])).toEqual([false, false, true]);
    // the released link's commit waits for the second try, which never answers: its timer gives the endpoint
    commit(mic, [{ text: "Evet." }]);
    await sleep(30);
    expect(tokens).toEqual([maybe("Tamam.")]);
    await until(() => tokens.length === 3);
    expect(tokens).toEqual([maybe("Tamam."), [END], said("Evet.")]);
    expect(notes.map(n => n.fields["result"])).toEqual(["timeout"]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("a retiring link's empty commit after a partial gets its second try too", async () => {
    const { s, tokens, errors, notes } = await rig();
    say(s);
    s.finalize();
    await until(() => conns.length === 2);
    const mic = conns[1]!;
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    // One more connection only: finalize() already opened the microphone's.
    const span = SPAN.length + 12_800; // the release's padding is part of what the link heard
    await until(() => conns.length === 3 && audioOf(conns[2]!).length === span + PAD);
    expect(audioOf(conns[2]!).equals(Buffer.concat([SPAN, zeros(12_800 + PAD)]))).toBe(true);
    s.sendAudio(pcm(640));
    await until(() => audioOf(mic).length === 640);
    partial(mic, "Evet");
    await sleep(OPTS.finalizeTimeoutMs + 50); // the release's own timer no longer runs
    expect(errors).toEqual([]);
    expect(tokens).toEqual([maybe("Tamam.")]);
    commit(conns[2]!, [{ text: "Tamam." }]);
    await until(() => tokens.length === 3);
    expect(tokens).toEqual([maybe("Tamam."), said("Tamam."), maybe("Evet")]);
    expect(notes.map(n => n.fields)).toEqual([{ ms: expect.any(Number), bytes: span, result: "text" }]);
    expect(conns).toHaveLength(3);
    await s.close();
  });

  test("a release right after the last word: the retiring link's speech has ended, and gets its second try", async () => {
    const { s, tokens, notes } = await rig();
    const heard = Buffer.concat([zeros(96_000), speech(1000)]);
    say(s, heard);
    s.finalize();
    await until(() => conns.length === 2);
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    const again = Buffer.concat([heard.subarray(48_000), zeros(12_800)]);
    await until(() => conns.length === 3 && audioOf(conns[2]!).length === again.length + PAD);
    expect(audioOf(conns[2]!).equals(Buffer.concat([again, zeros(PAD)]))).toBe(true);
    commit(conns[2]!, [{ text: "Tamam." }]);
    await until(() => tokens.length === 2);
    expect(tokens).toEqual([maybe("Tamam."), said("Tamam.")]);
    expect(notes.map(n => n.fields["bytes"])).toEqual([again.length]);
    expect(conns[1]!.frames).toEqual([]);
    await s.close();
  });

  test("with an older link still owing its commit, a second try's words wait for it", async () => {
    const { s, tokens, errors } = await rig({}, { ...OPTS, finalizeTimeoutMs: 2000 });
    s.sendAudio(pcm(3200));
    s.finalize();
    await until(() => conns.length === 2);
    say(s);
    await until(() => audioOf(conns[1]!).length === HEARD.length);
    partial(conns[1]!, "Tamam.");
    emptyCommit(conns[1]!);
    await until(() => conns.slice(2).some(c => audioOf(c).length === SPAN.length + PAD));
    commit(conns.slice(2).find(c => c.frames.length > 0)!, [{ text: "Tamam." }]);
    await sleep(30);
    expect(tokens).toEqual([]);
    commit(conns[0]!, [{ text: "Evet." }]);
    await until(() => tokens.length === 3);
    expect(tokens).toEqual([said("Evet."), maybe("Tamam."), said("Tamam.")]);
    expect(errors).toEqual([]);
    await s.close();
  });

  test("close() and a stream failure during a second try end it: every socket closed, no callback after", async () => {
    const a = await rig({}, { ...OPTS, secondTryTimeoutMs: 100 });
    await lose(a.s);
    await a.s.close();
    await until(() => conns.every(c => c.closed !== undefined));
    await sleep(150);
    expect(a.tokens).toEqual([maybe("Tamam.")]);
    expect(a.notes).toEqual([]);
    expect(a.errors).toEqual([]);

    conns = [];
    const b = await rig({}, { ...OPTS, secondTryTimeoutMs: 100 });
    const { mic } = await lose(b.s);
    mic.ws.close(1011); // the microphone's own link fails the stream, as ever
    await until(() => b.errors.length === 1);
    await until(() => conns.every(c => c.closed !== undefined));
    await sleep(150);
    expect(b.tokens).toEqual([maybe("Tamam.")]);
    expect(b.notes).toEqual([]);
    expect(b.errors).toHaveLength(1);
    await b.s.close();
  });

  test("with the setting off an empty commit is delivered as before", async () => {
    const { s, tokens, notes } = await rig({ sttSecondTry: "off" });
    say(s);
    await until(() => audioOf(conns[0]!).length === HEARD.length);
    partial(conns[0]!, "Tamam.");
    emptyCommit(conns[0]!);
    await until(() => tokens.length === 2);
    await sleep(50);
    expect(tokens).toEqual([maybe("Tamam."), [END]]);
    expect(conns).toHaveLength(1);
    expect(conns[0]!.closed).toBeUndefined();
    expect(notes).toEqual([noTry("off")]);
    await s.close();
  });
});

describe("failures", () => {
  test("a vendor error in mid-stream fails once with its code; every socket is terminated; later calls do nothing", async () => {
    const s = await open(); const { errors, tokens } = collect(s);
    s.sendAudio(pcm(3200));
    s.finalize(); // the first link retires, a second opens
    await until(() => conns.length === 2);
    send(conns[1]!, { message_type: "quota_exceeded", error: `Quota exceeded for ${"x".repeat(400)}` });
    send(conns[1]!, { message_type: "rate_limited", error: "again" });
    await until(() => errors.length === 1);
    const e = errors[0] as SttError;
    expect(e).toBeInstanceOf(SttError);
    expect(e.message).toBe("stt error quota_exceeded");
    expect(e.code).toBe("quota_exceeded");
    expect(e.detail).toHaveLength(300);
    expect(e.message).not.toContain("Quota");
    await until(() => conns.every(c => c.closed !== undefined));
    const before = conns.map(c => c.frames.length);
    s.sendAudio(pcm(3200)); s.finalize(); s.keepAlive();
    await sleep(50);
    expect(conns.map(c => c.frames.length)).toEqual(before);
    expect(conns).toHaveLength(2);
    expect(errors).toHaveLength(1);
    expect(tokens).toEqual([]);
    await expect(s.close()).resolves.toBeUndefined();
  });

  test.each([
    [{ message_type: "Weird-Type", error: 42 }, "error", undefined],
    [{ message_type: "x".repeat(41), error: "e" }, "error", "e"],
    [{ error: "e" }, "error", "e"],
    [{ message_type: "commit_throttled", error: "too soon" }, "commit_throttled", "too soon"],
  ])("an error message %j gives code %s", async (msg, code, detail) => {
    const s = await open(); const { errors } = collect(s);
    send(conns[0]!, msg);
    await until(() => errors.length === 1);
    expect(errors[0]!.message).toBe(`stt error ${code}`);
    expect((errors[0] as SttError).code).toBe(code);
    expect((errors[0] as SttError).detail).toBe(detail);
    await s.close();
  });

  test.each([
    ["a close", (c: Conn) => c.ws.close(1011), "stt closed 1011", 1011],
    ["a drop", (c: Conn) => c.ws.terminate(), "stt closed 1006", 1006],
  ])("%s of the current link fails the stream", async (_name, act, message, closeCode) => {
    const s = await open(); const { errors } = collect(s);
    act(conns[0]!);
    await until(() => errors.length === 1);
    await sleep(30);
    expect(errors).toHaveLength(1);
    expect(errors[0]!.message).toBe(message);
    expect((errors[0] as SttError).code).toBe("closed");
    expect((errors[0] as SttError).closeCode).toBe(closeCode);
    await s.close();
  });

  test("a retiring link that closes before its commit fails the stream", async () => {
    const s = await open(); const { errors } = collect(s);
    s.sendAudio(pcm(3200));
    s.finalize();
    await until(() => conns.length === 2);
    conns[0]!.ws.close(1000);
    await until(() => errors.length === 1);
    expect(errors[0]!.message).toBe("stt closed 1000");
    await s.close();
  });

  test("the close of, or an error from, a link the adapter finished is not an error", async () => {
    const s = await open(); const { errors } = collect(s);
    s.sendAudio(pcm(3200));
    commit(conns[0]!, [{ text: "a" }]);
    send(conns[0]!, { message_type: "transcriber_error", error: "late" });
    conns[0]!.ws.close(1011);
    await until(() => conns.length === 2 && conns[0]!.closed !== undefined);
    await sleep(50);
    expect(errors).toEqual([]);
    await s.close();
  });

  test.each([
    ["refused with HTTP 503", [{ status: 503 }] as Plan[], (_c?: Conn) => {}, "stt http 503"],
    ["answered with auth_error", ["silent"] as Plan[], (c?: Conn) => { send(c!, { message_type: "auth_error", error: "bad" }); c!.ws.close(1000); }, "stt error auth_error"],
    ["never started", ["silent"] as Plan[], (_c?: Conn) => {}, "stt connect timeout"],
  ])("a rotation whose new connection is %s fails the stream once", async (_name, next, act, message) => {
    plans = ["start", ...next];
    const s = await open(); const { errors, tokens } = collect(s);
    s.sendAudio(pcm(3200));
    commit(conns[0]!, [{ text: "a" }]);
    await until(() => upgrades === 2);
    act(conns[1]);
    await until(() => errors.length === 1);
    await sleep(50);
    expect(errors).toHaveLength(1);
    expect(errors[0]!.message).toBe(message);
    expect(leaks(errors[0])).toBe(false);
    // The commit before the failure was delivered; nothing after it.
    expect(tokens).toEqual([[{ text: "a", isFinal: true, language: "tr" }, END]]);
    await s.close();
  });
});

describe("the send buffer", () => {
  // A vendor connection that stalls without closing is hard to force on loopback, so the socket's
  // bufferedAmount is stubbed: what is under test is the adapter's check before each audio send.
  test("audio about to be sent while more than 1 048 576 bytes wait fails the stream once with send_buffer", async () => {
    const s = await open(); const { errors } = collect(s);
    const waiting = vi.spyOn(WebSocket.prototype, "bufferedAmount", "get").mockReturnValue(1_048_576);
    try {
      s.sendAudio(pcm(640)); // at the bound: still sent
      await until(() => audioOf(conns[0]!).length === 640);
      expect(errors).toEqual([]);
      waiting.mockReturnValue(1_048_577);
      s.sendAudio(pcm(640));
      s.sendAudio(pcm(640));
      s.keepAlive();
    } finally {
      waiting.mockRestore();
    }
    expect(errors).toHaveLength(1);
    expect(errors[0]).toBeInstanceOf(SttError);
    expect(errors[0]!.message).toBe("stt send buffer full");
    expect((errors[0] as SttError).code).toBe("send_buffer");
    await until(() => conns[0]!.closed !== undefined);
    expect(audioOf(conns[0]!)).toHaveLength(640);
    await sleep(30);
    expect(errors).toHaveLength(1);
    await s.close();
  });
});

describe("a failure before the listener is registered (R96)", () => {
  const QUOTA = { message_type: "quota_exceeded", error: "Quota exceeded" };

  test("session_started and an error in one read: the error is kept and delivered once, on a microtask after onError", async () => {
    plans = [{ then: QUOTA }];
    const s = await elevenLabsSttFactory(cfg, OPTS)({ languages: ["ar", "tr"] });
    const errors: Error[] = [];
    s.onTokens(() => {});
    s.onError(e => errors.push(e));
    expect(errors).toEqual([]); // not from inside the onError call
    await Promise.resolve();
    expect(errors).toHaveLength(1);
    expect(errors[0]).toBeInstanceOf(SttError);
    expect(errors[0]!.message).toBe("stt error quota_exceeded");
    expect((errors[0] as SttError).code).toBe("quota_exceeded");
    s.onError(e => errors.push(e)); // a second registration does not deliver it again
    await sleep(50);
    expect(errors).toHaveLength(1);
    await until(() => conns[0]?.closed !== undefined);
    await s.close();
  });

  test("close() between onError and the microtask cancels the delivery", async () => {
    plans = [{ then: QUOTA }];
    const s = await elevenLabsSttFactory(cfg, OPTS)({ languages: ["ar", "tr"] });
    const errors: Error[] = [];
    s.onError(e => errors.push(e));
    const closing = s.close();
    await sleep(50);
    expect(errors).toEqual([]);
    await closing;
  });

  test("close() before onError: nothing is delivered", async () => {
    plans = [{ then: QUOTA }];
    const s = await elevenLabsSttFactory(cfg, OPTS)({ languages: ["ar", "tr"] });
    await s.close();
    const errors: Error[] = [];
    s.onError(e => errors.push(e));
    await sleep(50);
    expect(errors).toEqual([]);
  });

  test("through the real Recogniser: one drop, and the next audio opens a new connection", async () => {
    plans = [{ then: QUOTA }, "start"];
    const drops: unknown[] = []; const faults: unknown[] = []; const tokens: SttToken[][] = [];
    const rec = new Recogniser({
      factory: elevenLabsSttFactory(cfg, OPTS), now: Date.now, keepaliveMs: 10_000, maxBufferBytes: 96_000,
      onTokens: t => tokens.push(t), onDrop: e => drops.push(e), fault: e => faults.push(e),
      track: () => {}, keepBufferOnFailure: () => true, closeFailed: e => faults.push(e),
    }, ["ar", "tr"]);
    rec.audio(pcm(640));
    await until(() => drops.length === 1);
    expect((drops[0] as SttError).message).toBe("stt error quota_exceeded");
    await sleep(30);
    expect(drops).toHaveLength(1);
    rec.audio(pcm(640, 7));
    await until(() => conns.length === 2 && audioOf(conns[1]!).length === 640);
    expect(audioOf(conns[1]!)).toEqual(pcm(640, 7));
    expect(drops).toHaveLength(1);
    expect(faults).toEqual([]);
    expect(tokens).toEqual([]);
    await rec.close();
  });
});

describe("close", () => {
  test("closes the retiring and the current link with 1000, is idempotent, never rejects, and no callback fires after it", async () => {
    const s = await open(); const { errors, tokens } = collect(s);
    s.sendAudio(pcm(3200));
    s.finalize();
    await until(() => conns.length === 2);
    const p1 = s.close(); const p2 = s.close();
    expect(p2).toBe(p1);
    for (const c of conns) { partial(c, "x"); commit(c, [{ text: "y" }]); send(c, { message_type: "quota_exceeded", error: "e" }); }
    await expect(p1).resolves.toBeUndefined();
    await until(() => conns.every(c => c.closed !== undefined));
    expect(conns.map(c => c.closed)).toEqual([1000, 1000]);
    await sleep(OPTS.finalizeTimeoutMs + 50);
    expect(errors).toEqual([]);
    expect(tokens).toEqual([]);
    s.sendAudio(pcm(10)); s.finalize(); s.keepAlive();
    await expect(s.close()).resolves.toBeUndefined();
  });

  test("close() from inside onTokens on a non-empty commit opens no new link, and resolves", async () => {
    const s = await open(); const { errors } = collect(s);
    let closing: Promise<void> | undefined;
    const got: SttToken[][] = [];
    // The session can end itself while handling a commit's tokens (R42), closing the stream there.
    s.onTokens(t => { got.push(t); closing ??= s.close(); });
    s.sendAudio(pcm(32000));
    await until(() => audioOf(conns[0]!).length === 32000);
    commit(conns[0]!, [{ text: "son", end: 0.5 }]);
    await until(() => closing !== undefined);
    await expect(closing).resolves.toBeUndefined();
    await sleep(100);
    expect(upgrades).toBe(1);
    expect(conns).toHaveLength(1);
    expect(got).toHaveLength(1);
    expect(errors).toEqual([]);
  });

  test("closes a link that is being opened", async () => {
    plans = ["start", "silent"];
    const s = await open(); const { errors } = collect(s);
    s.sendAudio(pcm(3200));
    s.finalize();
    await until(() => conns.length === 2);
    await s.close();
    await until(() => conns.every(c => c.closed !== undefined));
    expect(conns.map(c => c.closed)).toEqual([1000, 1000]);
    await sleep(50);
    expect(errors).toEqual([]);
  });

  test("closes a link whose upgrade is still pending, and a rotated link still closing", async () => {
    let gone = 0;
    const tcp = net.createServer(sock => { hung.push(sock); sock.resume(); sock.on("close", () => { gone++; }); });
    await new Promise<void>(r => tcp.listen(0, "127.0.0.1", r));
    plans = ["start"];
    const s = await open(); const { errors } = collect(s);
    // Point later links at a server that never answers the upgrade.
    (cfg as { elevenLabsBaseUrl: string }).elevenLabsBaseUrl = `http://127.0.0.1:${(tcp.address() as AddressInfo).port}`;
    s.sendAudio(pcm(3200));
    commit(conns[0]!, [{ text: "a" }]);
    await until(() => hung.length === 1);
    const t0 = Date.now();
    await s.close();
    expect(Date.now() - t0).toBeLessThan(1000);
    await until(() => gone === 1 && conns[0]!.closed !== undefined);
    expect(errors).toEqual([]);
    for (const h of hung.splice(0)) h.destroy();
    await new Promise<void>(r => tcp.close(() => r()));
  });

  test("resolves within closeTimeoutMs when a socket never answers the close, then terminates it", async () => {
    const s = await open(); const { errors } = collect(s);
    const raw = (conns[0]!.ws as unknown as { _socket: net.Socket })._socket;
    raw.pause(); // the server never reads the close frame, so never answers it
    const t0 = Date.now();
    await s.close();
    expect(Date.now() - t0).toBeGreaterThanOrEqual(OPTS.closeTimeoutMs - 20);
    expect(Date.now() - t0).toBeLessThan(1500);
    raw.resume();
    // The server then reads the queued close frame, so it cannot tell the terminate apart; it is gone.
    await until(() => conns[0]!.closed !== undefined);
    expect(errors).toEqual([]);
  });
});

describe("a Session through the adapter (M12)", () => {
  const HELLO: Extract<ClientMsg, { type: "hello" }> = { type: "hello", v: 1, mine: "ar", guest: "tr", mode: "auto", speak: true, voice: "calm", rate: 1 };

  const FIRST = "Merhaba, ben ev sahibiyim.";
  const SECOND = "Yarın sabah daireye bakmaya gelirim.";
  const THIRD = "Saat onda kapıda olurum.";
  const FOURTH = "Anahtarı yanımda getiririm.";
  const NEW = "Kirayı da konuşuruz.";

  /** A Session on elevenLabsSttFactory against the local vendor server, with the fake translator and speech. */
  function sessionRig(now: () => number = Date.now, opts: Parameters<typeof elevenLabsSttFactory>[1] = OPTS, earlySentences: "on" | "off" = "off") {
    const out: ServerMsg[] = [];
    const logs: string[] = [];
    const lines: { event: string; fields: Record<string, string | number | boolean> }[] = [];
    const requests: string[] = [];
    const tts = new ScriptedTts();
    const scripted = new ScriptedTranslator({
      "merhaba dünya": ["مرحبا ", "بالعالم."],
      [FIRST]: ["مرحبا، أنا صاحب البيت."],
      "Yarın sabah gelirim.": ["سآتي غدا صباحا."],
      [SECOND]: ["سآتي غدا صباحا لرؤية الشقة."],
      [THIRD]: ["سأكون عند الباب في العاشرة."],
      [FOURTH]: ["سأحضر المفتاح معي."],
      [NEW]: ["ونتحدث عن الإيجار أيضا."],
      "تمام يا صديقي.": ["Tamam dostum."],
    });
    const translator: Translator = { translate(req, signal) { requests.push(req.source); return scripted.translate(req, signal); } };
    const session = new Session({
      stt: elevenLabsSttFactory(cfg, opts),
      translator,
      alternatives: new ScriptedAlternatives({}),
      tts, config: { ...cfg, earlySentences }, now, sessionId: "s-eleven",
      send: msg => out.push(msg), sendAudio: () => {}, log: (event, fields) => { logs.push(event); lines.push({ event, fields }); },
    });
    const of = (type: ServerMsg["type"]) => out.filter(m => m.type === type);
    const logged = (event: string) => lines.filter(l => l.event === event).map(l => l.fields);
    return { session, out, logs, logged, requests, tts, of };
  }

  test("automatic: partials, then the vendor's commit gives final then translated", async () => {
    const { session, logs, tts, of } = sessionRig();
    await session.handle(HELLO);
    session.audio(pcm(1280));
    await until(() => conns.length === 1 && audioOf(conns[0]!).length === 1280);
    partial(conns[0]!, "merhaba");
    partial(conns[0]!, "merhaba dünya");
    await until(() => of("partial").length === 2);
    expect(of("partial")).toEqual([
      { type: "partial", id: "u1", who: "guest", lang: "tr", text: "merhaba" },
      { type: "partial", id: "u1", who: "guest", lang: "tr", text: "merhaba dünya" },
    ]);
    commit(conns[0]!, [{ text: "merhaba", start: 0, end: 0.02 }, { text: "dünya", start: 0.02, end: 0.04 }]);
    await until(() => of("translated").length === 1);
    expect(of("final")).toEqual([{ type: "final", id: "u1", who: "guest", lang: "tr", text: "merhaba dünya", flags: [] }]);
    expect(of("translated")).toEqual([{ type: "translated", id: "u1", lang: "ar", text: "مرحبا بالعالم.", flags: [] }]);
    await until(() => tts.requests.length > 0);
    await until(() => conns.length === 2); // the commit rotated to a new link
    await session.close();
    expect(logs).not.toContain("stt_drop");
  });

  test("push-to-talk: press, audio, release sends the padded finalize; the commit gives final then translated", async () => {
    const { session, logs, of } = sessionRig();
    await session.handle({ ...HELLO, mode: "ptt" });
    await session.handle({ type: "ptt", who: "guest", down: true });
    session.audio(pcm(1280));
    await until(() => conns.length === 1 && audioOf(conns[0]!).length === 1280);
    await session.handle({ type: "ptt", who: "guest", down: false });
    await until(() => chunks(conns[0]!).some(m => m["commit"] === true));
    const last = chunks(conns[0]!).at(-1)!;
    expect(last["commit"]).toBe(true);
    expect(Buffer.from(String(last["audio_base_64"]), "base64")).toEqual(Buffer.alloc(12_800));
    commit(conns[0]!, [{ text: "merhaba", start: 0, end: 0.02 }, { text: "dünya", start: 0.02, end: 0.04 }]);
    await until(() => of("translated").length === 1);
    expect(of("final")).toEqual([{ type: "final", id: "u1", who: "guest", lang: "tr", text: "merhaba dünya", flags: [] }]);
    expect(of("translated")).toEqual([{ type: "translated", id: "u1", lang: "ar", text: "مرحبا بالعالم.", flags: [] }]);
    await until(() => conns[0]!.closed === 1000); // the retiring link is closed after its commit
    await session.close();
    expect(logs).not.toContain("stt_drop");
  });

  test("automatic: a sentence goes out from the partials, and the commit completes it without repeating it", async () => {
    const clock = { t: 1_000_000 };
    const { session, logs, of } = sessionRig(() => clock.t, OPTS, "on");
    await session.handle(HELLO);
    session.audio(pcm(1280));
    await until(() => conns.length === 1 && audioOf(conns[0]!).length === 1280);
    partial(conns[0]!, "Merhaba, ben ev sahibiyim.");
    await until(() => of("partial").length === 1);
    clock.t += 1000;
    partial(conns[0]!, "Merhaba, ben ev sahibiyim. Yarın sabah");
    await until(() => of("translated").length === 1); // no commit has been sent
    expect(of("final")).toMatchObject([{ id: "u1", who: "guest", text: "Merhaba, ben ev sahibiyim." }]);
    const words = "Merhaba, ben ev sahibiyim. Yarın sabah gelirim.".split(" ");
    commit(conns[0]!, words.map((text, i) => ({ text, start: i * 0.005, end: (i + 1) * 0.005 })));
    await until(() => of("translated").length === 2);
    expect(of("final").map(m => m.type === "final" && [m.id, m.text])).toEqual([
      ["u1", "Merhaba, ben ev sahibiyim."], ["u2", "Yarın sabah gelirim."]]);
    await session.close();
    expect(logs).not.toContain("stt_drop");
  });

  describe("early sentences and a second try together", () => {
    /** 1 s of silence, 4 s of speech, 1 s of silence. */
    const HEARD = Buffer.concat([zeros(32_000), speech(4000), zeros(32_000)]);
    const words = (text: string): W[] => text.split(" ").map(w => ({ text: w }));
    const finalsOf = (of: (type: ServerMsg["type"]) => ServerMsg[]) => of("final").map(m => m.type === "final" && [m.id, m.who, m.text]);

    /** The phone sends HEARD in its own frames; the vendor's first link has it all. */
    async function hears(session: Session): Promise<void> {
      session.audio(HEARD.subarray(0, 1280));
      await until(() => conns.length === 1 && audioOf(conns[0]!).length === 1280);
      for (let at = 1280; at < HEARD.length; at += 1280) session.audio(HEARD.subarray(at, at + 1280));
      await until(() => audioOf(conns[0]!).length === HEARD.length);
    }
    /** The first link is answered with an empty commit; gives the second try's link and the microphone's new one. */
    async function emptied(): Promise<{ retry: Conn; mic: Conn }> {
      emptyCommit(conns[0]!);
      await until(() => conns.length === 3 && conns.slice(1).some(c => audioOf(c).length > HEARD.length - 32_000));
      const retry = conns.slice(1).find(c => c.frames.length > 0)!;
      return { retry, mic: conns.slice(1).find(c => c !== retry)! };
    }

    test("a sentence goes out, the commit is empty, the second try's commit completes it, and the next speaker follows", async () => {
      const clock = { t: 1_000_000 };
      const { session, logs, logged, requests, of } = sessionRig(() => clock.t, OPTS, "on");
      await session.handle(HELLO);
      await hears(session);
      partial(conns[0]!, FIRST);
      await until(() => of("partial").length === 1);
      clock.t += 1000;
      partial(conns[0]!, `${FIRST} Yarın sabah`);
      await until(() => of("final").length === 1);
      clock.t += 500;
      partial(conns[0]!, `${FIRST} Yarın sabah gelirim.`);
      await until(() => of("partial").length === 3);
      const { retry, mic } = await emptied();
      // the next speaker is heard on the microphone's new link while the second try is out
      session.audio(pcm(1280));
      await until(() => audioOf(mic).length === 1280);
      partial(mic, "تمام يا");
      clock.t += 300;
      partial(retry, "Merhaba, ben");
      partial(retry, `${FIRST} Yarın sabah gelirim.`);
      await sleep(40);
      expect(of("final")).toHaveLength(1);
      expect(of("partial")).toHaveLength(3); // the second try's partials show nothing new, and the next speaker waits
      commit(retry, words(`${FIRST} Yarın sabah gelirim.`));
      await until(() => of("final").length === 2 && of("partial").length === 4);
      commit(mic, words("تمام يا صديقي."));
      await until(() => of("translated").length === 3);
      expect(finalsOf(of)).toEqual([["u1", "guest", FIRST], ["u2", "guest", "Yarın sabah gelirim."], ["u3", "me", "تمام يا صديقي."]]);
      expect(of("partial").at(-1)).toEqual({ type: "partial", id: "u3", who: "me", lang: "ar", text: "تمام يا" });
      expect(of("dropped")).toEqual([]);
      expect(of("error")).toEqual([]);
      expect(requests).toEqual([FIRST, "Yarın sabah gelirim.", "تمام يا صديقي."]);
      expect(logged("final")).toMatchObject([{ id: "u1", early: true }, { id: "u2", early: false }, { id: "u3", early: false }]);
      expect(logged("stt_second_try")).toMatchObject([{ result: "text" }]);
      expect(logged("early_reconciled")).toEqual([{ session: "s-eleven", sent: 4, removed: 4, whole: false, frozen: false }]);
      await session.close();
      expect(logs).not.toContain("stt_drop");
    });

    test("when the second try gets no answer, the rest that was shown is dropped as noise and nothing is said twice", async () => {
      const clock = { t: 1_000_000 };
      const { session, logs, logged, requests, of } = sessionRig(() => clock.t, { ...OPTS, secondTryTimeoutMs: 300 }, "on");
      await session.handle(HELLO);
      await hears(session);
      partial(conns[0]!, FIRST);
      await until(() => of("partial").length === 1);
      clock.t += 1000;
      partial(conns[0]!, `${FIRST} Yarın sabah`);
      await until(() => of("translated").length === 1);
      emptyCommit(conns[0]!);
      await until(() => of("dropped").length === 1);
      expect(of("dropped")).toEqual([{ type: "dropped", id: "u2", reason: "noise" }]);
      expect(finalsOf(of)).toEqual([["u1", "guest", FIRST]]);
      expect(requests).toEqual([FIRST]);
      expect(logged("stt_second_try")).toMatchObject([{ result: "timeout" }]);
      expect(logged("early_reconciled")).toEqual([{ session: "s-eleven", sent: 4, removed: 0, whole: true, frozen: false }]);
      await session.close();
      expect(logs).not.toContain("stt_drop");
    });

    test("after long speech the second try hears only its end: what went out early is not said again", async () => {
      const clock = { t: 1_000_000 };
      const { session, logs, logged, requests, of } = sessionRig(() => clock.t, OPTS, "on");
      await session.handle(HELLO);
      await hears(session);
      partial(conns[0]!, `${FIRST} Yarın sabah`);
      await until(() => of("partial").length === 1);
      const all = `${FIRST} ${SECOND} ${THIRD} ${FOURTH} Kirayı da`;
      for (const [n, text] of [`${FIRST} ${SECOND} Saat onda`, `${FIRST} ${SECOND} ${THIRD} Anahtarı yanımda`, all, all].entries()) {
        clock.t += 1000;
        partial(conns[0]!, text);
        await until(() => of("final").length === n + 1);
      }
      const early = [["u1", "guest", FIRST], ["u2", "guest", SECOND], ["u3", "guest", THIRD], ["u4", "guest", FOURTH]];
      expect(finalsOf(of)).toEqual(early);
      const { retry } = await emptied();
      // the new link heard the last seconds only: its text begins in the middle of the third sentence,
      // so less than half of what went out is in it
      partial(retry, "Kapıda olurum. Anahtarı yanımda getiririm. Kirayı");
      commit(retry, words(`Kapıda olurum. ${FOURTH} ${NEW}`));
      await until(() => of("translated").length === 5);
      expect(finalsOf(of)).toEqual([...early, ["u5", "guest", NEW]]);
      for (const sentence of [FIRST, SECOND, THIRD, FOURTH, NEW, "olurum."]) {
        expect(of("final").filter(m => m.type === "final" && m.text.includes(sentence)), sentence).toHaveLength(1);
      }
      expect(of("dropped")).toEqual([]);
      expect(requests).toEqual([FIRST, SECOND, THIRD, FOURTH, NEW]);
      expect(logged("stt_second_try")).toMatchObject([{ result: "text" }]);
      expect(logged("early_reconciled")).toEqual([{ session: "s-eleven", sent: 16, removed: 5, whole: false, frozen: true }]);
      await session.close();
      expect(logs).not.toContain("stt_drop");
    });
  });
});
