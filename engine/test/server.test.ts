import { once } from "node:events";
import { readFileSync } from "node:fs";
import { connect as tcp } from "node:net";
import WebSocket from "ws";
import { afterEach, describe, expect, test, vi, type MockInstance } from "vitest";
import { loadConfig, type Config } from "../src/config.js";
import type { ClientMsg } from "../src/protocol.js";
import { createServer } from "../src/server.js";
import { UsageLimiter } from "../src/session/limits.js";
import { Session } from "../src/session/session.js";
import { scriptedFactory } from "../src/stt/fake.js";
import { ScriptedAlternatives, ScriptedTranslator } from "../src/translate/fake.js";
import { ScriptedTts } from "../src/tts/fake.js";
import { END, finalTokens, frame, loadFixture, normalize, type Rec } from "./fixtures.js";

// ---------------------------------------------------------------------------------------------
// Rig: a real server on an ephemeral port, sessions built from the fakes, real `ws` clients.

/** R95 (R98): at least 6 characters; WRONG has the same length, so a refusal is not about length. */
const TOKEN = "app-token-for-tests-0123456789";
const WRONG = "app-token-for-tests-9876543210";
const INSTALL = "0b7c8a3e-5d2f-4c1a-9e6b-2f4d8c1a7e30";
const OTHER = "6f1e2d3c-4b5a-4987-a6b5-c4d3e2f1a0b9";
const THIRD = "1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d";
const HELLO: ClientMsg = { type: "hello", v: 1, mine: "ar", guest: "tr", mode: "auto", speak: true, voice: "calm", rate: 1 };
const auth = (install = INSTALL, token = TOKEN): Record<string, string> => ({ Authorization: `Bearer ${token}`, "X-Install-Id": install });

/** Dummy secrets: loadConfig insists on every one being set; nothing here talks to a vendor. */
function config(over: Record<string, string> = {}): Config {
  return loadConfig({
    SONIOX_API_KEY: "test", GEMINI_API_KEY: "test", ELEVENLABS_API_KEY: "test",
    APP_TOKEN: TOKEN, VOICE_CALM_ID: "calm", VOICE_CLEAR_ID: "clear", ...over,
  });
}

/** `now` is the clock of the server and of every session; without it the sessions read a fixed clock. */
interface RigOpts { config?: Config; limiter?: UsageLimiter; now?: () => number; pingIntervalMs?: number }

interface Rig {
  http: string;
  ws: string;
  cfg: Config;
  server: ReturnType<typeof createServer>;
  limiter: UsageLimiter;
  sessions: Session[];
  /** One spy on `close` per session, in creation order. */
  closes: MockInstance[];
  stt: ReturnType<typeof scriptedFactory>;
  translations: Record<string, (string | Error)[] | Error>;
  alternatives: Record<string, string[]>;
  tts: ScriptedTts;
  /** Messages and binary frames the sessions handed to the server. */
  sent: number;
  /** Client messages and audio frames the server handed to the sessions. */
  handled: number;
  /** What the server logged. */
  logs: { event: string; fields: Record<string, string | number | boolean> }[];
}

const rigs: Rig[] = [];
const clients: Client[] = [];

async function start(o: RigOpts = {}): Promise<Rig> {
  const cfg = o.config ?? config();
  const limiter = o.limiter ?? new UsageLimiter({ dailyMinutes: cfg.dailyMinutes, now: Date.now });
  const stt = scriptedFactory();
  const translations: Record<string, (string | Error)[] | Error> = {};
  const alternatives: Record<string, string[]> = {};
  const clock = { t: 1_000_000 };
  const rig = {
    cfg, limiter, stt, translations, alternatives, tts: new ScriptedTts(),
    sessions: [] as Session[], closes: [] as MockInstance[], sent: 0, handled: 0, logs: [],
  } as Partial<Rig> as Rig;
  rig.server = createServer({
    config: cfg,
    limiter,
    log: (event, fields) => { rig.logs.push({ event, fields }); },
    ...(o.now !== undefined ? { now: o.now } : {}),
    ...(o.pingIntervalMs !== undefined ? { pingIntervalMs: o.pingIntervalMs } : {}),
    makeSession: deps => {
      const s = new Session({
        stt: stt.factory, translator: new ScriptedTranslator(translations), alternatives: new ScriptedAlternatives(alternatives),
        tts: rig.tts, config: cfg, now: o.now ?? (() => clock.t), sessionId: "s-test", log: () => {},
        ...(deps.dailyRemainingS !== undefined ? { dailyRemainingS: deps.dailyRemainingS } : {}),
        send: msg => { rig.sent++; deps.send(msg); },
        sendAudio: pcm => { rig.sent++; deps.sendAudio(pcm); },
      });
      const handle = s.handle.bind(s);
      s.handle = async msg => { rig.handled++; return handle(msg); };
      const audio = s.audio.bind(s);
      s.audio = pcm => { rig.handled++; audio(pcm); };
      rig.closes.push(vi.spyOn(s, "close"));
      rig.sessions.push(s);
      return s;
    },
  });
  const port = await rig.server.listen(0);
  rig.http = `http://127.0.0.1:${port}`;
  rig.ws = `ws://127.0.0.1:${port}`;
  rigs.push(rig);
  return rig;
}

class Client {
  readonly ws: WebSocket;
  readonly msgs: Rec[] = [];
  received = 0;
  binaryBytes = 0;
  readonly closed: Promise<{ code: number; reason: string }>;
  /** 101 once open, or the HTTP status the upgrade was refused with. */
  readonly status: Promise<number>;

  constructor(url: string, headers: Record<string, string> = {}, opts: { autoPong?: boolean } = {}) {
    this.ws = new WebSocket(url, { headers, ...opts });
    this.ws.on("error", () => {});
    this.status = new Promise(resolve => {
      this.ws.once("open", () => resolve(101));
      this.ws.once("unexpected-response", (req, res) => { res.resume(); req.destroy(); resolve(res.statusCode ?? 0); });
    });
    this.closed = new Promise(resolve => this.ws.once("close", (code, reason) => resolve({ code, reason: reason.toString() })));
    this.ws.on("message", (data, isBinary) => {
      this.received++;
      const buf = Buffer.isBuffer(data) ? data : Buffer.concat(Array.isArray(data) ? data : [Buffer.from(data)]);
      if (isBinary) {
        this.binaryBytes += buf.length;
        this.msgs.push({ binary: true, bytes: buf.length });
      } else {
        this.msgs.push(JSON.parse(buf.toString("utf8")) as Rec);
      }
    });
    clients.push(this);
  }

  send(msg: ClientMsg | string): void { this.ws.send(typeof msg === "string" ? msg : JSON.stringify(msg)); }
  types(): (string | undefined)[] { return this.msgs.map(m => (m.binary ? "binary" : m.type)); }
  async next(type: string): Promise<Rec> {
    await waitFor(() => this.msgs.some(m => m.type === type), `a ${type} message`);
    return this.msgs.find(m => m.type === type)!;
  }
}

/** Opens a client with the app's headers and waits for the upgrade to complete. */
async function connect(rig: Rig, headers: Record<string, string> = auth(), opts: { autoPong?: boolean } = {}): Promise<Client> {
  const c = new Client(`${rig.ws}/v1/session`, headers, opts);
  expect(await c.status).toBe(101);
  return c;
}

async function greet(rig: Rig, headers?: Record<string, string>): Promise<Client> {
  const c = await connect(rig, headers);
  c.send(HELLO);
  await c.next("ready");
  return c;
}

const status = (rig: Rig, path: string, headers: Record<string, string> = {}): Promise<number> =>
  new Client(`${rig.ws}${path}`, headers).status;

/** R41: an upgrade that is accepted, answered with one error and closed; resolves with the close and what came before it. */
async function turnedAway(rig: Rig, path: string, headers: Record<string, string> = {}): Promise<{ code: number; reason: string; msgs: Rec[] }> {
  const c = new Client(`${rig.ws}${path}`, headers);
  expect(await c.status).toBe(101);
  const { code, reason } = await c.closed;
  return { code, reason, msgs: c.msgs };
}
const UNAUTHORIZED = { code: 4401, reason: "unauthorized", msgs: [{ type: "error", code: "unauthorized", message: "unauthorized", fatal: true }] };
const LIMIT = { code: 4429, reason: "limit reached", msgs: [{ type: "error", code: "limit_reached", message: "limit reached", fatal: true }] };

async function waitFor(cond: () => boolean, label: string, ms = 3000): Promise<void> {
  const end = Date.now() + ms;
  while (!cond()) {
    if (Date.now() > end) throw new Error(`timed out waiting for ${label}`);
    await new Promise(r => setTimeout(r, 2));
  }
}

afterEach(async () => {
  for (const c of clients.splice(0)) c.ws.terminate();
  for (const r of rigs.splice(0)) await r.server.close();
});

// ---------------------------------------------------------------------------------------------

describe("server", () => {
  test("healthz", async () => {
    const rig = await start();
    const http = rig.http;
    expect(await (await fetch(`${http}/healthz`)).json()).toEqual({ ok: true });
  });

  test("a request target that is not a valid URL gets 400 and does not bring the server down", async () => {
    const rig = await start();
    const port = Number(new URL(rig.http).port);
    const raw = async (request: string): Promise<string> => {
      const sock = tcp(port, "127.0.0.1");
      sock.on("error", () => {});
      await once(sock, "connect");
      sock.end(request);
      let data = "";
      sock.on("data", b => { data += String(b); });
      await once(sock, "close");
      return data.split("\r\n")[0] ?? "";
    };
    expect(await raw("GET http://[ HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")).toBe("HTTP/1.1 400 Bad Request");
    expect(await raw("GET http://[ HTTP/1.1\r\nHost: x\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n")).toBe("HTTP/1.1 400 Bad Request");
    expect(await (await fetch(`${rig.http}/healthz`)).json()).toEqual({ ok: true });
  });

  test("R41: without the app token the upgrade is accepted, then error unauthorized and close 4401; no session is made", async () => {
    const rig = await start();
    expect(await turnedAway(rig, "/v1/session", { "X-Install-Id": INSTALL })).toEqual(UNAUTHORIZED);
    expect(await turnedAway(rig, "/v1/session", auth(INSTALL, WRONG))).toEqual(UNAUTHORIZED);
    expect(await turnedAway(rig, "/v1/session", auth(INSTALL, `${TOKEN}x`))).toEqual(UNAUTHORIZED);
    expect(await turnedAway(rig, "/v1/session", { Authorization: TOKEN, "X-Install-Id": INSTALL })).toEqual(UNAUTHORIZED); // no Bearer
    expect(rig.sessions).toHaveLength(0);
    expect(rig.logs.filter(l => l.event === "refused")).toEqual(Array.from({ length: 4 }, () => ({ event: "refused", fields: { close: 4401, code: "unauthorized" } })));
  });

  test("an install id that is missing or malformed (400), another path (404) keep their HTTP status", async () => {
    const rig = await start();
    expect(await status(rig, "/v1/session", { Authorization: `Bearer ${TOKEN}` })).toBe(400);
    expect(await status(rig, "/v1/session", auth("not-a-uuid"))).toBe(400);
    expect(await status(rig, "/v1/session", auth("0b7c8a3e-5d2f-1c1a-9e6b-2f4d8c1a7e30"))).toBe(400); // version 1, not 4
    expect(await status(rig, "/v1/other", auth())).toBe(404);
    expect(await status(rig, "/", auth())).toBe(404);
    expect(await status(rig, "/v1/session", auth())).toBe(101);
  });

  test("rejections are checked in the order 404, 400, 4401, then the limiter; nothing reaches the limiter before the token passes", async () => {
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: Date.now });
    const tryOpen = vi.spyOn(limiter, "tryOpen");
    const rig = await start({ limiter });
    expect(await status(rig, "/elsewhere", { "X-Install-Id": "bad" })).toBe(404);
    expect(await status(rig, "/v1/session", { "X-Install-Id": "bad" })).toBe(400);
    expect(await turnedAway(rig, "/v1/session", { "X-Install-Id": INSTALL })).toEqual(UNAUTHORIZED);
    expect(tryOpen).not.toHaveBeenCalled();
    limiter.tryOpen(OTHER);
    limiter.close(OTHER, 7200); // OTHER has used up today
    tryOpen.mockClear();
    expect(await turnedAway(rig, "/v1/session", auth(OTHER, WRONG))).toEqual(UNAUTHORIZED);
    expect(tryOpen).not.toHaveBeenCalled();
    expect(await turnedAway(rig, "/v1/session", auth(OTHER))).toEqual(LIMIT);
    expect(tryOpen).toHaveBeenCalledTimes(1);
    limiter.tryOpen(INSTALL); // busy, which a replace never leaves (a safety net): plain HTTP 429
    expect(await status(rig, "/v1/session", auth())).toBe(429);
  });

  test("the ?token&install query works only when DEV_PAGE=1, and headers win over it", async () => {
    const query = `/v1/session?token=${TOKEN}&install=${INSTALL}`;
    const off = await start();
    expect(await status(off, query)).toBe(400); // the install id in the query is not read either
    expect(await turnedAway(off, `/v1/session?token=${TOKEN}`, { "X-Install-Id": INSTALL })).toEqual(UNAUTHORIZED);

    const on = await start({ config: config({ DEV_PAGE: "1" }) });
    const c = new Client(`${on.ws}${query}`);
    expect(await c.status).toBe(101);
    c.ws.terminate();
    await waitFor(() => on.closes.length === 1 && on.closes[0]!.mock.calls.length === 1, "first session closed");
    expect(await turnedAway(on, `/v1/session?token=${WRONG}&install=${INSTALL}`)).toEqual(UNAUTHORIZED);
    expect(await status(on, `/v1/session?token=${TOKEN}&install=nope`)).toBe(400);
    expect(await turnedAway(on, query, { Authorization: `Bearer ${WRONG}` })).toEqual(UNAUTHORIZED); // the header wins
    expect(await status(on, `/v1/session?token=${TOKEN}&install=nope`, { "X-Install-Id": OTHER })).toBe(101);
  });

  test("R33: a newer connection of the same install id replaces the old one: 4409, old session closed once, both accounted, never 429", async () => {
    const clock = { t: 5_000_000 };
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: () => clock.t });
    const tryOpen = vi.spyOn(limiter, "tryOpen");
    const release = vi.spyOn(limiter, "close");
    const rig = await start({ limiter, now: () => clock.t });
    const other = await greet(rig, auth(OTHER));
    const first = await greet(rig);
    clock.t += 4_200;

    // The same id in capitals is the same install: it replaces the first connection, no 429.
    const second = await connect(rig, auth(INSTALL.toUpperCase()));
    // Accounted at replace time, before the 101 went out, not when the old socket gets round to closing.
    expect(release.mock.calls).toEqual([[INSTALL, 5]]);
    expect(await first.closed).toEqual({ code: 4409, reason: "replaced" });
    expect(rig.closes[1]).toHaveBeenCalledTimes(1);

    // The old socket's own close path afterwards neither closes the session again nor accounts again.
    await waitFor(() => rig.logs.some(l => l.event === "close" && l.fields.code === 4409), "the old socket's close");
    expect(rig.closes[1]).toHaveBeenCalledTimes(1);
    expect(release.mock.calls).toEqual([[INSTALL, 5]]);

    // The second session works: one sentence heard, translated and spoken over the new socket.
    rig.translations["مرحبا يا صديقي"] = ["Merhaba ", "dostum."];
    second.send(HELLO);
    await second.next("ready");
    second.ws.send(frame());
    await waitFor(() => rig.stt.streams.length === 1, "the second session's recogniser to open");
    rig.stt.streams[0]!.emit([...finalTokens("مرحبا يا صديقي", "ar"), END]);
    expect(await second.next("translated")).toMatchObject({ id: "u1", text: "Merhaba dostum." });
    await second.next("audio.end");
    expect(second.binaryBytes).toBeGreaterThan(0);
    expect(second.msgs.some(m => m.type === "error")).toBe(false);

    clock.t += 1_500;
    second.ws.close();
    await second.closed;
    await waitFor(() => release.mock.calls.length === 2, "the second session to be accounted");
    expect(release.mock.calls).toEqual([[INSTALL, 5], [INSTALL, 2]]);
    expect(limiter.remainingSeconds(INSTALL)).toBe(7200 - 7);
    expect(rig.closes.map(c => c.mock.calls.length)).toEqual([0, 1, 1]); // the other install's session is untouched
    expect(other.ws.readyState).toBe(WebSocket.OPEN);
    expect(tryOpen.mock.results.map(r => r.value)).toEqual(["ok", "ok", "ok"]);
    expect(rig.logs.filter(l => l.event === "refused")).toEqual([]);
  });

  test("R54: past MAX_SESSIONS a new install gets HTTP 503 before the upgrade and the limiter is not asked; a replace frees its own slot first", async () => {
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: Date.now });
    const tryOpen = vi.spyOn(limiter, "tryOpen");
    const rig = await start({ config: config({ MAX_SESSIONS: "2" }), limiter });
    const first = await greet(rig);
    const other = await greet(rig, auth(OTHER));
    tryOpen.mockClear();

    expect(await status(rig, "/v1/session", auth(THIRD))).toBe(503);
    expect(tryOpen).not.toHaveBeenCalled();
    expect(rig.sessions).toHaveLength(2);
    expect(rig.logs.filter(l => l.event === "server_full")).toEqual([{ event: "server_full", fields: { sessions: 2 } }]);
    // The token is checked first: without it the answer is still 4401, not 503.
    expect(await turnedAway(rig, "/v1/session", auth(THIRD, WRONG))).toEqual(UNAUTHORIZED);

    // A reconnecting install is never refused because of itself.
    const again = await connect(rig);
    expect(await first.closed).toEqual({ code: 4409, reason: "replaced" });
    expect(tryOpen.mock.results.map(r => r.value)).toEqual(["ok"]);
    expect(await status(rig, "/v1/session", auth(THIRD))).toBe(503);
    expect(rig.logs.filter(l => l.event === "server_full")).toHaveLength(2);

    // A session that ends frees its slot.
    other.ws.close();
    await waitFor(() => rig.logs.some(l => l.event === "close" && l.fields.code === 1005), "the other socket's close");
    expect(await status(rig, "/v1/session", auth(THIRD))).toBe(101);
    expect(again.ws.readyState).toBe(WebSocket.OPEN);
  });

  test("R55: past IP_CONNECT_LIMIT per window, upgrades and /dev get plain 429 before anything else runs; /healthz is exempt", async () => {
    const clock = { t: 5_000_000 };
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: () => clock.t });
    const tryOpen = vi.spyOn(limiter, "tryOpen");
    const rig = await start({ config: config({ IP_CONNECT_LIMIT: "3", IP_CONNECT_WINDOW_S: "60", DEV_PAGE: "1" }), limiter, now: () => clock.t });
    expect(await status(rig, "/v1/session", auth())).toBe(101); // 1
    expect((await fetch(`${rig.http}/dev?token=${TOKEN}`)).status).toBe(200); // 2
    for (let i = 0; i < 5; i++) expect((await fetch(`${rig.http}/healthz`)).status).toBe(200); // not counted
    expect(await turnedAway(rig, "/v1/session", auth(OTHER, WRONG))).toEqual(UNAUTHORIZED); // 3
    tryOpen.mockClear();
    const sessions = rig.sessions.length;

    expect(await status(rig, "/v1/session", auth(OTHER))).toBe(429); // 4
    expect(await status(rig, "/v1/session", auth(OTHER, WRONG))).toBe(429); // 5: no token comparison, no handshake
    expect(await status(rig, "/elsewhere")).toBe(429); // 6: the very first check of an upgrade
    expect((await fetch(`${rig.http}/dev?token=${TOKEN}`)).status).toBe(429); // 7
    expect((await fetch(`${rig.http}/healthz`)).status).toBe(200);
    expect(tryOpen).not.toHaveBeenCalled();
    expect(rig.sessions).toHaveLength(sessions);
    expect(rig.logs.filter(l => l.event === "ip_limited")).toEqual([4, 5, 6, 7].map(count => ({ event: "ip_limited", fields: { count } })));
    expect(JSON.stringify(rig.logs)).not.toMatch(/127\.0\.0\.1|::/); // addresses are never logged

    clock.t += 60_000; // a new window
    expect(await status(rig, "/v1/session", auth(OTHER))).toBe(101);
  });

  test("R55: behind TRUSTED_PROXY_HOPS proxies the client is the n-th X-Forwarded-For entry from the right; the left-most is not trusted", async () => {
    const rig = await start({ config: config({ IP_CONNECT_LIMIT: "1", TRUSTED_PROXY_HOPS: "1", DEV_PAGE: "1" }) });
    const dev = async (forwardedFor: string): Promise<number> =>
      (await fetch(`${rig.http}/dev?token=${TOKEN}`, { headers: { "X-Forwarded-For": forwardedFor } })).status;
    expect(await dev("9.9.9.9, 1.1.1.1")).toBe(200);
    expect(await dev("9.9.9.9, 1.1.1.1")).toBe(429);
    expect(await dev("1.1.1.1, 2.2.2.2")).toBe(200); // another client behind the proxy
    expect(await dev("8.8.8.8, 2.2.2.2")).toBe(429); // a forged left-most entry changes nothing
    expect(await status(rig, "/v1/session", { ...auth(), "X-Forwarded-For": "::ffff:2.2.2.2" })).toBe(429); // the same client, IPv4-mapped
    expect(await status(rig, "/v1/session", { ...auth(), "X-Forwarded-For": "3.3.3.3" })).toBe(101);
  });

  test("R41: a client that used up its daily minutes is accepted, then error limit_reached and close 4429", async () => {
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: Date.now });
    limiter.tryOpen(INSTALL);
    limiter.close(INSTALL, 120 * 60);
    const rig = await start({ limiter });
    expect(await turnedAway(rig, "/v1/session", auth())).toEqual(LIMIT);
    expect(rig.sessions).toHaveLength(0);
    expect(limiter.tryOpen(INSTALL)).toBe("exhausted"); // nothing was opened for it
    expect(await status(rig, "/v1/session", auth(OTHER))).toBe(101);
  });

  test("a replace still ends in 4429 when the replaced session itself used up the day", async () => {
    // Server's choice (R33): the old connection is replaced and accounted first, then the limiter decides.
    const clock = { t: 5_000_000 };
    const limiter = new UsageLimiter({ dailyMinutes: 0.1, now: () => clock.t }); // 6 s a day
    const tryOpen = vi.spyOn(limiter, "tryOpen");
    const rig = await start({ limiter, now: () => clock.t });
    const first = await greet(rig);
    clock.t += 6_000;
    expect(await turnedAway(rig, "/v1/session", auth())).toEqual(LIMIT);
    expect(await first.closed).toEqual({ code: 4409, reason: "replaced" });
    expect(tryOpen.mock.results.map(r => r.value)).toEqual(["ok", "exhausted"]);
    expect(rig.logs.filter(l => l.event === "refused")).toEqual([{ event: "refused", fields: { close: 4429, code: "limit_reached" } }]);
  });

  test("the daily limit ends a session mid-way: error limit_reached, close 4429, session closed once", async () => {
    // One clock for the server, the limiter and the session: 60 s are left today, and the test moves
    // the clock past them; the session notices at its next once-a-second check.
    const clock = { t: Date.UTC(2026, 11, 15, 12) };
    const limiter = new UsageLimiter({ dailyMinutes: 1, now: () => clock.t });
    limiter.tryOpen(INSTALL);
    limiter.close(INSTALL, 0);
    const release = vi.spyOn(limiter, "close");
    const rig = await start({ limiter, now: () => clock.t });
    const c = await greet(rig);
    clock.t += 30_000;
    c.ws.send(frame()); // not idle
    await waitFor(() => rig.stt.streams.length === 1, "the recogniser to open");
    clock.t += 30_000;
    expect(await c.closed).toEqual({ code: 4429, reason: "limit reached" });
    expect(c.msgs.at(-1)).toEqual({ type: "error", code: "limit_reached", message: "limit reached", fatal: true });
    await waitFor(() => release.mock.calls.length === 1, "the limiter to be told");
    expect(rig.closes[0]).toHaveBeenCalledTimes(1);
    expect(release).toHaveBeenCalledWith(INSTALL, 60);
    expect(limiter.tryOpen(INSTALL)).toBe("exhausted");
  });

  test("M-f: the daily minutes are charged without the time spent paused", async () => {
    const clock = { t: Date.UTC(2026, 11, 15, 12) };
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: () => clock.t });
    const release = vi.spyOn(limiter, "close");
    const rig = await start({ limiter, now: () => clock.t });
    const c = await greet(rig);
    c.send({ type: "pause" });
    await waitFor(() => c.msgs.some(m => m.type === "state" && m.phase === "paused"), "state paused");
    clock.t += 60_000;
    c.send({ type: "resume" });
    await waitFor(() => c.msgs.filter(m => m.type === "state" && m.phase === "idle").length === 2, "state idle again");
    clock.t += 40_000;
    c.ws.close();
    await waitFor(() => release.mock.calls.length === 1, "the limiter to be told");
    expect(release).toHaveBeenCalledWith(INSTALL, 40); // 100 s, 60 of them paused
    expect(limiter.remainingSeconds(INSTALL)).toBe(7200 - 40);
  });

  test("no hello within 5 s → close 4400; binary before hello → close 4400; bad JSON after hello → error bad_message, not fatal", async () => {
    const quick = await start({ config: config({ HELLO_TIMEOUT_MS: "100" }) });
    const t0 = Date.now(); // before the upgrade, so the server's timer cannot have started earlier
    const silent = await connect(quick);
    expect(await silent.closed).toEqual({ code: 4400, reason: "no hello" });
    expect(Date.now() - t0).toBeGreaterThanOrEqual(95); // a timer never fires early; 5 ms for clock rounding
    expect(silent.msgs).toEqual([]);

    const rig = await start();
    const early = await connect(rig);
    early.ws.send(frame());
    expect((await early.closed).code).toBe(4400);
    expect(early.msgs).toEqual([{ type: "error", code: "bad_message", message: "bad message", fatal: true }]);
    expect(rig.stt.streams).toHaveLength(0);

    const garbled = await connect(rig, auth(OTHER));
    garbled.send("{not json");
    expect((await garbled.closed).code).toBe(4400);
    expect(garbled.msgs).toEqual([{ type: "error", code: "bad_message", message: "bad message", fatal: true }]);

    await waitFor(() => rig.closes.length === 2 && rig.closes.every(c => c.mock.calls.length === 1), "both sessions closed");
    const c = await greet(rig);
    const handled = rig.handled;
    c.send("{not json");
    c.send(JSON.stringify({ type: "dance" }));
    c.send(JSON.stringify({ type: "ptt", who: "nobody", down: true }));
    c.send({ type: "pause" });
    await waitFor(() => c.msgs.some(m => m.type === "state" && m.phase === "paused"), "state paused");
    const errors = c.msgs.filter(m => m.type === "error");
    expect(errors).toEqual(Array.from({ length: 3 }, () => ({ type: "error", code: "bad_message", message: "bad message", fatal: false })));
    expect(rig.handled).toBe(handled + 1); // only the pause reached the session
    expect(c.ws.readyState).toBe(WebSocket.OPEN);
  });

  test("frames over 8192 text bytes or 6400 audio bytes close the socket", async () => {
    const rig = await start();
    const text = await greet(rig);
    // A pause padded to an exact size; the unknown field is ignored.
    const padded = (bytes: number): string => {
      const base = JSON.stringify({ type: "pause", pad: "" });
      return JSON.stringify({ type: "pause", pad: "x".repeat(bytes - base.length) });
    };
    expect(Buffer.byteLength(padded(8192))).toBe(8192);
    text.send(padded(8192));
    await waitFor(() => text.msgs.some(m => m.type === "state" && m.phase === "paused"), "state paused");
    text.send(padded(8193));
    expect((await text.closed).code).toBe(1009);

    const audio = await greet(rig, auth(OTHER));
    audio.ws.send(Buffer.alloc(6400));
    audio.ws.send(Buffer.alloc(6402));
    expect(await audio.closed).toEqual({ code: 1009, reason: "frame too big" });
    expect(rig.stt.streams[0]?.audioBytes ?? 0).toBeLessThanOrEqual(6400);
  });

  test("an odd-length audio frame is dropped with a non-fatal bad_message and never reaches the session", async () => {
    const rig = await start();
    const c = await greet(rig);
    const handled = rig.handled;
    c.ws.send(Buffer.alloc(1279));
    await c.next("error");
    expect(c.msgs.at(-1)).toEqual({ type: "error", code: "bad_message", message: "bad message", fatal: false });
    expect(rig.handled).toBe(handled);
    c.ws.send(frame());
    await waitFor(() => rig.stt.streams.length === 1, "the recogniser to open");
    await rig.sessions[0]!.whenIdle();
    expect(rig.stt.streams[0]!.audioBytes).toBe(1280);
    expect(c.ws.readyState).toBe(WebSocket.OPEN);
  });

  test("R52: audio faster than the rate is dropped whole, silently, after the size and odd-length checks", async () => {
    // 1× real time with a 200 ms burst: the bucket holds one 6400-byte frame and refills 32 bytes a ms.
    const clock = { t: 5_000_000 };
    const rig = await start({ config: config({ MAX_AUDIO_RATE: "1", AUDIO_BURST_MS: "200" }), now: () => clock.t });
    const c = await greet(rig);
    const handled = rig.handled;
    let audioIn = 0;
    /** A text message after the frames: ws keeps order, so once it is handled every frame before it was seen. */
    const marker = async (n: number): Promise<void> => {
      c.send({ type: n % 2 === 1 ? "pause" : "resume" });
      await waitFor(() => rig.handled === handled + n + audioIn, `message ${n} to reach the session`);
    };
    c.ws.send(Buffer.alloc(6400)); audioIn++;
    c.ws.send(Buffer.alloc(6400)); // over the rate: dropped
    c.ws.send(Buffer.alloc(1279)); // odd: still a bad_message, the rate is not asked
    await marker(1);
    expect(rig.logs.filter(l => l.event === "audio_over_rate")).toEqual([{ event: "audio_over_rate", fields: { session: expect.any(String), frames: 1, bytes: 6400 } }]);
    expect(c.msgs.filter(m => m.type === "error")).toEqual([{ type: "error", code: "bad_message", message: "bad message", fatal: false }]);
    clock.t += 100; // 3200 bytes back: a whole frame of 3200 passes, one more byte pair does not
    c.ws.send(Buffer.alloc(3200)); audioIn++;
    c.ws.send(Buffer.alloc(2));
    await marker(2);
    expect(rig.handled).toBe(handled + 2 + audioIn);
    expect(rig.logs.filter(l => l.event === "audio_over_rate")).toHaveLength(1); // within 5 s of the last line
    expect(c.ws.readyState).toBe(WebSocket.OPEN);
  });

  test("R56: past MAX_SEND_BUFFER after a send, the session ends once, usage is accounted once and the socket closes 1011, with no error first", async () => {
    const clock = { t: 5_000_000 };
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: () => clock.t });
    const release = vi.spyOn(limiter, "close");
    const rig = await start({ config: config({ MAX_SEND_BUFFER: "65536" }), limiter, now: () => clock.t });
    const c = await greet(rig);
    // The server's socket reports what the test says; the client's own sockets are left alone.
    const ownSockets = new Set(clients.map(x => x.ws));
    const real = Object.getOwnPropertyDescriptor(WebSocket.prototype, "bufferedAmount")!.get!;
    let buffered = 65_536;
    const spy = vi.spyOn(WebSocket.prototype, "bufferedAmount", "get")
      .mockImplementation(function (this: WebSocket) { return ownSockets.has(this) ? real.call(this) as number : buffered; });
    try {
      clock.t += 2_500; // charged: the time before the pause
      c.send({ type: "pause" }); // at the cap, not above it
      await waitFor(() => c.msgs.some(m => m.type === "state" && m.phase === "paused"), "state paused");
      expect(c.ws.readyState).toBe(WebSocket.OPEN);

      buffered = 65_537;
      c.send({ type: "resume" });
      expect(await c.closed).toEqual({ code: 1011, reason: "send buffer full" });
      expect(c.msgs.some(m => m.type === "error")).toBe(false);
      await waitFor(() => release.mock.calls.length === 1, "the limiter to be told");
      expect(release.mock.calls).toEqual([[INSTALL, 3]]);
      expect(rig.closes[0]).toHaveBeenCalledTimes(1);
      expect(rig.logs.filter(l => l.event === "backpressure")).toEqual([{ event: "backpressure", fields: { session: expect.any(String), bytes: 65_537 } }]);
    } finally {
      spy.mockRestore();
    }
  });

  test("end to end with fakes: fixture rent-dialogue over a real socket", async () => {
    const rig = await start();
    const fixture = loadFixture("rent-dialogue", rig.cfg.ttsMinChunk);
    Object.assign(rig.translations, fixture.translations);
    Object.assign(rig.alternatives, fixture.alternatives);
    Object.assign(rig.tts.failures, fixture.ttsFailures);
    const c = await connect(rig);
    const delivered = async (send: () => void, label: string): Promise<void> => {
      const n = rig.handled;
      send();
      await waitFor(() => rig.handled > n, label);
    };
    await fixture.play({
      client: msg => delivered(() => c.send(msg), `${msg.type} to reach the session`),
      audio: () => delivered(() => c.ws.send(frame()), "audio to reach the session"),
      tokens: tokens => {
        const s = rig.stt.streams.at(-1);
        if (s === undefined || s.closed) throw new Error("no open recogniser stream");
        s.emit(tokens);
      },
      settle: async () => {
        await rig.sessions[0]!.whenIdle();
        await waitFor(() => c.received === rig.sent, "the client to receive everything sent");
      },
    });
    const got = { messages: normalize(c.msgs), binaryBytes: c.binaryBytes };
    expect(got.messages).toEqual(fixture.serverLines);
    expect(got.binaryBytes).toBeGreaterThan(0);
    expect(got.binaryBytes % 2).toBe(0);
    expect(c.msgs.filter(m => m.binary).every(m => (m.bytes ?? 1) % 2 === 0)).toBe(true);
  });

  test("the session's end closes the socket with its code and reason", async () => {
    const rig = await start();
    const c = await greet(rig);
    c.send({ type: "bye" });
    expect(await c.closed).toEqual({ code: 1000, reason: "bye" });
    await waitFor(() => rig.closes[0]!.mock.calls.length === 1, "session closed");

    const pair = await connect(rig, auth(OTHER));
    pair.send({ ...HELLO, guest: "en", mine: "tr" } as ClientMsg);
    expect((await pair.closed).code).toBe(4400);
    expect(pair.msgs).toEqual([{ type: "error", code: "unsupported_pair", message: "unsupported language pair", fatal: true }]);
  });

  test("client disconnect closes the session", async () => {
    const clock = { t: 5_000_000 };
    const limiter = new UsageLimiter({ dailyMinutes: 120, now: () => clock.t });
    const release = vi.spyOn(limiter, "close");
    const rig = await start({ limiter, now: () => clock.t });
    const c = await greet(rig);
    clock.t += 2_500;
    c.ws.terminate();
    await waitFor(() => release.mock.calls.length === 1, "the limiter to be told");
    expect(rig.closes[0]).toHaveBeenCalledTimes(1);
    expect(release).toHaveBeenCalledWith(INSTALL, 3); // ceil(2.5 s)
    expect(limiter.remainingSeconds(INSTALL)).toBe(7200 - 3);
    await new Promise(r => setTimeout(r, 20));
    expect(rig.closes[0]).toHaveBeenCalledTimes(1);
  });

  test("a client that stops answering pings is terminated; one that answers stays", async () => {
    // 250 ms between pings: a pong late by that much on a loaded machine is not a real risk.
    const rig = await start({ pingIntervalMs: 250 });
    const deaf = await connect(rig, auth(), { autoPong: false });
    const fine = await connect(rig, auth(OTHER));
    let pings = 0;
    fine.ws.on("ping", () => { pings++; });
    expect((await deaf.closed).code).toBe(1006);
    await waitFor(() => rig.closes[0]!.mock.calls.length === 1, "the deaf client's session to close");
    await waitFor(() => pings >= 4, "four pings to the client that answers", 5000);
    expect(fine.ws.readyState).toBe(WebSocket.OPEN);
  });

  test("an error on the HTTP server (an accept failure) is logged and changes nothing else", async () => {
    const rig = await start();
    const c = await greet(rig);
    expect(() => rig.server.http.emit("error", Object.assign(new Error("too many open files"), { code: "EMFILE" }))).not.toThrow();
    expect(rig.logs.at(-1)).toEqual({ event: "server_error", fields: { code: "EMFILE" } });
    c.send({ type: "pause" });
    await waitFor(() => c.msgs.some(m => m.type === "state" && m.phase === "paused"), "the session still answering");
    expect(await (await fetch(`${rig.http}/healthz`)).json()).toEqual({ ok: true });
  });

  test("close() says going away to every live socket, closes each session once and stops listening", async () => {
    const rig = await start();
    const a = await greet(rig);
    const b = await greet(rig, auth(OTHER));
    await rig.server.close();
    expect(await a.closed).toEqual({ code: 1001, reason: "going away" });
    expect(await b.closed).toEqual({ code: 1001, reason: "going away" });
    expect(rig.closes.map(c => c.mock.calls.length)).toEqual([1, 1]);
    await expect(fetch(`${rig.http}/healthz`)).rejects.toThrow();
  });

  test("dev page is served at /dev only when DEV_PAGE=1 and only with ?token=<APP_TOKEN>", async () => {
    const off = await start();
    expect((await fetch(`${off.http}/dev?token=${TOKEN}`)).status).toBe(404);

    const on = await start({ config: config({ DEV_PAGE: "1" }) });
    expect((await fetch(`${on.http}/dev`)).status).toBe(401);
    expect((await fetch(`${on.http}/dev?token=${WRONG}`)).status).toBe(401);
    const res = await fetch(`${on.http}/dev?token=${TOKEN}`);
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toBe("text/html; charset=utf-8");
    expect(res.headers.get("cache-control")).toBe("no-store");
    const html = await res.text();
    expect(html).toMatch(/^<!DOCTYPE html>/i);
    expect(html).toContain("AudioWorklet");
    expect(html).not.toMatch(/(src|href)=["']https?:/i); // no external requests
  });

  test("B7: the dev page sends audio between presses in push-to-talk and shows 4408, 4401 and 4429 without reconnecting", () => {
    // No browser here: the page's source is checked for the frame gate and the close codes it names.
    const html = readFileSync(new URL("../src/devpage.html", import.meta.url), "utf8");
    const onFrame = html.slice(html.indexOf("function onFrame("), html.indexOf("\n}\n", html.indexOf("function onFrame(")));
    expect(onFrame).toContain("ws.send(buf)");
    expect(onFrame).not.toMatch(/pressed/);
    for (const code of [4408, 4401, 4429, 4409]) expect(html).toContain(`e.code === ${code}`);
    expect(html).not.toMatch(/setTimeout\([^)]*connect\(/); // no auto-reconnect
  });
});
