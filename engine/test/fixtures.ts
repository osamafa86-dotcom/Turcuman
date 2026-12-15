import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { clientMsgSchema, serverMsgSchema, type ClientMsg, type Flag, type Lang, type ServerMsg } from "../src/protocol.js";
import type { SttToken } from "../src/stt/types.js";
import { wrapFlag } from "../src/text/markers.js";
import { SentenceChunker } from "../src/text/sentences.js";
import { TranslationError } from "../src/translate/types.js";

// Shared by the session tests (fake socket) and the server tests (real socket): the protocol
// fixtures turned into a script for the fakes plus the steps that drive a session through them.

export const FRAME = 1280;
export const frame = (fill = 0): Buffer => Buffer.alloc(FRAME, fill);
export const END: SttToken = { text: "", isFinal: true, endpoint: true };

/** One recorded output: a server message, or `{ binary: true }` for a binary frame. */
export interface Rec { type?: string; id?: string; binary?: true; bytes?: number; binaryOf?: string; [k: string]: unknown }

/** One word per token with a leading space, as the recogniser sends finals; `flagged` gets confidence 0.3. */
export function finalTokens(text: string, lang: string, flagged?: (start: number, end: number) => boolean): SttToken[] {
  let pos = 0;
  return text.split(" ").map((w, i) => {
    const t = i === 0 ? w : ` ${w}`;
    const start = pos;
    pos += t.length;
    return { text: t, isFinal: true, language: lang, confidence: flagged?.(start, pos) ? 0.3 : 0.95 };
  });
}

/** Runs of binary frames become one `{ binary: true }`; `timing` is left out; everything else is compared as is. */
export function normalize(items: Rec[]): unknown[] {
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

type FxLine = { dir: "c2s"; msg: ClientMsg } | { dir: "s2c"; msg: ServerMsg } | { dir: "s2c"; binary: number };
export type FixtureStep = { kind: "client"; msg: ClientMsg } | { kind: "audio" } | { kind: "tokens"; tokens: SttToken[] };

/** What a fixture needs from the test: a way to deliver each step, and to wait until it has been handled. */
export interface FixtureDriver {
  client(msg: ClientMsg): Promise<void>;
  /** One microphone frame; the first one of an utterance opens the recogniser. */
  audio(): Promise<void>;
  /** Tokens from the recogniser stream that is open now. */
  tokens(tokens: SttToken[]): void;
  settle(): Promise<void>;
}

export interface Fixture {
  /** The server lines, normalised (see `normalize`). */
  serverLines: unknown[];
  steps: FixtureStep[];
  /** Scripts for ScriptedTranslator, ScriptedAlternatives and ScriptedTts (`failures`). */
  translations: Record<string, (string | Error)[] | Error>;
  alternatives: Record<string, string[]>;
  ttsFailures: Record<string, number>;
  /** Delivers every step in order, settling after each. */
  play(d: FixtureDriver): Promise<void>;
}

function parseLine(raw: unknown): FxLine {
  const o = raw as { dir?: unknown; msg?: unknown; binary?: unknown };
  if (o.dir === "c2s") return { dir: "c2s", msg: clientMsgSchema.parse(o.msg) };
  if (typeof o.binary === "number") return { dir: "s2c", binary: o.binary };
  return { dir: "s2c", msg: serverMsgSchema.parse(o.msg) };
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

/**
 * Reads protocol/fixtures/<name>.jsonl and derives the vendor scripts from its wire lines
 * (task-10 rulings, "Fixture replay"). `ttsMinChunk` must be the session's, so a failing speech
 * request is scripted for exactly the sentences the session will ask for.
 */
export function loadFixture(name: string, ttsMinChunk: number): Fixture {
  const path = fileURLToPath(new URL(`../../protocol/fixtures/${name}.jsonl`, import.meta.url));
  const lines = readFileSync(path, "utf8").split("\n").filter(l => l.trim() !== "").map(l => parseLine(JSON.parse(l)));

  const translations: Record<string, (string | Error)[] | Error> = {};
  const alternatives: Record<string, string[]> = {};
  const ttsFailures: Record<string, number> = {};
  const steps: FixtureStep[] = [];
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
            const chunker = new SentenceChunker(ttsMinChunk);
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
    serverLines, steps, translations, alternatives, ttsFailures,
    async play(d: FixtureDriver): Promise<void> {
      for (const step of steps) {
        if (step.kind === "client") await d.client(step.msg);
        else if (step.kind === "audio") await d.audio();
        else d.tokens(step.tokens);
        await d.settle();
      }
    },
  };
}
