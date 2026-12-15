import WebSocket from "ws";
import type { Config } from "../config.js";
import { MAX_STT_SEND_BUFFER, SttError, type SttFactory, type SttStream, type SttToken } from "./types.js";

export function sonioxFactory(cfg: Config, opts: { connectTimeoutMs?: number; closeTimeoutMs?: number } = {}): SttFactory {
  const connectTimeoutMs = opts.connectTimeoutMs ?? 5000;
  const closeTimeoutMs = opts.closeTimeoutMs ?? 2000;

  return ({ languages }) => new Promise<SttStream>((resolve, reject) => {
    const ws = new WebSocket(cfg.sonioxUrl, { headers: { Authorization: `Bearer ${cfg.sonioxApiKey}` } });
    let settled = false;
    const fail = (e: SttError): void => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      ws.removeAllListeners();
      ws.on("error", () => {});
      ws.terminate();
      reject(e);
    };
    const timer = setTimeout(() => fail(new SttError("stt connect timeout")), connectTimeoutMs);

    ws.on("unexpected-response", (_req, res) => {
      res.resume();
      fail(new SttError(`stt http ${res.statusCode ?? 0}`, { status: res.statusCode ?? 0 }));
    });
    ws.on("error", err => fail(new SttError("stt connect failed", { cause: err })));
    ws.on("close", () => fail(new SttError("stt connect failed")));
    ws.on("open", () => {
      if (settled) return;
      try {
        ws.send(JSON.stringify({
          model: cfg.sonioxModel, audio_format: "pcm_s16le", sample_rate: 16000, num_channels: 1,
          language_hints: [languages[0], languages[1]],
          enable_language_identification: true, enable_endpoint_detection: true,
        }));
      } catch (err) { fail(new SttError("stt connect failed", { cause: err })); return; }
      settled = true;
      clearTimeout(timer);
      ws.removeAllListeners();
      resolve(new SonioxStream(ws, closeTimeoutMs));
    });
  });
}

function mapToken(t: unknown): SttToken {
  const o = (t ?? {}) as Record<string, unknown>;
  const text = typeof o["text"] === "string" ? o["text"] : "";
  if (text === "<end>" || text === "<fin>") return { text: "", isFinal: true, endpoint: true };
  const out: SttToken = { text, isFinal: o["is_final"] === true };
  if (typeof o["language"] === "string") out.language = o["language"];
  if (typeof o["confidence"] === "number") out.confidence = o["confidence"];
  return out;
}

class SonioxStream implements SttStream {
  private tokensCb?: (tokens: SttToken[]) => void;
  private errorCb?: (e: Error) => void;
  private errored = false;
  /** R96: the failure that came before onError was called; delivered by onError. */
  private unheard?: SttError;
  private finished = false;
  private closing?: Promise<void>;
  private gone: Promise<void>;
  private markFinished!: () => void;

  constructor(private readonly ws: WebSocket, private readonly closeTimeoutMs: number) {
    const done = new Promise<void>(r => { this.markFinished = r; });
    this.gone = done;
    ws.on("message", (data, isBinary) => this.onMessage(data, isBinary));
    ws.on("error", () => {
      if (this.closing === undefined && !this.finished) this.raise(new SttError("stt closed 1006", { code: "closed", closeCode: 1006 }));
    });
    ws.on("close", code => {
      this.markFinished();
      if (this.closing === undefined && !this.finished) this.raise(new SttError(`stt closed ${code}`, { code: "closed", closeCode: code }));
    });
  }

  private raise(e: SttError): void {
    if (this.errored) return;
    this.errored = true;
    try { this.ws.terminate(); } catch { /* already gone */ }
    if (this.errorCb !== undefined) this.errorCb(e);
    else this.unheard = e;
  }

  private onMessage(data: WebSocket.RawData, isBinary: boolean): void {
    if (isBinary || this.errored) return;
    let msg: Record<string, unknown>;
    try {
      const parsed: unknown = JSON.parse(data.toString());
      if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("not an object");
      msg = parsed as Record<string, unknown>;
    } catch {
      this.raise(new SttError("stt bad frame", { code: "bad_frame" }));
      return;
    }
    if (msg["error_code"] !== undefined && msg["error_code"] !== null) {
      const detail = typeof msg["error_message"] === "string" ? msg["error_message"] : undefined;
      this.raise(new SttError(`stt error ${String(msg["error_code"])}`,
        detail === undefined ? { code: String(msg["error_code"]) } : { code: String(msg["error_code"]), detail }));
      return;
    }
    const tokens = msg["tokens"];
    // R39: an empty list is delivered too. Every response carries the whole current non-final
    // hypothesis, so an empty one means the recogniser withdrew what it had heard.
    if (Array.isArray(tokens)) this.tokensCb?.(tokens.map(mapToken));
    if (msg["finished"] === true) { this.finished = true; this.markFinished(); }
  }

  private get live(): boolean {
    return this.closing === undefined && !this.errored && this.ws.readyState === WebSocket.OPEN;
  }

  sendAudio(pcm: Buffer): void {
    if (pcm.length === 0 || !this.live) return;
    if (this.ws.bufferedAmount > MAX_STT_SEND_BUFFER) {
      this.raise(new SttError("stt send buffer full", { code: "send_buffer" }));
      return;
    }
    try { this.ws.send(pcm, { binary: true }); } catch { /* socket failing; close event reports it */ }
  }
  finalize(): void { this.sendText('{"type":"finalize"}'); }
  keepAlive(): void { this.sendText('{"type":"keepalive"}'); }
  private sendText(s: string): void {
    if (!this.live) return;
    try { this.ws.send(s); } catch { /* see sendAudio */ }
  }

  close(): Promise<void> {
    this.closing ??= this.doClose();
    return this.closing;
  }
  private async doClose(): Promise<void> {
    const ws = this.ws;
    if (ws.readyState === WebSocket.OPEN && !this.errored) {
      try { ws.send(""); } catch { /* ignore */ }
    }
    let timer: NodeJS.Timeout | undefined;
    await Promise.race([this.gone, new Promise<void>(r => { timer = setTimeout(r, this.closeTimeoutMs); })]);
    clearTimeout(timer);
    try {
      if (ws.readyState === WebSocket.OPEN) ws.close();
      if ((ws.readyState as number) !== WebSocket.CLOSED) {
        await Promise.race([new Promise<void>(r => ws.once("close", () => r())), new Promise<void>(r => setTimeout(r, 200))]);
        if ((ws.readyState as number) !== WebSocket.CLOSED) ws.terminate();
      }
    } catch { /* never reject */ }
  }

  onTokens(cb: (tokens: SttToken[]) => void): void { this.tokensCb = cb; }
  onError(cb: (e: Error) => void): void {
    this.errorCb = cb;
    const err = this.unheard;
    if (err === undefined) return;
    this.unheard = undefined;
    // R96: once, on a microtask, and not after close().
    queueMicrotask(() => { if (this.closing === undefined) this.errorCb?.(err); });
  }
}
