import WebSocket from "ws";
import type { Config } from "../config.js";
import type { Lang } from "../protocol.js";
import { speechSpan } from "./speech-span.js";
import { MAX_STT_SEND_BUFFER, SttError, type SttFactory, type SttStream, type SttToken } from "./types.js";

/** PCM s16le, 16 kHz, mono: 32 000 bytes a second. */
const BYTES_PER_SECOND = 32_000;

// ---------------------------------------------------------------------------------------------
// The address (R83)
// ---------------------------------------------------------------------------------------------

/** The realtime endpoint with its eight query values. The key goes in a header, never here. */
export function elevenLabsSttUrl(cfg: Config, languages: [Lang, Lang]): string {
  const url = new URL(`${cfg.elevenLabsBaseUrl}/v1/speech-to-text/realtime`);
  if (url.protocol === "https:") url.protocol = "wss:";
  else if (url.protocol === "http:") url.protocol = "ws:";
  url.search = new URLSearchParams([
    ["model_id", cfg.elevenLabsSttModel],
    ["audio_format", "pcm_16000"],
    ["commit_strategy", "vad"],
    ["vad_silence_threshold_secs", String(cfg.sttSilenceMs / 1000)],
    ["include_timestamps", "true"],
    ["language_code", languages[0]],
    ["secondary_languages", languages[1]],
    ["multilang_mode", "true"],
  ]).toString();
  return url.toString();
}

// ---------------------------------------------------------------------------------------------
// Tokens (R87)
// ---------------------------------------------------------------------------------------------

const ARABIC_LETTER = /(?=\p{L})\p{Script=Arabic}/u;
const LATIN_LETTER = /(?=\p{L})\p{Script=Latin}/u;
const ENDPOINT: SttToken = { text: "", isFinal: true, endpoint: true };

/**
 * The language of a word by its script: the vendor's own language code is null or wrong.
 * Arabic letters only → "ar"; Latin letters only → the pair's other language. Otherwise none.
 */
function scriptLanguage(word: string, languages: [Lang, Lang]): Lang | undefined {
  const arabic = ARABIC_LETTER.test(word);
  const latin = LATIN_LETTER.test(word);
  if (arabic && !latin) return languages.includes("ar") ? "ar" : undefined;
  if (latin && !arabic) {
    if (languages[0] === "ar" && languages[1] !== "ar") return languages[1];
    if (languages[1] === "ar" && languages[0] !== "ar") return languages[0];
  }
  return undefined;
}

function wordToken(text: string, isFinal: boolean, languages: [Lang, Lang]): SttToken {
  const token: SttToken = { text, isFinal };
  const language = scriptLanguage(text, languages);
  if (language !== undefined) token.language = language;
  return token;
}

/** Whitespace-split words, the first bare and the rest with one leading space. */
export function textTokens(text: unknown, isFinal: boolean, languages: [Lang, Lang]): SttToken[] {
  const trimmed = typeof text === "string" ? text.trim() : "";
  if (trimmed === "") return [];
  return trimmed.split(/\s+/u).map((word, i) => wordToken((i === 0 ? "" : " ") + word, isFinal, languages));
}

interface Commit {
  /** Finals then the endpoint; the endpoint alone for an empty commit. */
  tokens: SttToken[];
  empty: boolean;
  /** Seconds on the link's audio clock where the last word ended, when the vendor gave it. */
  lastWordEnd?: number;
}

export function parseCommit(msg: Record<string, unknown>, languages: [Lang, Lang]): Commit {
  const finals: SttToken[] = [];
  let lastWordEnd: number | undefined;
  let space = "";
  const words = Array.isArray(msg["words"]) ? (msg["words"] as unknown[]) : [];
  for (const raw of words) {
    if (raw === null || typeof raw !== "object") continue;
    const item = raw as Record<string, unknown>;
    if (item["type"] === "spacing") { space = " "; continue; }
    if (item["type"] !== "word") continue;
    const end = item["end"];
    lastWordEnd = typeof end === "number" && Number.isFinite(end) && end >= 0 ? end : undefined;
    // A word with no text gives no token (an empty final would carry nothing).
    if (typeof item["text"] !== "string" || item["text"] === "") continue;
    const token = wordToken(space + item["text"], true, languages);
    const logprob = item["logprob"];
    if (typeof logprob === "number" && Number.isFinite(logprob)) token.confidence = Math.min(1, Math.exp(logprob));
    finals.push(token);
    space = "";
  }
  if (finals.length === 0) finals.push(...textTokens(msg["text"], true, languages));
  const out: Commit = { tokens: [...finals, ENDPOINT], empty: finals.length === 0 };
  if (lastWordEnd !== undefined) out.lastWordEnd = lastWordEnd;
  return out;
}

/** A vendor error message. The vendor's text goes in `detail`, never in the message. */
function vendorError(msg: Record<string, unknown>): SttError {
  const type = msg["message_type"];
  const code = typeof type === "string" && /^[a-z_]{1,40}$/.test(type) ? type : "error";
  const error = msg["error"];
  return typeof error === "string"
    ? new SttError(`stt error ${code}`, { code, detail: error.slice(0, 300) })
    : new SttError(`stt error ${code}`, { code });
}

// ---------------------------------------------------------------------------------------------
// One vendor connection: a "link" (R83)
// ---------------------------------------------------------------------------------------------

interface LinkEvents {
  /** session_started arrived: the link takes audio from now on. */
  open(link: Link): void;
  partial(link: Link, tokens: SttToken[]): void;
  commit(link: Link, commit: Commit): void;
  /** Called at most once, and never after the adapter finished the link itself. */
  fail(link: Link, err: SttError): void;
}

/** The last 256 000 bytes (8 s) sent on a link, kept for the second try. */
const RING_BYTES = 256_000;
/** The replay after a rotation takes at most the last 64 000 bytes (2 s) of them. */
const MAX_REPLAY_BYTES = 64_000;

/**
 * One WebSocket to the vendor. It opens, parses what the vendor sends, sends audio, and keeps the
 * link's audio clock (every PCM byte sent on it) with a ring of the latest bytes. It knows nothing
 * of the other links: the stream decides what each event means.
 */
class Link {
  private state: "opening" | "open" | "done" = "opening";
  private readonly ws: WebSocket;
  private timer: NodeJS.Timeout | undefined;
  /** PCM bytes sent on this link: its audio clock. */
  private clock = 0;
  private ring: { at: number; pcm: Buffer }[] = [];
  private ringBytes = 0;
  /** Resolves when the socket is closed, whoever closed it. */
  readonly gone: Promise<void>;

  constructor(cfg: Config, private readonly languages: [Lang, Lang], connectTimeoutMs: number, private readonly on: LinkEvents) {
    this.ws = new WebSocket(elevenLabsSttUrl(cfg, languages), { headers: { "xi-api-key": cfg.elevenLabsApiKey } });
    this.gone = new Promise(r => this.ws.once("close", () => r()));
    this.timer = setTimeout(() => this.fail(new SttError("stt connect timeout")), connectTimeoutMs);
    this.ws.on("unexpected-response", (_req, res) => {
      res.resume();
      this.fail(new SttError(`stt http ${res.statusCode ?? 0}`, { status: res.statusCode ?? 0 }));
    });
    this.ws.on("error", err => this.fail(this.state === "opening"
      ? new SttError("stt connect failed", { cause: err })
      : new SttError("stt closed 1006", { code: "closed", closeCode: 1006 })));
    this.ws.on("close", code => this.fail(this.state === "opening"
      ? new SttError("stt connect failed")
      : new SttError(`stt closed ${code}`, { code: "closed", closeCode: code })));
    this.ws.on("message", (data, isBinary) => this.onMessage(data, isBinary));
  }

  /** The link failed, or the adapter ended it: nothing more from it is used. */
  get finished(): boolean { return this.state === "done"; }

  private onMessage(data: WebSocket.RawData, isBinary: boolean): void {
    if (this.state === "done") return;
    let msg: Record<string, unknown>;
    try {
      if (isBinary) throw new Error("binary");
      const parsed: unknown = JSON.parse(data.toString());
      if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("not an object");
      msg = parsed as Record<string, unknown>;
    } catch {
      this.fail(new SttError("stt bad frame", { code: "bad_frame" }));
      return;
    }
    switch (msg["message_type"]) {
      case "session_started":
        if (this.state !== "opening") return;
        this.state = "open";
        clearTimeout(this.timer);
        this.on.open(this);
        return;
      case "partial_transcript":
        if (this.state === "open") this.on.partial(this, textTokens(msg["text"], false, this.languages));
        return;
      case "committed_transcript_with_timestamps":
        if (this.state === "open") this.on.commit(this, parseCommit(msg, this.languages));
        return;
      case "committed_transcript":
        return; // the same commit again, without timestamps
      default:
        if ("error" in msg) this.fail(vendorError(msg));
    }
  }

  /** Sends PCM as one audio message; it counts on the clock and goes into the ring. */
  send(pcm: Buffer, commit = false): void {
    if (this.state !== "open") return;
    if (this.ws.bufferedAmount > MAX_STT_SEND_BUFFER) {
      this.fail(new SttError("stt send buffer full", { code: "send_buffer" }));
      return;
    }
    try {
      this.ws.send(JSON.stringify({ message_type: "input_audio_chunk", audio_base_64: pcm.toString("base64"), commit, sample_rate: 16000 }));
    } catch { /* the socket is failing; its close event reports it */ }
    this.ring.push({ at: this.clock, pcm });
    this.clock += pcm.length;
    this.ringBytes += pcm.length;
    while (this.ringBytes > RING_BYTES) {
      const first = this.ring[0]!;
      const excess = this.ringBytes - RING_BYTES;
      if (first.pcm.length <= excess) {
        this.ring.shift();
        this.ringBytes -= first.pcm.length;
      } else {
        this.ring[0] = { at: first.at + excess, pcm: first.pcm.subarray(excess) };
        this.ringBytes -= excess;
      }
    }
  }

  /**
   * The bytes in the ring at or after the last word's end: what the next link must hear again.
   * The last 2 s when that end is older than that; nothing without an end or past the clock.
   */
  replayAfter(lastWordEnd: number | undefined): Buffer {
    if (lastWordEnd === undefined) return Buffer.alloc(0);
    const from = Math.max(Math.floor(lastWordEnd * (BYTES_PER_SECOND / 2)) * 2, this.clock - MAX_REPLAY_BYTES);
    if (from >= this.clock) return Buffer.alloc(0);
    const parts: Buffer[] = [];
    for (const { at, pcm } of this.ring) {
      if (at + pcm.length <= from) continue;
      parts.push(at >= from ? pcm : pcm.subarray(from - at));
    }
    return Buffer.concat(parts);
  }

  /** The ring's bytes in order: the last 8 s this link was sent. */
  heard(): Buffer { return Buffer.concat(this.ring.map(r => r.pcm)); }

  /** The adapter ends the link: close 1000; nothing more is sent, and nothing more from it is used. */
  finish(): void {
    if (this.state === "done") return;
    this.state = "done";
    clearTimeout(this.timer);
    this.ring = [];
    this.ringBytes = 0;
    this.ws.on("error", () => {});
    try {
      if (this.ws.readyState === WebSocket.CONNECTING) this.ws.terminate();
      else this.ws.close(1000);
    } catch { /* already gone */ }
  }

  /** Drops the socket at once. */
  terminate(): void {
    this.finish();
    try { this.ws.terminate(); } catch { /* already gone */ }
  }

  private fail(err: SttError): void {
    if (this.state === "done") return;
    this.terminate();
    this.on.fail(this, err);
  }
}

// ---------------------------------------------------------------------------------------------
// The stream: a new link per utterance (R83, R84, R86, R90)
// ---------------------------------------------------------------------------------------------

export function elevenLabsSttFactory(
  cfg: Config,
  opts: { connectTimeoutMs?: number; closeTimeoutMs?: number; finalizeTimeoutMs?: number; secondTryTimeoutMs?: number } = {},
): SttFactory {
  const timing = {
    connectTimeoutMs: opts.connectTimeoutMs ?? 5000,
    closeTimeoutMs: opts.closeTimeoutMs ?? 2000,
    finalizeTimeoutMs: opts.finalizeTimeoutMs ?? 2000,
    secondTryTimeoutMs: opts.secondTryTimeoutMs ?? 4000,
  };
  return ({ languages }) => new Promise<SttStream>((resolve, reject) => {
    new ElevenLabsStream(cfg, [languages[0], languages[1]], timing, resolve, reject);
  });
}

/** The pending queue's bound: 5 s of audio. */
const MAX_PENDING_BYTES = 160_000;
/** The largest audio message when the pending queue goes up to a new link. */
const MAX_MESSAGE_BYTES = 32_000;
/** finalize(): 0.4 s of zero PCM with "commit":true. Less than 0.3 s of audio is throttled, and the vendor then closes. */
const FINALIZE_PADDING = Buffer.alloc(12_800);
/** Newer speech handed to the microphone's new link waits in pieces of 0.2 s. */
const LATER_PIECE_BYTES = 6_400;
/** keepAlive(): 0.1 s of zero PCM. The vendor closes a link that receives nothing for ~15 s. */
const KEEPALIVE_PADDING = Buffer.alloc(3_200);

/** Speech sent once more on a new link because its own link answered it with an empty commit. */
interface SecondTry {
  /** What the new link hears, before the padding. */
  again: Buffer;
  startedAt: number;
  timer: NodeJS.Timeout;
}

/** A link as the stream sees it: whether it still owes a commit, and the token lists it is holding back. */
interface Slot {
  /** Replaced by a new link when the slot gets its second try. */
  link: Link;
  /** Retiring after a finalize, or on its second try: its next commit is its last. */
  owesCommit: boolean;
  /** The link showed a non-empty partial since its last commit. */
  spoke: boolean;
  /** Set once, when the second try starts: a slot gets only one. */
  secondTry?: SecondTry;
  finalizeTimer?: NodeJS.Timeout;
  /** Lists that wait for an older retiring link's commit (R84 step 6). */
  held: SttToken[][];
}

/**
 * The session's one stream, over a new vendor link per utterance. At any moment there is either
 * one CURRENT link (open, taking audio) or one link being OPENED, plus any RETIRING links that each
 * owe one last commit (a link on its second try is one of them). `slots` lists every link whose
 * token lists still matter, oldest first: a list is delivered at once unless an older slot still
 * owes its commit, and is held until then.
 */
class ElevenLabsStream implements SttStream, LinkEvents {
  private tokensCb?: (tokens: SttToken[]) => void;
  private errorCb?: (e: Error) => void;
  private noteCb?: (event: string, fields: Record<string, string | number | boolean>) => void;
  /** True once the factory resolved: a failure before it rejects the factory instead. */
  private started = false;
  /** After the one failure, or close(): every call is a no-op and no callback fires. */
  private ended = false;
  /** R96: the failure that came after the factory resolved but before onError; delivered by onError. */
  private unheard?: SttError;
  private closing?: Promise<void>;
  private slots: Slot[] = [];
  private current?: Slot;
  private opening?: Slot;
  /** The current link heard audio since its last commit (keepalives do not count). */
  private dirty = false;
  private pending: Buffer[] = [];
  private pendingBytes = 0;
  /** A finalize() that came while a link opened with audio pending: applied once that audio is sent. */
  private finalizeWaiting = false;
  /** Every socket not yet closed, finished links included, so close() can wait for them. */
  private readonly sockets = new Set<Link>();
  /**
   * The silence sent after a second try's speech, after which the vendor commits by itself: 0.6 s more than
   * the silence it waits for, and 1 s at least.
   */
  private readonly secondTryPadding: Buffer;

  constructor(
    private readonly cfg: Config,
    private readonly languages: [Lang, Lang],
    private readonly timing: { connectTimeoutMs: number; closeTimeoutMs: number; finalizeTimeoutMs: number; secondTryTimeoutMs: number },
    private readonly resolve: (s: SttStream) => void,
    private readonly reject: (e: Error) => void,
  ) {
    this.secondTryPadding = Buffer.alloc(Math.max(1000, cfg.sttSilenceMs + 600) * (BYTES_PER_SECOND / 1000));
    this.openLink();
  }

  // -- the session's side ---------------------------------------------------------------------

  sendAudio(pcm: Buffer): void {
    if (this.ended || pcm.length === 0) return;
    if (this.current !== undefined) {
      this.current.link.send(pcm);
      this.dirty = true;
      return;
    }
    this.pending.push(pcm);
    this.pendingBytes += pcm.length;
    while (this.pendingBytes > MAX_PENDING_BYTES) this.pendingBytes -= this.pending.shift()?.length ?? 0;
  }

  /**
   * R86: ends what is being heard now. The current link, if it heard audio, is asked for its commit
   * with padding and retires; the next utterance goes to a new link. Never a bare "commit":true.
   */
  finalize(): void {
    if (this.ended) return;
    const slot = this.current;
    if (slot === undefined) {
      if (this.opening !== undefined && this.pendingBytes > 0) this.finalizeWaiting = true;
      return;
    }
    if (!this.dirty) return;
    slot.link.send(FINALIZE_PADDING, true);
    slot.owesCommit = true;
    slot.finalizeTimer = setTimeout(
      () => this.failStream(new SttError("stt finalize timeout", { code: "finalize_timeout" })), this.timing.finalizeTimeoutMs);
    this.current = undefined;
    this.dirty = false;
    this.openLink();
  }

  keepAlive(): void {
    if (!this.ended) this.current?.link.send(KEEPALIVE_PADDING);
  }

  // -- the links' side ------------------------------------------------------------------------

  open(link: Link): void {
    const second = this.slotOf(link)?.secondTry;
    if (second !== undefined) {
      this.sendAll(link, Buffer.concat([second.again, this.secondTryPadding]));
      return;
    }
    if (this.ended || this.opening?.link !== link) return;
    const slot = this.opening;
    this.opening = undefined;
    this.current = slot;
    const queued = Buffer.concat(this.pending);
    this.pending = [];
    this.pendingBytes = 0;
    this.sendAll(link, queued);
    this.dirty = queued.length > 0;
    if (!this.started) {
      this.started = true;
      this.resolve(this);
    }
    if (this.finalizeWaiting) {
      this.finalizeWaiting = false;
      this.finalize();
    }
  }

  partial(link: Link, tokens: SttToken[]): void {
    const slot = this.slotOf(link);
    if (slot === undefined) return;
    if (tokens.length > 0) slot.spoke = true;
    // A new link's first partial can be empty. On a second try it would withdraw the utterance that waits for this link's commit.
    else if (slot.secondTry !== undefined) return;
    this.deliver(slot, tokens);
  }

  commit(link: Link, c: Commit): void {
    const slot = this.slotOf(link);
    if (slot === undefined) return;
    const { spoke } = slot;
    slot.spoke = false;
    if (c.empty && spoke) {
      const second = this.tryAgain(slot);
      if (second === "started") return;
      this.noteCb?.("stt_empty_commit", { tried: false, reason: second });
    }
    if (slot.owesCommit) {
      // A retiring link's first commit after its finalize, empty or not, is its last.
      // So is the first commit of a second try.
      clearTimeout(slot.finalizeTimer);
      this.endSecondTry(slot, c.empty ? "empty" : "text");
      slot.owesCommit = false;
      this.deliver(slot, c.tokens);
      link.finish();
      this.drain();
      return;
    }
    if (slot !== this.current) return;
    this.deliver(slot, c.tokens);
    // The listener may have closed the stream (a session can end while handling these tokens).
    if (this.ended) return;
    if (c.empty) {
      this.dirty = false;
      return;
    }
    // R85: rotation happens only on the vendor's own commit, after a pause or at its own ~35 s
    // limit. The adapter never asks for a commit in the middle of speech (that damages words) and
    // never cuts by time: MAX_UTTERANCE_MS does not bound an utterance on this vendor.
    // The next link starts from the audio right after the last committed word.
    const replay = link.replayAfter(c.lastWordEnd);
    link.finish();
    this.current = undefined;
    this.dirty = false;
    this.pending = replay.length > 0 ? [replay] : [];
    this.pendingBytes = replay.length;
    this.prune();
    this.openLink();
  }

  fail(link: Link, err: SttError): void {
    const slot = this.slotOf(link);
    if (slot?.secondTry !== undefined) this.giveUp(slot, "failed");
    else this.failStream(err);
  }

  // -- inside ---------------------------------------------------------------------------------

  private newLink(): Link {
    const link = new Link(this.cfg, this.languages, this.timing.connectTimeoutMs, this);
    this.sockets.add(link);
    void link.gone.then(() => this.sockets.delete(link));
    return link;
  }

  /** Opens the microphone's next link. */
  private openLink(): void {
    const slot: Slot = { link: this.newLink(), owesCommit: false, spoke: false, held: [] };
    this.slots.push(slot);
    this.opening = slot;
  }

  private sendAll(link: Link, pcm: Buffer): void {
    for (let at = 0; at < pcm.length; at += MAX_MESSAGE_BYTES) link.send(pcm.subarray(at, at + MAX_MESSAGE_BYTES));
  }

  /**
   * The vendor can show the right words and then commit nothing; the same speech on a new link almost
   * always gives them. So the slot, in its place, gets a new link that hears the speech once more and
   * owes its commit. When there is nothing to try, the reason: the empty commit then stands.
   */
  private tryAgain(slot: Slot): "started" | "off" | "already_tried" | "no_speech" | "still_running" {
    if (this.cfg.sttSecondTry === "off") return "off";
    if (slot.secondTry !== undefined) return "already_tried";
    const heard = slot.link.heard();
    // A finalize ended a retiring link's speech, however little silence the link heard after it: it is
    // judged with the padding that will follow it, so nothing in it counts as newer speech.
    const span = speechSpan(slot.owesCommit ? Buffer.concat([heard, this.secondTryPadding]) : heard);
    if (typeof span === "string") return span;
    const again = slot.owesCommit ? span.again.subarray(0, -this.secondTryPadding.length) : span.again;
    clearTimeout(slot.finalizeTimer);
    slot.link.finish();
    slot.link = this.newLink();
    slot.owesCommit = true;
    slot.secondTry = {
      again,
      startedAt: performance.now(),
      timer: setTimeout(() => this.giveUp(slot, "timeout"), this.timing.secondTryTimeoutMs),
    };
    if (slot === this.current) {
      // The microphone goes on with a link of its own, which starts with speech newer than the commit: what the
      // pending queue can hold of it, in pieces, so that the queue's bound takes the oldest of it and never all of it.
      this.current = undefined;
      this.dirty = false;
      const later = span.later.subarray(Math.max(0, span.later.length - MAX_PENDING_BYTES));
      this.pending = [];
      for (let at = 0; at < later.length; at += LATER_PIECE_BYTES) this.pending.push(later.subarray(at, at + LATER_PIECE_BYTES));
      this.pendingBytes = later.length;
      this.openLink();
    }
    return "started";
  }

  /** Stops the second try's timer and notes how it went; nothing for a slot that had none. */
  private endSecondTry(slot: Slot, result: "text" | "empty" | "timeout" | "failed"): void {
    const second = slot.secondTry;
    if (second === undefined) return;
    clearTimeout(second.timer);
    this.noteCb?.("stt_second_try", { ms: Math.round(performance.now() - second.startedAt), bytes: second.again.length, result });
  }

  /** A second try without an answer never fails the stream: the empty commit it replaced is delivered. */
  private giveUp(slot: Slot, result: "timeout" | "failed"): void {
    this.endSecondTry(slot, result);
    slot.owesCommit = false;
    slot.link.terminate();
    this.deliver(slot, [ENDPOINT]);
    this.drain();
  }

  private slotOf(link: Link): Slot | undefined {
    return this.ended ? undefined : this.slots.find(s => s.link === link);
  }

  /** R84 step 6: a list waits while any older link still owes its commit. */
  private deliver(slot: Slot, tokens: SttToken[]): void {
    const i = this.slots.indexOf(slot);
    if (this.slots.slice(0, i).some(s => s.owesCommit)) slot.held.push(tokens);
    else this.tokensCb?.(tokens);
  }

  /** After a retiring link's commit: hand over what newer links held, up to the next link that owes a commit. */
  private drain(): void {
    for (const slot of this.slots) {
      for (const tokens of slot.held.splice(0)) {
        if (this.ended) return;
        this.tokensCb?.(tokens);
      }
      if (slot.owesCommit) break;
    }
    this.prune();
  }

  /** Forgets finished links that hold nothing back. */
  private prune(): void {
    this.slots = this.slots.filter(s => !s.link.finished || s.owesCommit || s.held.length > 0);
  }

  private failStream(err: SttError): void {
    if (this.ended) return;
    this.end();
    for (const link of this.sockets) link.terminate();
    if (!this.started) this.reject(err);
    else if (this.errorCb !== undefined) this.errorCb(err);
    else this.unheard = err;
  }

  /** Stops everything but the sockets: timers, queues and held lists. */
  private end(): void {
    this.ended = true;
    for (const slot of this.slots) {
      clearTimeout(slot.finalizeTimer);
      clearTimeout(slot.secondTry?.timer);
    }
    this.slots = [];
    this.current = undefined;
    this.opening = undefined;
    this.pending = [];
    this.pendingBytes = 0;
    this.finalizeWaiting = false;
  }

  close(): Promise<void> {
    this.closing ??= this.doClose();
    return this.closing;
  }

  private async doClose(): Promise<void> {
    this.end();
    const links = [...this.sockets];
    for (const link of links) link.finish();
    let timer: NodeJS.Timeout | undefined;
    await Promise.race([Promise.all(links.map(l => l.gone)), new Promise<void>(r => { timer = setTimeout(r, this.timing.closeTimeoutMs); })]);
    clearTimeout(timer);
    for (const link of links) link.terminate();
  }

  onTokens(cb: (tokens: SttToken[]) => void): void { this.tokensCb = cb; }
  onNote(cb: (event: string, fields: Record<string, string | number | boolean>) => void): void { this.noteCb = cb; }
  onError(cb: (e: Error) => void): void {
    this.errorCb = cb;
    const err = this.unheard;
    if (err === undefined) return;
    this.unheard = undefined;
    // R96: once, on a microtask, and not after close().
    queueMicrotask(() => { if (this.closing === undefined) this.errorCb?.(err); });
  }
}
