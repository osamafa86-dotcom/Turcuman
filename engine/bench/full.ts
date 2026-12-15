import { readdirSync, readFileSync } from "node:fs";
import { extname, join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import type { Config } from "../src/config.js";
import type { Lang, ServerMsg } from "../src/protocol.js";
import { Session } from "../src/session/session.js";
import type { SttFactory, SttStream, SttToken } from "../src/stt/types.js";
import type { AlternativesProvider, Translator } from "../src/translate/types.js";
import type { Tts } from "../src/tts/types.js";
import { candidateConfig, type Candidate } from "./args.js";
import {
  errorsCheck, sonioxAcceptsConfig, sonioxConfidence, sonioxFinalizeEndpoint, sonioxLanguages, sonioxNewestModel,
  type Check, type ErrorRecord,
} from "./checks.js";
import { countingSttFactory, type CostGuard } from "./cost.js";
import type { Row, StageResult } from "./report.js";

// Stage "full" (12b): recorded speech through the real Session with the real recogniser. Built in
// 12a as a skeleton; it opens Soniox, so it runs only with --stage full on the deployed host.

export const SAMPLE_RATE = 16000;
export const BYTES_PER_SECOND = 32000; // 16 kHz s16le mono
/** 40 ms of audio, as the apps send it. */
export const FRAME_BYTES = 1280;
export const FRAME_MS = 40;

export interface Clip {
  name: string;
  /** The language spoken, from the file name: `ar-…`, `tr-…`, `en-…`. */
  lang?: Lang;
  /** The other side of the conversation for an Arabic clip, from `ar-tr-…` / `ar-en-…` (default tr). */
  guest: Lang;
  pcm: Buffer;
  seconds: number;
}

/** The PCM samples of a 16 kHz, 16-bit, mono PCM WAV file; throws naming what is wrong. */
export function parseWav(buf: Buffer): Buffer {
  if (buf.length < 12 || buf.toString("ascii", 0, 4) !== "RIFF" || buf.toString("ascii", 8, 12) !== "WAVE") {
    throw new Error("not a RIFF/WAVE file");
  }
  let fmt: { format: number; channels: number; rate: number; bits: number } | undefined;
  let data: Buffer | undefined;
  for (let pos = 12; pos + 8 <= buf.length;) {
    const id = buf.toString("ascii", pos, pos + 4);
    const size = buf.readUInt32LE(pos + 4);
    const body = pos + 8;
    if (id === "fmt ") {
      if (size < 16 || body + 16 > buf.length) throw new Error("short fmt chunk");
      fmt = { format: buf.readUInt16LE(body), channels: buf.readUInt16LE(body + 2), rate: buf.readUInt32LE(body + 4), bits: buf.readUInt16LE(body + 14) };
    } else if (id === "data") {
      data = buf.subarray(body, Math.min(buf.length, body + size));
    }
    pos = body + size + (size % 2); // chunks are padded to an even size
  }
  if (fmt === undefined) throw new Error("no fmt chunk");
  if (data === undefined) throw new Error("no data chunk");
  if (fmt.format !== 1 && fmt.format !== 0xfffe) throw new Error(`audio format ${fmt.format}, expected PCM`);
  if (fmt.channels !== 1) throw new Error(`${fmt.channels} channels, expected mono`);
  if (fmt.rate !== SAMPLE_RATE) throw new Error(`${fmt.rate} Hz, expected ${SAMPLE_RATE}`);
  if (fmt.bits !== 16) throw new Error(`${fmt.bits}-bit samples, expected 16`);
  return data.length % 2 === 0 ? data : data.subarray(0, data.length - 1);
}

export function clipLang(name: string): Lang | undefined {
  return (/^(ar|tr|en)(?![a-z])/i.exec(name)?.[1]?.toLowerCase() as Lang | undefined);
}

function clipGuest(name: string, lang: Lang | undefined): Lang {
  if (lang === "tr" || lang === "en") return lang;
  const g = /^ar[-_](tr|en)(?![a-z])/i.exec(name)?.[1]?.toLowerCase();
  return g === "en" ? "en" : "tr";
}

/** The .wav (16 kHz s16le mono) and .pcm (raw, same format) files of `dir`, by name. */
export function loadClips(dir: string, limit?: number): Clip[] {
  const names = readdirSync(dir).filter(f => [".wav", ".pcm"].includes(extname(f).toLowerCase())).sort();
  if (names.length === 0) throw new Error(`no .wav or .pcm clip in ${dir}`);
  return names.slice(0, limit).map(name => {
    const buf = readFileSync(join(dir, name));
    let pcm: Buffer;
    try {
      if (extname(name).toLowerCase() === ".wav") pcm = parseWav(buf);
      else if (buf.length % 2 !== 0) throw new Error("odd byte length: not 16-bit PCM");
      else pcm = buf;
    } catch (e) {
      throw new Error(`${name}: ${e instanceof Error ? e.message : String(e)}`);
    }
    const lang = clipLang(name);
    const clip: Clip = { name, guest: clipGuest(name, lang), pcm, seconds: pcm.length / BYTES_PER_SECOND };
    if (lang !== undefined) clip.lang = lang;
    return clip;
  });
}

/** Sends `pcm` in 40 ms frames, `paceMs` apart (40: real time; 0: as fast as the loop allows). */
export async function feedPcm(pcm: Buffer, send: (frame: Buffer) => void, paceMs: number, stop?: () => boolean): Promise<void> {
  const start = Date.now();
  for (let i = 0, off = 0; off < pcm.length; i++, off += FRAME_BYTES) {
    if (stop?.() === true) return;
    send(pcm.subarray(off, off + FRAME_BYTES));
    await sleep(paceMs > 0 ? Math.max(0, start + (i + 1) * paceMs - Date.now()) : 0);
  }
}

// ---------------------------------------------------------------------------------------------
// Soniox contract (plan Task 12 Step 1): one clip straight through the adapter.
// ---------------------------------------------------------------------------------------------

export interface SonioxRun { openError?: Error; streamError?: Error; tokens: SttToken[]; afterFinalize: SttToken[] }

/** Opens a stream with the Task 9 config, sends the clip, then `finalize` and waits for an endpoint token. */
export async function sonioxContractRun(factory: SttFactory, clip: Clip, o: { paceMs: number; endpointWaitMs: number }): Promise<SonioxRun> {
  const run: SonioxRun = { tokens: [], afterFinalize: [] };
  let stream: SttStream;
  try {
    stream = await factory({ languages: ["ar", clip.guest] });
  } catch (e) {
    run.openError = e instanceof Error ? e : new Error(String(e));
    return run;
  }
  let finalized = false;
  let ended!: () => void;
  const endpoint = new Promise<void>(r => { ended = r; });
  stream.onTokens(tokens => {
    run.tokens.push(...tokens);
    if (!finalized) return;
    run.afterFinalize.push(...tokens);
    if (tokens.some(t => t.endpoint === true)) ended();
  });
  stream.onError(e => { run.streamError ??= e; ended(); });
  await feedPcm(clip.pcm, f => stream.sendAudio(f), o.paceMs, () => run.streamError !== undefined);
  finalized = true;
  stream.finalize();
  const timer = new AbortController();
  await Promise.race([endpoint, sleep(o.endpointWaitMs, undefined, { signal: timer.signal }).catch(() => undefined)]);
  timer.abort();
  await stream.close();
  return run;
}

export function sonioxChecks(clip: Clip, run: SonioxRun): Check[] {
  const checks = [sonioxAcceptsConfig(clip.name, run)];
  if (run.openError !== undefined) return checks;
  if (clip.lang !== undefined) checks.push(sonioxLanguages(clip.name, run.tokens, clip.lang));
  checks.push(sonioxConfidence(clip.name, run.tokens), sonioxFinalizeEndpoint(clip.name, run.afterFinalize));
  return checks;
}

// ---------------------------------------------------------------------------------------------
// One clip through the real Session, as the app would drive it.
// ---------------------------------------------------------------------------------------------

export interface SessionVendors { stt: SttFactory; translator: Translator; alternatives: AlternativesProvider; tts: Tts }

export interface SessionRunOptions {
  /** Milliseconds between 40 ms frames: 40 is real time. */
  paceMs: number;
  /** Silence sent after the clip so the recogniser can end the utterance. */
  tailMs: number;
  /** The run ends once the phase is idle and nothing arrived for this long… */
  quietMs: number;
  /** …or after this long at most. */
  maxWaitMs: number;
}

const ERROR_STAGE: Partial<Record<string, ErrorRecord["stage"]>> = {
  translation_failed: "translation", translation_declined: "translation", tts_failed: "speech", stt_unavailable: "recogniser",
};

/**
 * Drives a Session through one clip: hello, the clip in real-time frames, `tailMs` of silence, then
 * waits until it is idle; playback reports are sent back as an app sends them. One row per
 * utterance with the session's own timing (endpoint→first text, endpoint→first audio).
 */
export async function runClipThroughSession(
  clip: Clip, candidate: string, vendors: SessionVendors, config: Config, o: SessionRunOptions,
): Promise<{ rows: Row[]; errors: ErrorRecord[]; messages: ServerMsg[] }> {
  const messages: ServerMsg[] = [];
  let lastAt = Date.now();
  let phase = "idle";
  // Deferred, as an app's report arrives after the message it answers.
  const report = (id: string, state: "started" | "ended"): void => {
    setImmediate(() => { void session.handle({ type: "playback", id, state }); });
  };
  const session = new Session({
    ...vendors, config, now: Date.now, sessionId: `bench-${clip.name}`,
    log: () => {},
    sendAudio: () => { lastAt = Date.now(); },
    send: m => {
      messages.push(m);
      lastAt = Date.now();
      if (m.type === "state") phase = m.phase;
      if (m.type === "audio.start") report(m.id, "started");
      if (m.type === "audio.end") report(m.id, "ended");
    },
  });
  await session.handle({ type: "hello", v: 1, mine: "ar", guest: clip.guest, mode: "auto", speak: true, voice: "calm", rate: 1 });
  await feedPcm(clip.pcm, f => session.audio(f), o.paceMs);
  await feedPcm(Buffer.alloc(Math.round(o.tailMs / FRAME_MS) * FRAME_BYTES), f => session.audio(f), o.paceMs);
  const deadline = Date.now() + o.maxWaitMs;
  while (Date.now() < deadline && !(phase === "idle" && Date.now() - lastAt >= o.quietMs)) await sleep(20);
  await session.close();

  const finals = new Map<string, Extract<ServerMsg, { type: "final" }>>();
  const translated = new Map<string, Extract<ServerMsg, { type: "translated" }>>();
  const notes = new Map<string, string[]>();
  const note = (id: string, s: string): void => { notes.set(id, [...(notes.get(id) ?? []), s]); };
  const errors: ErrorRecord[] = [];
  for (const m of messages) {
    if (m.type === "final") finals.set(m.id, m);
    else if (m.type === "translated") translated.set(m.id, m);
    else if (m.type === "options") note(m.id, `options: ${m.options.join(" / ")}`);
    else if (m.type === "dropped") note(m.id, `dropped{${m.reason}}`);
    else if (m.type === "error") {
      const id = m.id ?? "session";
      note(id, `error ${m.code}${m.fatal ? " (fatal)" : ""}`);
      errors.push({ id: `${candidate} ${clip.name} ${id}`, stage: ERROR_STAGE[m.code] ?? "recogniser", code: m.code, typed: true });
    }
  }
  const rows: Row[] = [];
  const timed = new Set<string>();
  for (const m of messages) {
    if (m.type !== "timing") continue;
    timed.add(m.id);
    const f = finals.get(m.id);
    const t = translated.get(m.id);
    const ms: Row["ms"] = { firstText: m.firstTextMs - m.endpointMs };
    if (m.firstAudioMs !== undefined) ms.firstAudio = m.firstAudioMs - m.endpointMs;
    const row: Row = { candidate, id: `${clip.name} ${m.id}`, pair: `${f?.lang ?? "?"}→${t?.lang ?? "?"}`, ms, source: f?.text ?? "", output: t?.text ?? "" };
    const n = notes.get(m.id);
    if (n !== undefined) row.note = n.join("; ");
    rows.push(row);
  }
  // Utterances with no timing (dropped, failed) still get a row, so nothing heard goes unreported.
  for (const [id, f] of finals) {
    if (timed.has(id)) continue;
    rows.push({ candidate, id: `${clip.name} ${id}`, pair: `${f.lang}→?`, ms: {}, source: f.text, output: translated.get(id)?.text ?? "", note: (notes.get(id) ?? ["no timing"]).join("; ") });
  }
  for (const [id, n] of notes) {
    if (!finals.has(id) && !timed.has(id)) rows.push({ candidate, id: `${clip.name} ${id}`, pair: "?", ms: {}, source: "", output: "", note: n.join("; ") });
  }
  return { rows, errors, messages };
}

// ---------------------------------------------------------------------------------------------
// The stage
// ---------------------------------------------------------------------------------------------

export interface FullStageDeps {
  clips: readonly Clip[];
  candidates: readonly Candidate[];
  ttsModels: readonly string[];
  /** The engine config; each run gets the candidate's model and the speech model on top. */
  config: Config;
  stt: SttFactory;
  translator(c: Candidate): Translator;
  alternatives(c: Candidate): AlternativesProvider;
  tts(model: string): Tts;
  guard: CostGuard;
  /** Real-time model ids from Soniox's models page, for the newest-model check (empty: checked by hand). */
  sonioxModels?: readonly string[];
  session?: Partial<SessionRunOptions>;
  endpointWaitMs?: number;
  progress?: (line: string) => void;
}

const DEFAULT_RUN: SessionRunOptions = { paceMs: FRAME_MS, tailMs: 2000, quietMs: 1500, maxWaitMs: 30_000 };

/**
 * 1. Contract: the first clip of each language straight through the recogniser adapter.
 * 2. Latency: every clip through the Session, once per translation candidate (with the first
 *    speech model) and once per further speech model (with the first candidate).
 * Soniox audio is reserved with the cost guard before each clip and charged by the seconds sent.
 */
export async function runFullStage(d: FullStageDeps): Promise<StageResult> {
  const o = { ...DEFAULT_RUN, ...d.session };
  const checks: Check[] = [];
  const rows: Row[] = [];
  const errors: ErrorRecord[] = [];

  /** Reserves Soniox time for `seconds` of audio; undefined once the cap would be passed. */
  const withSoniox = async <T>(label: string, seconds: number, run: (stt: SttFactory) => Promise<T>): Promise<T | undefined> => {
    const ticket = d.guard.reserve((seconds * d.guard.sonioxRate()) / 3600, `soniox ${label} (${seconds.toFixed(1)} s)`);
    if (ticket === undefined) return undefined;
    const counted = countingSttFactory(d.stt);
    try {
      return await run(counted.factory);
    } finally {
      const s = counted.seconds();
      ticket.settle("soniox", { usd: (s * d.guard.sonioxRate()) / 3600, audioS: s });
    }
  };

  const firstPerLang = new Map<Lang, Clip>();
  for (const c of d.clips) if (c.lang !== undefined && !firstPerLang.has(c.lang)) firstPerLang.set(c.lang, c);
  for (const clip of firstPerLang.values()) {
    const run = await withSoniox(`contract ${clip.name}`, clip.seconds, stt => sonioxContractRun(stt, clip, { paceMs: o.paceMs, endpointWaitMs: d.endpointWaitMs ?? 5000 }));
    if (run === undefined) break;
    checks.push(...sonioxChecks(clip, run));
    d.progress?.(`contract ${clip.name}: ${run.tokens.length} tokens`);
  }
  checks.push(sonioxNewestModel(d.config.sonioxModel, d.sonioxModels ?? []));

  const [firstCandidate] = d.candidates;
  const [firstTts] = d.ttsModels;
  const plan: [Candidate, string][] = firstCandidate === undefined || firstTts === undefined ? [] : [
    ...d.candidates.map((c): [Candidate, string] => [c, firstTts]),
    ...d.ttsModels.slice(1).map((m): [Candidate, string] => [firstCandidate, m]),
  ];
  run: for (const [c, model] of plan) {
    const label = `${c.label} + ${model}`;
    const config: Config = { ...candidateConfig(d.config, c), ttsModel: model };
    const vendors = { translator: d.translator(c), alternatives: d.alternatives(c), tts: d.tts(model) };
    for (const clip of d.clips) {
      if (d.guard.stopped !== undefined) break run;
      const out = await withSoniox(`${label} ${clip.name}`, clip.seconds + o.tailMs / 1000, stt => runClipThroughSession(clip, label, { ...vendors, stt }, config, o));
      if (out === undefined) break run;
      rows.push(...out.rows);
      errors.push(...out.errors);
      d.progress?.(`${label} ${clip.name}: ${out.rows.length} utterances`);
    }
  }
  checks.push(errorsCheck(errors));
  return { rows, checks };
}
