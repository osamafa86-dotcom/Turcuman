import { createHash, randomUUID, timingSafeEqual } from "node:crypto";
import { readFileSync } from "node:fs";
import { createServer as createHttpServer, STATUS_CODES, type IncomingMessage, type Server as HttpServer, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";
import type { Duplex } from "node:stream";
import WebSocket, { WebSocketServer, type RawData } from "ws";
import type { Config } from "./config.js";
import { errorCode } from "./crash.js";
import { InboundAudioRate } from "./limits/audio-rate.js";
import { clientKey } from "./limits/client-address.js";
import { ConnectLimiter } from "./limits/connect-limit.js";
import { encodeServerMsg, parseClientMsg, type ClientMsg, type ServerMsg } from "./protocol.js";
import { errorMsg, type ErrorCode } from "./session/errors.js";
import type { UsageLimiter } from "./session/limits.js";
import type { Session, SessionDeps } from "./session/session.js";

const SESSION_PATH = "/v1/session";
const INSTALL_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const BEARER = /^Bearer +(.+)$/i;
const PING_INTERVAL_MS = 15_000;
/** Server's choice: on shutdown, sockets that have not finished the close handshake by then are cut. */
const SHUTDOWN_GRACE_MS = 3_000;
/** Server's choice: a socket turned away after the upgrade (R41) that has not closed by then is cut. */
const TURN_AWAY_GRACE_MS = 3_000;

/** Ids, sizes, durations and codes only — never text or audio. */
export type LogFn = (event: string, fields: Record<string, string | number | boolean>) => void;

export interface ServerOptions {
  config: Config;
  /**
   * Builds the session for one socket; `sessionId` is the id the server logs the connection under,
   * `dailyRemainingS` what is left of the install's minutes today (R42).
   */
  makeSession: (deps: Pick<SessionDeps, "send" | "sendAudio" | "sessionId" | "dailyRemainingS">) => Session;
  limiter: UsageLimiter;
  log?: LogFn;
  /** Clock for the seconds a session uses (task-11 rulings, rule 7). */
  now?: () => number;
  /** Liveness ping period (rule 9); tests shorten it. */
  pingIntervalMs?: number;
}

export interface Server {
  /** Resolves with the port actually bound (pass 0 for an ephemeral one). */
  listen(port: number): Promise<number>;
  /** Stops accepting, says 1001 "going away" to every live socket, and resolves once the HTTP server has closed. */
  close(): Promise<void>;
  /** The underlying HTTP server, for operations and tests. */
  readonly http: HttpServer;
}

/**
 * The gateway: `GET /healthz`, the dev page at `/dev`, and `wss://<host>/v1/session`, one Session
 * per socket (spec §3, task-11 rulings R32). The server checks auth, limits and frame sizes and
 * owns the socket's lifetime; everything the protocol says about messages is the session's.
 */
export function createServer(o: ServerOptions): Server {
  const cfg = o.config;
  const log: LogFn = (event, fields) => { try { o.log?.(event, fields); } catch { /* logging never breaks the server */ } };
  const now = o.now ?? Date.now;
  // Read once at start, so a missing file fails the deploy rather than the first visit.
  const devPage = cfg.devPage ? readFileSync(new URL("./devpage.html", import.meta.url)) : undefined;
  const conns = new Set<Conn>();
  /** The live connection of each install id (R33); a replaced one leaves at once, before its socket has closed. */
  const byInstall = new Map<string, Conn>();
  /** Sockets turned away after the upgrade (R41), until they have closed. */
  const turnedAway = new Set<WebSocket>();
  const connects = new ConnectLimiter({ limit: cfg.ipConnectLimit, windowMs: cfg.ipConnectWindowS * 1000, now });
  let closing: Promise<void> | undefined;

  // maxPayload is the larger frame limit, so neither kind is cut by ws before the server sees it;
  // with the defaults (8192 / 6400) ws itself closes an over-size text frame with 1009.
  const wss = new WebSocketServer({ noServer: true, maxPayload: Math.max(cfg.maxTextFrame, cfg.maxAudioFrame) });

  const http = createHttpServer((req, res) => {
    const url = requestUrl(req);
    if (url === undefined) return reply(res, 400);
    if (url.pathname === "/healthz") return reply(res, 200, JSON.stringify({ ok: true }), "application/json");
    if (url.pathname === "/dev") return serveDevPage(req, res, url);
    // Server's choice: a plain GET of the session path is told to upgrade rather than "not found".
    if (url.pathname === SESSION_PATH) return reply(res, 426);
    return reply(res, 404);
  });
  // After listen, an accept failure (EMFILE, ENFILE, …) is emitted here; without a listener it would
  // crash the process and drop every session. It is logged and the server goes on.
  http.on("error", err => log("server_error", { code: errorCode(err) }));

  /**
   * R55: counts the request against its client address; true once the address is past its limit
   * in this window. Addresses are personal data: only the count is logged.
   */
  function overConnectLimit(req: IncomingMessage): boolean {
    const key = clientKey({ remoteAddress: req.socket.remoteAddress, forwardedFor: req.headers["x-forwarded-for"], hops: cfg.trustedProxyHops });
    const { ok, count } = connects.hit(key);
    if (!ok) log("ip_limited", { count });
    return !ok;
  }

  function serveDevPage(req: IncomingMessage, res: ServerResponse, url: URL): void {
    if (overConnectLimit(req)) return reply(res, 429);
    if (devPage === undefined) return reply(res, 404);
    const token = url.searchParams.get("token");
    if (token === null || !sameSecret(token, cfg.appToken)) return reply(res, 401);
    res.writeHead(200, {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      // The token is in this page's URL; never pass it on.
      "Referrer-Policy": "no-referrer",
      "Content-Length": devPage.length,
    });
    res.end(devPage);
  }

  http.on("upgrade", (req: IncomingMessage, socket: Duplex, head: Buffer) => {
    socket.on("error", () => { /* a reset during the handshake is the client's business */ });
    if (closing !== undefined) return refuse(socket, 503);
    // R55: the first check, so a client over its limit costs no token comparison and no handshake.
    if (overConnectLimit(req)) return refuse(socket, 429);
    const url = requestUrl(req);
    if (url === undefined) return refuse(socket, 400);
    // R41 (amends rule 3): client bugs keep their HTTP status (404 path, 400 install id); states the
    // app must show arrive as close codes after the upgrade (4401 token, 4429 day used up). Server's
    // choice: the install id is checked before the token, so a malformed request costs no handshake.
    // Nothing reaches the limiter before the token passes.
    if (url.pathname !== SESSION_PATH) return refuse(socket, 404);
    const { token, install } = credentials(req, url, cfg.devPage);
    if (install === undefined || !INSTALL_ID.test(install)) return refuse(socket, 400);
    if (token === undefined || !sameSecret(token, cfg.appToken)) return turnAway(req, socket, head, 4401, "unauthorized", "unauthorized");
    // Server's choice: the id is case-folded, so one install cannot hold two sessions by changing case.
    const installId = install.toLowerCase();
    // R33: a newer connection of the same install replaces the live one. Its usage is accounted now,
    // so the limiter has it closed before tryOpen and a replace never ends in `busy`, which stays as
    // a safety net only. Server's choice: the replace comes first, so if the replaced session's own
    // seconds used up the day, the newcomer gets `exhausted` like any other connection would.
    const old = byInstall.get(installId);
    if (old !== undefined) {
      byInstall.delete(installId);
      old.replace();
    }
    // R54: the session-path connections, counted after the replace. A replaced one has left
    // `byInstall` already (its socket may still be closing), so a reconnecting install is never
    // refused because of itself. Over the cap: plain HTTP 503, and the limiter is not touched.
    if (byInstall.size >= cfg.maxSessions) {
      log("server_full", { sessions: byInstall.size });
      return refuse(socket, 503);
    }
    const verdict = o.limiter.tryOpen(installId);
    if (verdict === "exhausted") return turnAway(req, socket, head, 4429, "limit reached", "limit_reached");
    // `busy` cannot follow a replace; as a safety net it stays a plain HTTP 429 (retry later).
    if (verdict === "busy") return refuse(socket, 429, verdict);

    // If ws gives up on the handshake (bad key or version) the callback never runs: free the id again.
    let upgraded = false;
    socket.once("close", () => { if (!upgraded) o.limiter.close(installId, 0); });
    wss.handleUpgrade(req, socket, head, ws => {
      upgraded = true;
      const conn = new Conn(ws, installId, {
        cfg, log, now, limiter: o.limiter, makeSession: o.makeSession,
        pingIntervalMs: o.pingIntervalMs ?? PING_INTERVAL_MS,
        gone: c => {
          conns.delete(c);
          if (byInstall.get(installId) === c) byInstall.delete(installId);
        },
      });
      conns.add(conn);
      byInstall.set(installId, conn);
    });
  });

  /** Rule 3: a minimal HTTP response on the raw socket, then the socket goes. */
  function refuse(socket: Duplex, status: number, code?: string): void {
    log("refused", code === undefined ? { status } : { status, code });
    socket.once("finish", () => socket.destroy());
    socket.end(`HTTP/1.1 ${status} ${STATUS_CODES[status] ?? ""}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
  }

  /** R41: completes the upgrade, sends the fatal error and closes with `close`; no session is made. */
  function turnAway(req: IncomingMessage, socket: Duplex, head: Buffer, close: 4401 | 4429, reason: string, code: ErrorCode): void {
    log("refused", { close, code });
    wss.handleUpgrade(req, socket, head, ws => {
      turnedAway.add(ws);
      ws.on("error", () => { /* the client's business */ });
      const cut = setTimeout(() => ws.terminate(), TURN_AWAY_GRACE_MS);
      ws.once("close", () => { clearTimeout(cut); turnedAway.delete(ws); });
      ws.send(encodeServerMsg(errorMsg(code, true)));
      ws.close(close, reason);
    });
  }

  return {
    listen(port: number): Promise<number> {
      return new Promise((resolve, reject) => {
        http.once("error", reject);
        http.listen(port, () => {
          http.off("error", reject);
          resolve((http.address() as AddressInfo).port);
        });
      });
    },
    http,
    close(): Promise<void> {
      closing ??= (async () => {
        const stopped = new Promise<void>(resolve => { http.close(() => resolve()); });
        for (const ws of turnedAway) ws.terminate();
        const live = [...conns];
        const cut = setTimeout(() => { for (const c of live) c.terminate(); }, SHUTDOWN_GRACE_MS);
        await Promise.all(live.map(c => c.shutdown()));
        clearTimeout(cut);
        await stopped;
      })();
      return closing;
    },
  };
}

interface ConnContext {
  cfg: Config;
  log: LogFn;
  now: () => number;
  limiter: UsageLimiter;
  makeSession: ServerOptions["makeSession"];
  pingIntervalMs: number;
  gone: (c: Conn) => void;
}

/** One client socket and its session (rules 4–10). */
class Conn {
  private readonly id = `s-${randomUUID()}`;
  private readonly openedAt: number;
  private readonly session: Session | undefined;
  private readonly audioRate: InboundAudioRate;
  private sawText = false;
  private closingSocket = false;
  private sessionClosed: Promise<void> | undefined;
  private accounted = false;
  private alive = true;
  private readonly helloTimer: ReturnType<typeof setTimeout>;
  private readonly pingTimer: ReturnType<typeof setInterval>;
  private resolveFinished!: () => void;
  /** Resolves once the socket has closed and the session's close has settled. */
  readonly finished = new Promise<void>(r => { this.resolveFinished = r; });

  constructor(private readonly ws: WebSocket, private readonly installId: string, private readonly x: ConnContext) {
    const { cfg } = x;
    this.openedAt = x.now();
    this.audioRate = new InboundAudioRate({
      rate: cfg.maxAudioRate, burstMs: cfg.audioBurstMs, now: x.now,
      report: ({ frames, bytes }) => this.log("audio_over_rate", { frames, bytes }),
    });
    ws.on("error", err => this.log("socket_error", { code: errorCode(err) }));
    ws.on("close", code => this.onClose(code));
    ws.on("pong", () => { this.alive = true; });
    ws.on("message", (data, isBinary) => this.onMessage(toBuffer(data), isBinary));

    let session: Session | undefined;
    try {
      // R42: the session ends itself when today's minutes run out (rule 8 moved there, so that it
      // waits for quiet like the session length does, and counts only unpaused time).
      const dailyRemainingS = x.limiter.remainingSeconds(installId);
      session = x.makeSession({ sessionId: this.id, send: msg => this.send(msg), sendAudio: pcm => this.sendAudio(pcm), dailyRemainingS });
      session.ended.then(({ code, reason }) => this.closeSocket(code, reason), () => this.closeSocket(1011, "internal error"));
    } catch (err) {
      this.log("session_failed", { code: errorCode(err) });
      this.closeSocket(1011, "internal error");
    }
    this.session = session;

    // Rule 5: the first text frame must come within HELLO_TIMEOUT_MS.
    this.helloTimer = setTimeout(() => { this.log("no_hello", {}); this.end(4400, "no hello"); }, cfg.helloTimeoutMs);
    // Rule 9: a ping every interval; no pong since the last one means the connection is gone.
    this.pingTimer = setInterval(() => this.ping(), x.pingIntervalMs);
    this.log("open", {});
  }

  /** Rule 10. */
  shutdown(): Promise<void> {
    this.end(1001, "going away");
    return this.finished;
  }

  terminate(): void { this.ws.terminate(); }

  /**
   * R33: a newer connection of the same install takes over. Close 4409, the session closes once,
   * and the seconds are accounted now; the socket's own close later changes nothing of that.
   */
  replace(): void {
    this.log("replaced", {});
    this.end(4409, "replaced");
    this.account();
  }

  // ---------------------------------------------------------------- frames in

  private onMessage(buf: Buffer, isBinary: boolean): void {
    const session = this.session;
    if (this.closingSocket || session === undefined) return;
    const { cfg } = this.x;
    if (isBinary) {
      if (buf.length > cfg.maxAudioFrame) { this.tooBig(buf.length); return; }
      // Before the first text frame the session ends it: fatal bad_message, close 4400 (rule 5).
      if (!this.sawText) { session.audio(buf); return; }
      if (buf.length % 2 !== 0) { // rule 4: dropped, never forwarded as audio
        this.log("bad_frame", { bytes: buf.length });
        this.send(errorMsg("bad_message", false));
        return;
      }
      // R52: above the rate the frame is dropped whole and the client is told nothing.
      if (!this.audioRate.admit(buf.length)) return;
      session.audio(buf);
      return;
    }
    if (buf.length > cfg.maxTextFrame) { this.tooBig(buf.length); return; }
    const first = !this.sawText;
    this.sawText = true;
    clearTimeout(this.helloTimer);
    let msg: ClientMsg;
    try {
      msg = parseClientMsg(buf.toString("utf8"));
    } catch {
      this.log("bad_frame", { bytes: buf.length });
      if (first) {
        // Server's choice: an unreadable first frame looks on the wire exactly like a first frame
        // that is not a hello, which the session answers with a fatal bad_message and 4400.
        this.send(errorMsg("bad_message", true));
        this.end(4400, "bad hello");
      } else {
        this.send(errorMsg("bad_message", false)); // rule 6: nothing reaches the session
      }
      return;
    }
    void session.handle(msg);
  }

  private tooBig(bytes: number): void {
    this.log("frame_too_big", { bytes });
    this.end(1009, "frame too big");
  }

  // ---------------------------------------------------------------- frames out

  /** The session's send path; also used for the server's own errors. Never throws. */
  private send(msg: ServerMsg): void {
    if (this.ws.readyState !== WebSocket.OPEN) return;
    let text: string;
    try { text = encodeServerMsg(msg); } catch { this.log("send_failed", { code: msg.type }); return; }
    this.ws.send(text);
    this.checkBackpressure();
  }

  private sendAudio(pcm: Buffer): void {
    if (this.ws.readyState !== WebSocket.OPEN) return;
    // The session sends whole samples only; this is the last line before the wire.
    if (pcm.length % 2 !== 0) { this.log("send_failed", { code: "odd_audio", bytes: pcm.length }); return; }
    this.ws.send(pcm, { binary: true });
    this.checkBackpressure();
  }

  /**
   * R56: a client that does not read must not make the server buffer without bound. Past the cap
   * the session ends by the normal path (accounted once, at the socket's close) and the socket
   * closes with 1011; no error goes first, since it would only join the same stuck buffer.
   */
  private checkBackpressure(): void {
    const bytes = this.ws.bufferedAmount;
    if (this.closingSocket || bytes <= this.x.cfg.maxSendBuffer) return;
    this.log("backpressure", { bytes });
    this.closeSocket(1011, "send buffer full");
    // Server's choice: the session sent this frame and is still running; it is closed once that
    // code has returned, not from inside its own send.
    queueMicrotask(() => this.closeSession());
  }

  // ---------------------------------------------------------------- limits, liveness, end

  private ping(): void {
    if (!this.alive) { this.log("no_pong", {}); this.ws.terminate(); return; }
    this.alive = false;
    this.ws.ping();
  }

  /** Closes the socket and the session now; input after this is ignored. */
  private end(code: number, reason: string): void {
    this.closeSocket(code, reason);
    this.closeSession();
  }

  private closeSocket(code: number, reason: string): void {
    if (this.closingSocket) return;
    this.closingSocket = true;
    // The session is ending already: the hello timeout may not end it again.
    clearTimeout(this.helloTimer);
    if (this.ws.readyState === WebSocket.OPEN) this.ws.close(code, reason);
  }

  /** Rule 7: `session.close()` exactly once, whoever asks first. */
  private closeSession(): void {
    if (this.sessionClosed !== undefined) return;
    this.sessionClosed = this.session === undefined ? Promise.resolve() : this.session.close().catch(() => undefined);
  }

  private onClose(code: number): void {
    clearTimeout(this.helloTimer);
    clearInterval(this.pingTimer);
    this.closingSocket = true;
    this.closeSession();
    this.account();
    this.log("close", { code, ms: this.x.now() - this.openedAt });
    this.x.gone(this);
    void this.sessionClosed!.then(() => this.resolveFinished());
  }

  /**
   * Rule 7: the session's seconds go to the limiter exactly once, at replace (R33) or at close.
   * M-f: the time the session spent paused does not count. Accounting follows the session's close,
   * so its pause is already frozen.
   */
  private account(): void {
    if (this.accounted) return;
    this.accounted = true;
    const paused = this.session?.pausedMs() ?? 0;
    this.x.limiter.close(this.installId, Math.ceil(Math.max(0, this.x.now() - this.openedAt - paused) / 1000));
  }

  private log(event: string, fields: Record<string, string | number | boolean>): void {
    this.x.log(event, { session: this.id, ...fields });
  }
}

/** Rule 2: headers, or — only with the dev page on — the `token` and `install` query parameters. A header wins. */
function credentials(req: IncomingMessage, url: URL, allowQuery: boolean): { token?: string; install?: string } {
  const out: { token?: string; install?: string } = {};
  const authorization = req.headers.authorization;
  if (authorization !== undefined) out.token = BEARER.exec(authorization)?.[1] ?? "";
  else if (allowQuery) {
    const t = url.searchParams.get("token");
    if (t !== null) out.token = t;
  }
  const header = req.headers["x-install-id"];
  const install = Array.isArray(header) ? header[0] : header;
  if (install !== undefined) out.install = install;
  else if (allowQuery) {
    const i = url.searchParams.get("install");
    if (i !== null) out.install = i;
  }
  return out;
}

/** The request target as a URL; undefined when it is not one (an absolute-form target can be malformed). */
function requestUrl(req: IncomingMessage): URL | undefined {
  try {
    return new URL(req.url ?? "/", "http://localhost");
  } catch {
    return undefined;
  }
}

/** Rule 1: compares SHA-256 digests in constant time, so neither content nor length leaks. */
function sameSecret(given: string, expected: string): boolean {
  const a = createHash("sha256").update(given).digest();
  const b = createHash("sha256").update(expected).digest();
  return timingSafeEqual(a, b);
}

function reply(res: ServerResponse, status: number, body = "", type = "text/plain; charset=utf-8"): void {
  res.writeHead(status, { "Content-Type": type, "Content-Length": Buffer.byteLength(body) });
  res.end(body);
}

function toBuffer(data: RawData): Buffer {
  if (Buffer.isBuffer(data)) return data;
  if (Array.isArray(data)) return Buffer.concat(data);
  return Buffer.from(data);
}
