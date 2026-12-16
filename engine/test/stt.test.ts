import http from "node:http";
import net from "node:net";
import type { AddressInfo } from "node:net";
import { WebSocketServer, WebSocket } from "ws";
import { loadConfig, type Config } from "../src/config.js";
import { sonioxFactory } from "../src/stt/soniox.js";
import { ScriptedStt, scriptedFactory } from "../src/stt/fake.js";
import { SttError, type SttStream, type SttToken } from "../src/stt/types.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

const KEY = "key-soniox-secret";
const ENV = { SONIOX_API_KEY: KEY, GEMINI_API_KEY: "b", ELEVENLABS_API_KEY: "c", APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" };

let http_: http.Server;
let wss: WebSocketServer;
let cfg: Config;
let conn: WebSocket | undefined;
let headers: http.IncomingHttpHeaders;
let frames: { data: Buffer; binary: boolean }[];
let rejectStatus: number | undefined;
let connected: Promise<void>;
let onConnected: () => void;
/** Runs on the server as soon as a connection is made, before the test sees it. */
let greet: ((ws: WebSocket) => void) | undefined;
const hung: net.Socket[] = [];

const text = () => frames.filter(f => !f.binary).map(f => f.data.toString("utf8"));
const binaryBytes = () => frames.filter(f => f.binary).reduce((n, f) => n + f.data.length, 0);
const until = async (cond: () => boolean, ms = 2000) => {
  const t0 = Date.now();
  while (!cond()) { if (Date.now() - t0 > ms) throw new Error("timeout waiting"); await new Promise(r => setTimeout(r, 5)); }
};

beforeEach(async () => {
  frames = []; conn = undefined; rejectStatus = undefined; headers = {}; greet = undefined;
  connected = new Promise(r => { onConnected = r; });
  wss = new WebSocketServer({ noServer: true });
  wss.on("connection", ws => {
    conn = ws;
    ws.on("message", (data, binary) => { frames.push({ data: data as Buffer, binary }); });
    greet?.(ws);
    onConnected();
  });
  http_ = http.createServer();
  http_.on("upgrade", (req, socket, head) => {
    headers = req.headers;
    if (rejectStatus !== undefined) {
      socket.end(`HTTP/1.1 ${rejectStatus} Nope\r\nContent-Length: 0\r\nConnection: close\r\n\r\n`);
      return;
    }
    wss.handleUpgrade(req, socket, head, ws => wss.emit("connection", ws, req));
  });
  await new Promise<void>(r => http_.listen(0, "127.0.0.1", r));
  const port = (http_.address() as AddressInfo).port;
  cfg = loadConfig({ ...ENV, SONIOX_URL: `ws://127.0.0.1:${port}/transcribe-websocket` });
});

afterEach(async () => {
  for (const c of wss.clients) c.terminate();
  for (const s of hung.splice(0)) s.destroy();
  await new Promise<void>(r => wss.close(() => r()));
  await new Promise<void>(r => { http_.close(() => r()); http_.closeAllConnections(); });
});

async function open(opts?: { connectTimeoutMs?: number; closeTimeoutMs?: number }): Promise<SttStream> {
  const s = await sonioxFactory(cfg, opts)({ languages: ["ar", "tr"] });
  await connected;
  return s;
}
function collect(s: SttStream) {
  const tokens: SttToken[][] = []; const errors: Error[] = [];
  s.onTokens(t => tokens.push(t)); s.onError(e => errors.push(e));
  return { tokens, errors };
}

test("opens with bearer auth and sends the config frame first", async () => {
  await open();
  await until(() => frames.length > 0);
  expect(headers.authorization).toBe(`Bearer ${KEY}`);
  expect(JSON.parse(text()[0]!)).toEqual({ model: "stt-rt-v5", audio_format: "pcm_s16le", sample_rate: 16000, num_channels: 1,
    language_hints: ["ar", "tr"], enable_language_identification: true, enable_endpoint_detection: true });
  expect(text()[0]).not.toContain(KEY);
});

test("maps vendor tokens", async () => {
  const s = await open(); const { tokens } = collect(s);
  conn!.send(JSON.stringify({ tokens: [{ text: "مرحبا", is_final: true, language: "ar", confidence: 0.91 }, { text: "<end>", is_final: true }] }));
  await until(() => tokens.length === 1);
  expect(tokens[0]).toEqual([{ text: "مرحبا", isFinal: true, language: "ar", confidence: 0.91 }, { text: "", isFinal: true, endpoint: true }]);
});

test("maps <fin>, omits absent optional keys, delivers empty token arrays (R39), ignores frames without tokens", async () => {
  const s = await open(); const { tokens } = collect(s);
  conn!.send(JSON.stringify({ tokens: [] })); // the hypothesis was withdrawn: the listener must hear it
  conn!.send(JSON.stringify({ final_audio_proc_ms: 5 }));
  conn!.send(Buffer.from([1, 2, 3]));
  conn!.send(JSON.stringify({ tokens: [{ text: "a" }, { text: "<fin>", is_final: true }] }));
  await until(() => tokens.length === 2);
  expect(tokens[0]).toEqual([]);
  expect(tokens[1]).toEqual([{ text: "a", isFinal: false }, { text: "", isFinal: true, endpoint: true }]);
  expect(Object.keys(tokens[1]![0]!)).toEqual(["text", "isFinal"]);
  expect(tokens).toHaveLength(2);
});

test("audio is forwarded as binary; finalize, keepAlive and close send the control frames", async () => {
  const s = await open();
  s.sendAudio(Buffer.alloc(1280)); s.sendAudio(Buffer.alloc(0)); s.finalize(); s.keepAlive();
  const closing = s.close();
  await until(() => text().length === 4);
  conn!.send(JSON.stringify({ finished: true }));
  await closing;
  expect(binaryBytes()).toBe(1280);
  expect(text().slice(1)).toEqual(['{"type":"finalize"}', '{"type":"keepalive"}', ""]);
});

test("a vendor error frame surfaces through onError once", async () => {
  const s = await open(); const { errors, tokens } = collect(s);
  conn!.send(JSON.stringify({ error_code: 503, error_message: "private words" }));
  await until(() => errors.length === 1);
  conn!.send(JSON.stringify({ error_code: 504, error_message: "again" }));
  conn!.send(JSON.stringify({ tokens: [{ text: "x" }] }));
  await new Promise(r => setTimeout(r, 100));
  expect(errors).toHaveLength(1);
  expect(tokens).toHaveLength(0);
  const e = errors[0] as SttError;
  expect(e).toBeInstanceOf(SttError);
  expect(e.message).toBe("stt error 503");
  expect(e.code).toBe("503");
  expect(e.detail).toBe("private words");
  expect(e.message).not.toContain("private");
  s.sendAudio(Buffer.alloc(10)); s.finalize(); s.keepAlive();
  await expect(s.close()).resolves.toBeUndefined();
});

test("an unexpected close surfaces through onError once", async () => {
  const s = await open(); const { errors } = collect(s);
  conn!.close(1000);
  await until(() => errors.length === 1);
  await new Promise(r => setTimeout(r, 50));
  expect(errors).toHaveLength(1);
  expect(errors[0]).toBeInstanceOf(SttError);
  expect(errors[0]!.message).toBe("stt closed 1000");
  expect((errors[0] as SttError).code).toBe("closed");
  expect((errors[0] as SttError).closeCode).toBe(1000); // the vendor's close code, for the log (M8)
});

test("a dropped connection (1006) surfaces as closed", async () => {
  const s = await open(); const { errors } = collect(s);
  conn!.terminate();
  await until(() => errors.length === 1);
  expect(errors[0]!.message).toBe("stt closed 1006");
  expect((errors[0] as SttError).closeCode).toBe(1006);
});

test("a non-JSON text frame raises bad_frame", async () => {
  const s = await open(); const { errors } = collect(s);
  conn!.send("not json {");
  await until(() => errors.length === 1);
  expect(errors[0]).toBeInstanceOf(SttError);
  expect(errors[0]!.message).toBe("stt bad frame");
  expect((errors[0] as SttError).code).toBe("bad_frame");
});

test("a 401 handshake rejects with status and never leaks the key", async () => {
  rejectStatus = 401;
  const err = await sonioxFactory(cfg)({ languages: ["ar", "tr"] }).catch(e => e);
  expect(err).toBeInstanceOf(SttError);
  expect(err.message).toBe("stt http 401");
  expect(err.status).toBe(401);
  expect(String(err.message) + String(err.detail ?? "")).not.toContain(KEY);
});

test("a refused connection rejects with stt connect failed and a cause", async () => {
  const dead = http.createServer(); await new Promise<void>(r => dead.listen(0, "127.0.0.1", r));
  const port = (dead.address() as AddressInfo).port; await new Promise<void>(r => dead.close(() => r()));
  const c = loadConfig({ ...ENV, SONIOX_URL: `ws://127.0.0.1:${port}/x` });
  const err = await sonioxFactory(c)({ languages: ["ar", "tr"] }).catch(e => e);
  expect(err).toBeInstanceOf(SttError);
  expect(err.message).toBe("stt connect failed");
  expect(err.cause).toBeDefined();
});

test("connect times out when the server never answers the upgrade", async () => {
  const tcp = net.createServer(sock => { hung.push(sock); });
  await new Promise<void>(r => tcp.listen(0, "127.0.0.1", r));
  const port = (tcp.address() as AddressInfo).port;
  const c = loadConfig({ ...ENV, SONIOX_URL: `ws://127.0.0.1:${port}/x` });
  const t0 = Date.now();
  const err = await sonioxFactory(c, { connectTimeoutMs: 80 })({ languages: ["ar", "tr"] }).catch(e => e);
  expect(err).toBeInstanceOf(SttError);
  expect(err.message).toBe("stt connect timeout");
  expect(Date.now() - t0).toBeLessThan(1500);
  for (const s of hung) s.destroy();
  await new Promise<void>(r => tcp.close(() => r()));
});

test("close resolves when the server sends finished, and a later socket close is not an error", async () => {
  const s = await open(); const { errors } = collect(s);
  const p1 = s.close(); const p2 = s.close();
  expect(p2).toBe(p1);
  await until(() => text().includes(""));
  conn!.send(JSON.stringify({ finished: true }));
  await p1;
  conn!.close(1000);
  await new Promise(r => setTimeout(r, 100));
  expect(errors).toHaveLength(0);
});

test("close resolves within closeTimeoutMs when the server never answers", async () => {
  const s = await open({ closeTimeoutMs: 100 }); const { errors } = collect(s);
  const t0 = Date.now();
  await s.close();
  expect(Date.now() - t0).toBeLessThan(1500);
  await new Promise(r => setTimeout(r, 50));
  expect(errors).toHaveLength(0);
});

test("a server close after close() is not an error and sends after close are no-ops", async () => {
  const s = await open(); const { errors } = collect(s);
  const closing = s.close();
  await until(() => text().includes(""));
  const before = frames.length;
  s.sendAudio(Buffer.alloc(64)); s.finalize(); s.keepAlive();
  conn!.close(1000);
  await closing;
  await new Promise(r => setTimeout(r, 50));
  expect(frames.length).toBe(before);
  expect(errors).toHaveLength(0);
});

// A vendor connection that stalls without closing is hard to force on loopback, so the socket's
// bufferedAmount is stubbed: what is under test is the adapter's check before each audio send.
test("audio about to be sent while more than 1 048 576 bytes wait fails the stream once with send_buffer", async () => {
  const s = await open(); const { errors } = collect(s);
  const waiting = vi.spyOn(WebSocket.prototype, "bufferedAmount", "get").mockReturnValue(1_048_576);
  try {
    s.sendAudio(Buffer.alloc(640)); // at the bound: still sent
    await until(() => binaryBytes() === 640);
    expect(errors).toEqual([]);
    waiting.mockReturnValue(1_048_577);
    s.sendAudio(Buffer.alloc(640));
    s.sendAudio(Buffer.alloc(640));
  } finally {
    waiting.mockRestore();
  }
  expect(errors).toHaveLength(1);
  expect(errors[0]).toBeInstanceOf(SttError);
  expect(errors[0]!.message).toBe("stt send buffer full");
  expect((errors[0] as SttError).code).toBe("send_buffer");
  await until(() => conn!.readyState === conn!.CLOSED);
  expect(binaryBytes()).toBe(640);
  await s.close();
});

describe("a failure before the listener is registered (R96)", () => {
  const failAtOnce = (ws: WebSocket) => ws.send(JSON.stringify({ error_code: 402, error_message: "private words" }));

  test("is kept and delivered once, on a microtask after onError", async () => {
    greet = failAtOnce;
    const s = await open();
    await until(() => conn!.readyState === conn!.CLOSED); // the stream has failed, with no listener yet
    const errors: Error[] = [];
    s.onError(e => errors.push(e));
    expect(errors).toEqual([]); // not from inside the onError call
    await Promise.resolve();
    expect(errors).toHaveLength(1);
    expect(errors[0]).toBeInstanceOf(SttError);
    expect(errors[0]!.message).toBe("stt error 402");
    s.onError(e => errors.push(e));
    await new Promise(r => setTimeout(r, 30));
    expect(errors).toHaveLength(1);
    await s.close();
  });

  test("close() between onError and the microtask cancels the delivery", async () => {
    greet = failAtOnce;
    const s = await open();
    await until(() => conn!.readyState === conn!.CLOSED);
    const errors: Error[] = [];
    s.onError(e => errors.push(e));
    const closing = s.close();
    await new Promise(r => setTimeout(r, 30));
    expect(errors).toEqual([]);
    await closing;
  });
});

test("ScriptedStt records calls and emits tokens", async () => {
  const s = new ScriptedStt(["ar", "tr"]);
  const got: SttToken[][] = []; const errs: Error[] = [];
  s.onTokens(t => got.push(t)); s.onError(e => errs.push(e));
  s.sendAudio(Buffer.alloc(10)); s.sendAudio(Buffer.alloc(6)); s.finalize(); s.keepAlive(); s.keepAlive();
  s.emit([{ text: "a", isFinal: true }]);
  s.fail(new Error("x")); s.fail(new Error("y"));
  expect([s.audioBytes, s.finalized, s.keepAlives, got.length, errs.length]).toEqual([16, 1, 2, 1, 1]);
  expect(s.languages).toEqual(["ar", "tr"]);
  expect(s.closed).toBe(false);
  await s.close();
  s.emit([{ text: "b", isFinal: true }]);
  expect(s.closed).toBe(true);
  expect(got).toHaveLength(1);
});

test("R96: ScriptedStt keeps a failure that comes before onError and delivers it once, on a microtask, never after close()", async () => {
  const s = new ScriptedStt(["ar", "tr"]);
  const errs: Error[] = [];
  s.fail(new Error("x"));
  s.onError(e => errs.push(e));
  expect(errs).toEqual([]);
  await Promise.resolve();
  expect(errs.map(e => e.message)).toEqual(["x"]);
  s.onError(e => errs.push(e));
  await Promise.resolve();
  expect(errs).toHaveLength(1);

  const closed = new ScriptedStt(["ar", "tr"]);
  closed.fail(new Error("y"));
  closed.onError(e => errs.push(e));
  void closed.close();
  await Promise.resolve();
  expect(errs).toHaveLength(1);
});

test("scriptedFactory fails the first failConnect calls then yields streams", async () => {
  const { factory, streams } = scriptedFactory({ failConnect: 2 });
  await expect(factory({ languages: ["ar", "tr"] })).rejects.toThrow("stt connect failed");
  await expect(factory({ languages: ["ar", "tr"] })).rejects.toBeInstanceOf(SttError);
  expect(streams).toHaveLength(0);
  const s = await factory({ languages: ["tr", "ar"] });
  expect(streams).toEqual([s]);
  expect((s as ScriptedStt).languages).toEqual(["tr", "ar"]);
});
