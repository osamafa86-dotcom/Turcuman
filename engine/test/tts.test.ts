import http from "node:http";
import type { AddressInfo } from "node:net";
import { loadConfig, type Config } from "../src/config.js";
import { ElevenLabsTts } from "../src/tts/elevenlabs.js";
import { ScriptedTts, SilentTts } from "../src/tts/fake.js";
import { TtsError, type TtsRequest } from "../src/tts/types.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

const SECRETS = {
  SONIOX_API_KEY: "a", GEMINI_API_KEY: "b", ELEVENLABS_API_KEY: "key-c",
  APP_TOKEN, VOICE_CALM_ID: "calm-voice", VOICE_CLEAR_ID: "clear-voice",
};

interface Seen { method?: string; url?: string; headers: http.IncomingHttpHeaders; body: any; closed: boolean }
type Mode =
  | { kind: "chunks"; chunks: Buffer[] }
  | { kind: "status"; status: number }
  | { kind: "hang"; first?: Buffer }
  | { kind: "destroy"; first: Buffer }
  /** A voice id in `refuse` is answered with its status; every other voice gets audio. */
  | { kind: "byVoice"; refuse: Record<string, number>; chunks: Buffer[] };

let server: http.Server;
let cfg: Config;
let seen: Seen[];
let mode: Mode;
let requests = 0;
let port = 0;

beforeEach(async () => {
  seen = [];
  requests = 0;
  mode = { kind: "chunks", chunks: [] };
  server = http.createServer((req, res) => {
    requests++;
    const entry: Seen = { method: req.method, url: req.url, headers: req.headers, body: undefined, closed: false };
    seen.push(entry);
    res.on("close", () => { entry.closed = true; });
    const parts: Buffer[] = [];
    req.on("data", d => parts.push(d));
    req.on("end", () => {
      entry.body = JSON.parse(Buffer.concat(parts).toString("utf8"));
      const m = mode;
      const refused = m.kind === "byVoice" ? Object.entries(m.refuse).find(([v]) => entry.url?.includes(`/${v}/`)) : undefined;
      if (refused !== undefined) {
        res.writeHead(refused[1], { "content-type": "application/json" }); res.end('{"detail":"secret body"}'); return;
      }
      if (m.kind === "status") { res.writeHead(m.status, { "content-type": "application/json" }); res.end('{"detail":"secret body"}'); return; }
      res.writeHead(200, { "content-type": "application/octet-stream" });
      if (m.kind === "chunks" || m.kind === "byVoice") {
        let i = 0;
        const next = (): void => {
          const c = m.chunks[i++];
          if (c === undefined) { res.end(); return; }
          res.write(c);
          setTimeout(next, 10);
        };
        next();
      } else if (m.kind === "hang") {
        if (m.first) res.write(m.first);
      } else {
        res.write(m.first);
        setTimeout(() => res.socket?.destroy(), 30);
      }
    });
  });
  await new Promise<void>(r => server.listen(0, "127.0.0.1", r));
  port = (server.address() as AddressInfo).port;
  cfg = loadConfig({ ...SECRETS, VOICE_WOMAN_CALM_TR: "tr-woman", ELEVENLABS_BASE_URL: `http://127.0.0.1:${port}` });
});

afterEach(async () => {
  server.closeAllConnections();
  await new Promise<void>(r => server.close(() => r()));
});

const req: TtsRequest = { text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1, };
const sig = (): AbortSignal => new AbortController().signal;

async function drain(it: AsyncIterable<Buffer>): Promise<Buffer[]> {
  const out: Buffer[] = [];
  for await (const c of it) out.push(c);
  return out;
}
async function rejection(p: Promise<unknown>): Promise<unknown> {
  try { await p; } catch (e) { return e; }
  throw new Error("expected a rejection");
}
async function until(cond: () => boolean, ms = 2000): Promise<void> {
  const end = Date.now() + ms;
  while (!cond()) {
    if (Date.now() > end) throw new Error("timeout");
    await new Promise(r => setTimeout(r, 10));
  }
}

describe("ElevenLabsTts", () => {
  test("requests the stream endpoint with the right voice, model, language and speed", async () => {
    const tts = new ElevenLabsTts(cfg);
    await drain(tts.synthesize({ text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1.15, previousText: "Evet." }, sig()));
    const s = seen[0]!;
    expect(s.method).toBe("POST");
    expect(s.url).toBe("/v1/text-to-speech/tr-woman/stream?output_format=pcm_24000");
    expect(s.headers["xi-api-key"]).toBe(cfg.elevenLabsApiKey);
    expect(s.headers["content-type"]).toBe("application/json");
    expect(s.body).toEqual({ text: "Merhaba.", model_id: "eleven_flash_v2_5", language_code: "tr",
      voice_settings: { speed: 1.15 }, previous_text: "Evet.", apply_text_normalization: "on" });
  });

  test("TTS_TEXT_NORMALIZATION=off sends apply_text_normalization off", async () => {
    const off = loadConfig({ ...SECRETS, TTS_TEXT_NORMALIZATION: "off", ELEVENLABS_BASE_URL: `http://127.0.0.1:${port}` });
    await drain(new ElevenLabsTts(off).synthesize({ text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1 }, sig()));
    expect(seen[0]!.body.apply_text_normalization).toBe("off");
  });

  test("voice man-clear uses the clear voice id; previous_text is omitted when absent or empty", async () => {
    const tts = new ElevenLabsTts(cfg);
    await drain(tts.synthesize({ ...req, lang: "en", voice: "man-clear" }, sig()));
    await drain(tts.synthesize({ ...req, previousText: "" }, sig()));
    expect(seen[0]!.url).toContain(`/${cfg.voiceClearId}/`);
    expect("previous_text" in seen[0]!.body).toBe(false);
    expect("previous_text" in seen[1]!.body).toBe(false);
  });

  test("the voice is the kind's voice for the language being spoken", async () => {
    await drain(new ElevenLabsTts(cfg).synthesize({ text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1 }, sig()));
    await drain(new ElevenLabsTts(cfg).synthesize({ text: "مرحبا.", lang: "ar", voice: "woman-calm", rate: 1 }, sig()));
    expect(seen[0]!.url).toBe("/v1/text-to-speech/tr-woman/stream?output_format=pcm_24000");
    expect(seen[1]!.url).toBe(`/v1/text-to-speech/${cfg.voiceCalmId}/stream?output_format=pcm_24000`);
  });

  /** The Turkish voices of all four kinds, so a refused voice has native replacements. */
  const trAll = (): Config => loadConfig({ ...SECRETS, ELEVENLABS_BASE_URL: `http://127.0.0.1:${port}`,
    VOICE_WOMAN_CALM_TR: "wc", VOICE_WOMAN_CLEAR_TR: "wx", VOICE_MAN_CALM_TR: "mc", VOICE_MAN_CLEAR_TR: "mx" });
  const path = (id: string): string => `/v1/text-to-speech/${id}/stream?output_format=pcm_24000`;
  const wc: TtsRequest = { text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1 };
  const audio = Buffer.from([1, 0, 2, 0]);

  test.each([404, 403])("a voice the vendor answers %i for is replaced by the next native voice, not the last resort", async status => {
    const c = loadConfig({ ...SECRETS, ELEVENLABS_BASE_URL: `http://127.0.0.1:${port}`, VOICE_WOMAN_CALM_TR: "tr-woman", VOICE_WOMAN_CLEAR_TR: "tr-woman2" });
    mode = { kind: "byVoice", refuse: { "tr-woman": status }, chunks: [audio] };
    const lines: [string, Record<string, unknown>][] = [];
    const out = await drain(new ElevenLabsTts(c, fetch, (e, f) => lines.push([e, f])).synthesize(wc, sig()));
    expect(Buffer.concat(out)).toEqual(audio);
    expect(seen.map(s => s.url)).toEqual([path("tr-woman"), path("tr-woman2")]);
    expect(seen[1]!.body).toEqual(seen[0]!.body);
    expect(lines).toEqual([["tts_voice_fallback", { kind: "woman-calm", lang: "tr", status, tried: 2 }]]);
  });

  test("three refused in a row: the fourth is used and tried is 4; nothing but ids and numbers is logged", async () => {
    mode = { kind: "byVoice", refuse: { wc: 404, wx: 403, mc: 404 }, chunks: [audio] };
    const lines: [string, Record<string, unknown>][] = [];
    const out = await drain(new ElevenLabsTts(trAll(), fetch, (e, f) => lines.push([e, f])).synthesize(wc, sig()));
    expect(Buffer.concat(out)).toEqual(audio);
    expect(seen.map(s => s.url)).toEqual([path("wc"), path("wx"), path("mc"), path("mx")]);
    expect(lines).toEqual([["tts_voice_fallback", { kind: "woman-calm", lang: "tr", status: 404, tried: 4 }]]);
    expect(JSON.stringify(lines)).not.toContain("secret");
  });

  test("every candidate refused: TtsError with the last status, one request per distinct id, one log line", async () => {
    mode = { kind: "byVoice", refuse: { wc: 404, wx: 404, mc: 404, mx: 404, "calm-voice": 404, "clear-voice": 403 }, chunks: [audio] };
    const lines: [string, Record<string, unknown>][] = [];
    const e = await rejection(drain(new ElevenLabsTts(trAll(), fetch, (e, f) => lines.push([e, f])).synthesize(wc, sig())));
    expect(e).toMatchObject({ name: "TtsError", status: 403, message: "tts http 403" });
    expect(seen.map(s => s.url)).toEqual(["wc", "wx", "mc", "mx", "calm-voice", "clear-voice"].map(path));
    expect(lines).toEqual([["tts_voice_fallback", { kind: "woman-calm", lang: "tr", status: 404, tried: 6 }]]);
  });

  test("a 404 for the only candidates of a language is not repeated beyond the list, and a first voice that answers logs nothing", async () => {
    mode = { kind: "byVoice", refuse: { "calm-voice": 404, "clear-voice": 404 }, chunks: [] };
    const e1 = await rejection(drain(new ElevenLabsTts(cfg).synthesize({ text: "مرحبا.", lang: "ar", voice: "woman-calm", rate: 1 }, sig())));
    expect(e1).toMatchObject({ name: "TtsError", status: 404 });
    expect(requests).toBe(2);
    const lines: unknown[] = [];
    mode = { kind: "byVoice", refuse: {}, chunks: [audio] };
    await drain(new ElevenLabsTts(cfg, fetch, (e, f) => lines.push([e, f])).synthesize(req, sig()));
    expect(lines).toEqual([]);
  });

  test.each([500, 429])("a %i on the first candidate ends the request: no second request, no log line", async status => {
    mode = { kind: "byVoice", refuse: { wc: status }, chunks: [audio] };
    const lines: unknown[] = [];
    const e = await rejection(drain(new ElevenLabsTts(trAll(), fetch, (e, f) => lines.push([e, f])).synthesize(wc, sig())));
    expect(e).toMatchObject({ name: "TtsError", status, message: `tts http ${status}` });
    expect(requests).toBe(1);
    expect(lines).toEqual([]);
  });

  test("a 500 after a refusal also ends the request at once, and the log line is still written", async () => {
    mode = { kind: "byVoice", refuse: { wc: 404, wx: 500 }, chunks: [audio] };
    const lines: [string, Record<string, unknown>][] = [];
    const e = await rejection(drain(new ElevenLabsTts(trAll(), fetch, (e, f) => lines.push([e, f])).synthesize(wc, sig())));
    expect(e).toMatchObject({ name: "TtsError", status: 500 });
    expect(requests).toBe(2);
    expect(lines).toEqual([["tts_voice_fallback", { kind: "woman-calm", lang: "tr", status: 404, tried: 2 }]]);
  });

  test("a log function that throws does not turn a fall-back into a failure", async () => {
    mode = { kind: "byVoice", refuse: { wc: 404 }, chunks: [audio] };
    const out = await drain(new ElevenLabsTts(trAll(), fetch, () => { throw new Error("log is down"); }).synthesize(wc, sig()));
    expect(Buffer.concat(out)).toEqual(audio);
    expect(seen.map(s => s.url)).toEqual([path("wc"), path("wx")]);
  });

  test("an abort while the fall-back request is on its way ends quietly", async () => {
    // the per-language voice answers 404; the next candidate (the last resort here) is left hanging by the handler below
    const hangId = cfg.voiceCalmId;
    server.removeAllListeners("request");
    const handler = (req: http.IncomingMessage, res: http.ServerResponse): void => {
      requests++;
      const entry: Seen = { method: req.method, url: req.url, headers: req.headers, body: undefined, closed: false };
      seen.push(entry);
      res.on("close", () => { entry.closed = true; });
      req.resume();
      req.on("end", () => {
        if (entry.url?.includes("/tr-woman/")) { res.writeHead(404); res.end("{}"); return; }
        if (entry.url?.includes(`/${hangId}/`)) { res.writeHead(200); res.flushHeaders(); } // never ends
      });
    };
    server.on("request", handler);
    const ctl = new AbortController();
    const lines: unknown[] = [];
    const done = drain(new ElevenLabsTts(cfg, fetch, (e, f) => lines.push([e, f])).synthesize({ text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1 }, ctl.signal));
    await until(() => seen.length === 2);
    ctl.abort();
    expect(await done).toEqual([]);
    expect(lines).toEqual([["tts_voice_fallback", { kind: "woman-calm", lang: "tr", status: 404, tried: 2 }]]); // a voice had answered before the abort
    expect(seen.map(s => s.url)).toEqual([
      "/v1/text-to-speech/tr-woman/stream?output_format=pcm_24000",
      `/v1/text-to-speech/${hangId}/stream?output_format=pcm_24000`]);
    await until(() => seen[0]!.closed && seen[1]!.closed);
  });

  test("an abort between two attempts: no further request, no log line, no error", async () => {
    const ctl = new AbortController();
    server.removeAllListeners("request");
    server.on("request", (rq: http.IncomingMessage, res: http.ServerResponse) => {
      requests++;
      seen.push({ method: rq.method, url: rq.url, headers: rq.headers, body: undefined, closed: false });
      rq.resume();
      rq.on("end", () => { ctl.abort(); res.writeHead(404); res.end("{}"); }); // the caller gives up as the refusal arrives
    });
    const lines: unknown[] = [];
    const out = await drain(new ElevenLabsTts(trAll(), fetch, (e, f) => lines.push([e, f])).synthesize(wc, ctl.signal));
    expect(out).toEqual([]);
    await new Promise(r => setTimeout(r, 50));
    expect(requests).toBe(1);
    expect(lines).toEqual([]);
  });

  test("re-chunks odd-sized network chunks into even-length buffers, losing nothing", async () => {
    mode = { kind: "chunks", chunks: [Buffer.alloc(3, 1), Buffer.alloc(5, 2), Buffer.alloc(2, 3)] };
    const chunks = await drain(new ElevenLabsTts(cfg).synthesize(req, sig()));
    expect(chunks.every(c => c.length > 0 && c.length % 2 === 0)).toBe(true);
    const all = Buffer.concat(chunks);
    expect(all.length).toBe(10);
    expect([...all]).toEqual([1, 1, 1, 2, 2, 2, 2, 2, 3, 3]);
  });

  test("a trailing odd byte is dropped", async () => {
    mode = { kind: "chunks", chunks: [Buffer.alloc(4, 1), Buffer.alloc(3, 2)] };
    const all = Buffer.concat(await drain(new ElevenLabsTts(cfg).synthesize(req, sig())));
    expect(all.length).toBe(6);
  });

  test("HTTP 500 rejects with TtsError status 500 and no body in the message", async () => {
    mode = { kind: "status", status: 500 };
    const e = await rejection(drain(new ElevenLabsTts(cfg).synthesize(req, sig())));
    expect(e).toBeInstanceOf(TtsError);
    expect((e as TtsError).status).toBe(500);
    expect((e as TtsError).message).toBe("tts http 500");
  });

  test("a connection destroyed mid-stream rejects with TtsError and a cause", async () => {
    mode = { kind: "destroy", first: Buffer.alloc(4, 1) };
    const e = await rejection(drain(new ElevenLabsTts(cfg).synthesize(req, sig())));
    expect(e).toBeInstanceOf(TtsError);
    expect((e as TtsError).status).toBeUndefined();
    expect((e as TtsError).cause).toBeDefined();
  });

  test("a network error rejects with TtsError", async () => {
    const dead = loadConfig({ ...SECRETS, ELEVENLABS_BASE_URL: "http://127.0.0.1:1" });
    const e = await rejection(drain(new ElevenLabsTts(dead).synthesize(req, sig())));
    expect(e).toBeInstanceOf(TtsError);
    expect((e as TtsError).cause).toBeDefined();
  });

  test("abort mid-stream ends quietly and the server sees the connection close", async () => {
    mode = { kind: "hang", first: Buffer.alloc(4, 1) };
    const ctl = new AbortController();
    const got: Buffer[] = [];
    for await (const c of new ElevenLabsTts(cfg).synthesize(req, ctl.signal)) {
      got.push(c);
      ctl.abort();
    }
    expect(got.length).toBe(1);
    await until(() => seen[0]!.closed);
  });

  test("abort while waiting for the response ends quietly", async () => {
    mode = { kind: "hang" };
    const ctl = new AbortController();
    setTimeout(() => ctl.abort(), 50);
    expect(await drain(new ElevenLabsTts(cfg).synthesize(req, ctl.signal))).toEqual([]);
    await until(() => seen[0]!.closed);
  });

  test("breaking out of the loop early closes the request", async () => {
    mode = { kind: "hang", first: Buffer.alloc(4, 1) };
    for await (const _ of new ElevenLabsTts(cfg).synthesize(req, sig())) break;
    await until(() => seen[0]!.closed);
  });

  test("an already-aborted signal makes no request", async () => {
    const ctl = new AbortController();
    ctl.abort();
    expect(await drain(new ElevenLabsTts(cfg).synthesize(req, ctl.signal))).toEqual([]);
    expect(requests).toBe(0);
  });
});

describe("SilentTts", () => {
  test("produces round(len * msPerChar * 24) samples in even 4800-byte chunks", async () => {
    const chunks = await drain(new SilentTts(60).synthesize({ ...req, text: "x".repeat(10) }, sig()));
    const total = Buffer.concat(chunks);
    expect(total.length).toBe(10 * 60 * 24 * 2);
    expect(chunks.map(c => c.length)).toEqual([4800, 4800, 4800, 4800, 4800, 4800]);
    expect(chunks.every(c => c.length % 2 === 0 && c.length <= 4800)).toBe(true);
    expect(total.every(b => b === 0)).toBe(true);
  });

  test("last chunk is shorter, and abort stops it", async () => {
    const chunks = await drain(new SilentTts(1).synthesize({ ...req, text: "x".repeat(250) }, sig()));
    // 250 chars * 1 ms * 24 = 6000 samples = 12000 bytes
    expect(chunks.map(c => c.length)).toEqual([4800, 4800, 2400]);
    const ctl = new AbortController();
    const out: Buffer[] = [];
    for await (const c of new SilentTts(60).synthesize(req, ctl.signal)) { out.push(c); ctl.abort(); }
    expect(out.length).toBe(1);
  });
});

describe("ScriptedTts", () => {
  test("is SilentTts audio for unscripted texts and records every request", async () => {
    const tts = new ScriptedTts();
    const chunks = await drain(tts.synthesize({ ...req, text: "x".repeat(10), previousText: "y" }, sig()));
    expect(Buffer.concat(chunks).length).toBe(10 * 60 * 24 * 2);
    expect(tts.requests).toEqual([{ ...req, text: "x".repeat(10), previousText: "y" }]);
  });

  test("throws TtsError before any audio, or after the scripted number of chunks", async () => {
    const tts = new ScriptedTts({ before: 0, after: 1, late: 99 });
    const before: Buffer[] = [];
    const e1 = await rejection((async () => { for await (const c of tts.synthesize({ ...req, text: "before" }, sig())) before.push(c); })());
    expect(e1).toBeInstanceOf(TtsError);
    expect(before).toEqual([]);
    const after: Buffer[] = [];
    const e2 = await rejection((async () => { for await (const c of tts.synthesize({ ...req, text: "after" }, sig())) after.push(c); })());
    expect(e2).toBeInstanceOf(TtsError);
    expect(after.length).toBe(1);
    const late: Buffer[] = [];
    const e3 = await rejection((async () => { for await (const c of tts.synthesize({ ...req, text: "late" }, sig())) late.push(c); })());
    expect(e3).toBeInstanceOf(TtsError);
    expect(Buffer.concat(late).length).toBe(4 * 60 * 24 * 2);
  });

  test("an aborted request ends quietly instead of failing", async () => {
    const tts = new ScriptedTts({ before: 0 });
    const ctl = new AbortController();
    ctl.abort();
    expect(await drain(tts.synthesize({ ...req, text: "before" }, ctl.signal))).toEqual([]);
  });
});
