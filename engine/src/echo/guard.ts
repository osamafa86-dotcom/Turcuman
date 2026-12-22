import type { Lang } from "../protocol.js";
import { normalizeForCompare } from "../text/normalize.js";
import { SentenceChunker, sentenceSpans } from "../text/sentences.js";

/** One spoken text: what was said, and the times that make up its window. */
interface Entry {
  lang: Lang;
  /** The whole text, normalised. */
  words: string[];
  /** Its last sentence, normalised. */
  last: string[];
  /** The numbers of the text and of the utterance it translates: each one, and all the digits of each text joined. */
  numbers: Set<string>;
  /** audio.start. */
  audioStart: number;
  /** audio.end and the audio's duration; undefined while audio is still being sent. */
  audioEnd?: number;
  audioMs?: number;
  /** The client's playback reports. */
  playStart?: number;
  playEnd?: number;
}

/** A closed window is remembered this long, so an utterance that opened inside it is still caught when its final comes late (R37). */
const CLOSED_KEEP_MS = 45_000;
/** Heard text shorter than this is echo only when it matches a whole text or its last sentence (R38). */
const MIN_HEARD_WORDS = 3;
const FUZZY_MIN_LETTERS = 5;
/** How near the end, or the start, of the app's speech an utterance must open to be its last, or first, words. */
const EDGE_MS = 2500;

/**
 * Decides whether a recognised utterance is the app's own spoken translation coming back through
 * the microphone (spec §4 Echo). Each spoken text has a window: from `playback started` until
 * `playback ended` + tail, or without reports from audio.start until the audio's own duration
 * (and at least audio.end) + tail. An utterance is tested by the time it OPENED, not by the time
 * its final arrives (R37).
 */
export class EchoGuard {
  private entries = new Map<string, Entry>();

  constructor(
    private o: {
      threshold: number;
      tailMs: number;
      now: () => number;
      /** Cut echo sentences off a text (default true). */
      trim?: boolean;
      /** Also treat one or two heard words as echo when they are the head or the tail of a spoken text (default true). */
      fragments?: boolean;
    },
  ) {}

  /** audio.start of a translation or a replay: `text` is about to be spoken. A new text for the same id replaces the old one and its reports. */
  speaking(id: string, lang: Lang, text: string, source?: string): void {
    this.prune();
    const pieces = new SentenceChunker(0);
    const last = [...pieces.push(text), ...pieces.flush()].at(-1) ?? text;
    this.entries.set(id, {
      lang,
      words: words(text, lang),
      last: words(last, lang),
      numbers: new Set([text, source ?? ""].flatMap(t => [digitsOf(t), ...numbersOf(t)]).filter(n => n !== "")),
      audioStart: this.o.now(),
    });
  }

  /** audio.end of `id`, with the total audio duration. */
  spoke(id: string, audioMs: number): void {
    const e = this.entries.get(id);
    if (e === undefined) return;
    e.audioEnd = this.o.now();
    e.audioMs = audioMs;
  }

  /** A report for an id that is not (or no longer) remembered is ignored. */
  playback(id: string, state: "started" | "ended"): void {
    this.prune();
    const e = this.entries.get(id);
    if (e === undefined) return;
    if (state === "started") {
      e.playStart = this.o.now();
      delete e.playEnd;
    } else {
      e.playEnd = this.o.now();
    }
  }

  /** `openedAt`: when the heard utterance opened (its first heard token). True exactly when `trim` keeps nothing. */
  isEcho(lang: Lang, text: string, openedAt: number): boolean {
    const r = this.trim(lang, text, openedAt);
    return text.length > 0 && r.start === r.end;
  }

  /**
   * The part of `text` that is not the app's own speech, as `[start, end)` in UTF-16 units;
   * `start === end` when all of it is echo; the whole range when nothing is cut.
   * The whole text and its start run are tested against the windows that hold `openedAt`; the end
   * run, and every test of a piece cut off another utterance (`piece`, `openedAt` being its parent's),
   * against the windows that overlap the time from `openedAt` to now, the time of the final: the turn
   * may have begun before the app spoke. With several sentences, the longest echo run at the start is
   * removed, then the longest at the end of what is left.
   * A whole text made only of digits has no language: it is tested against the windows of every language and is
   * echo only when its digits are one number of a spoken text or of its source, or all the digits of either.
   */
  trim(lang: Lang, text: string, openedAt: number, opts: { piece?: boolean } = {}): { start: number; end: number } {
    this.prune();
    const whole = { start: 0, end: text.length };
    const heardWords = words(text, lang);
    if (heardWords.length > 0 && heardWords.every(w => DIGITS.test(w))) {
      const number = digitsOf(text);
      const to = opts.piece === true && this.o.trim !== false ? Math.max(openedAt, this.o.now()) : openedAt;
      return this.windows(undefined, openedAt, to).some(e => e.numbers.has(number)) ? { start: 0, end: 0 } : whole;
    }
    const hold = this.windows(lang, openedAt, openedAt);
    if (this.o.trim === false) {
      return this.echoIn(hold, words(text, lang), null, openedAt) ? { start: 0, end: 0 } : whole;
    }
    const over = this.windows(lang, openedAt, Math.max(openedAt, this.o.now()));
    if (over.length === 0 && hold.length === 0) return whole;
    const startWins = opts.piece === true ? over : hold;
    const spans = sentenceSpans(text);
    const n = spans.length;
    const run = (wins: Entry[], i: number, j: number): boolean => {
      const sentence = (k: number): string[] => words(text.slice(spans[k]!.start, spans[k]!.end), lang);
      const heard = words(text.slice(spans[i]!.start, spans[j - 1]!.end), lang);
      return this.echoIn(wins, heard, n >= 2 ? [sentence(i), sentence(j - 1)] : null, openedAt);
    };
    if (n === 0) return this.echoIn(startWins, words(text, lang), null, openedAt) ? { start: 0, end: 0 } : whole;
    if (run(startWins, 0, n)) return { start: 0, end: 0 };
    if (n < 2) return whole;
    let from = 0;
    for (let j = n - 1; j >= 1; j--) if (run(startWins, 0, j)) { from = j; break; }
    let to = n;
    for (let k = from; k < n; k++) if (run(over, k, n)) { to = k; break; }
    if (to <= from) return { start: 0, end: 0 };
    return { start: spans[from]!.start, end: spans[to - 1]!.end };
  }

  /** True when `at` is inside the window of any remembered spoken text, in any language. */
  playing(at: number): boolean {
    this.prune();
    return this.windows(undefined, at, at).length > 0;
  }

  /** The entries of `lang` (of any language when undefined) whose window overlaps `[from, to]`. */
  private windows(lang: Lang | undefined, from: number, to: number): Entry[] {
    const out: Entry[] = [];
    for (const e of this.entries.values()) {
      if (lang !== undefined && e.lang !== lang) continue;
      const w = this.window(e);
      if (to >= w.start && from < w.end) out.push(e);
    }
    return out;
  }

  /**
   * Echo of one of `live`. `edges` (the first and the last sentence of a run in a text of several
   * sentences) must each match the spoken text on their own, so a short real sentence beside an
   * echo run is not cut with it. A run made only of digits is never echo here: `trim` tests a whole text of digits
   * itself, and such a sentence at the edge of a longer text is never cut.
   */
  private echoIn(live: Entry[], heard: string[], edges: string[][] | null, openedAt: number): boolean {
    if (heard.length === 0 || heard.every(w => DIGITS.test(w))) return false;
    for (const e of live) {
      const usual = heard.length < MIN_HEARD_WORDS
        ? wholeSimilarity(heard, e.words) >= this.o.threshold || wholeSimilarity(heard, e.last) >= this.o.threshold ||
          (this.o.fragments !== false && this.isFragment(e, heard, openedAt))
        : similarity(heard, e.words) >= this.o.threshold;
      if (!usual) continue;
      if (edges === null || edges.every(w => w.length > 0 && similarity(w, e.words) >= this.o.threshold)) return true;
    }
    return false;
  }

  private isFragment(e: Entry, heard: string[], openedAt: number): boolean {
    const { start, end } = this.window(e);
    return isHeadOrTail(heard, e.words, openedAt, start, end - this.o.tailMs);
  }

  /** Start inclusive, end exclusive; the end is Infinity while playback runs or audio is still being sent. */
  private window(e: Entry): { start: number; end: number } {
    const start = e.playStart ?? e.audioStart;
    if (e.playEnd !== undefined) return { start, end: e.playEnd + this.o.tailMs };
    if (e.playStart !== undefined || e.audioEnd === undefined) return { start, end: Infinity };
    // Without reports: the audio's own duration from audio.start, but never before audio.end, since
    // audio sent slower than it plays is still playing then.
    return { start, end: Math.max(e.audioStart + (e.audioMs ?? 0), e.audioEnd) + this.o.tailMs };
  }

  private prune(): void {
    const now = this.o.now();
    for (const [id, e] of this.entries) {
      if (now >= this.window(e).end + CLOSED_KEEP_MS) this.entries.delete(id);
    }
  }
}

const DIGITS = /^\p{N}+$/u;

/** `text` with its Arabic-Indic digits written 0–9. */
const westernDigits = (text: string): string => text.replace(/[\u0660-\u0669\u06F0-\u06F9]/g, d => String(d.charCodeAt(0) & 0xf));

/** All the digits of `text` joined; Arabic-Indic digits count as 0–9. */
function digitsOf(text: string): string {
  return (westernDigits(text).match(/\p{N}/gu) ?? []).join("");
}

/** Each number of `text`, as its digits: a run of digits, which goes on over one «.» or «,» between two digits («25.000», as `words` joins it). */
function numbersOf(text: string): string[] {
  return (westernDigits(text).match(/\p{N}+(?:[.,٫٬]\p{N}+)*/gu) ?? []).map(digitsOf);
}

/** The words of `text` for comparison; a run of words made only of digits («10.00») is one word. */
function words(text: string, lang: Lang): string[] {
  const out: string[] = [];
  for (const w of normalizeForCompare(text, lang)) {
    const prev = out.at(-1);
    if (prev !== undefined && DIGITS.test(prev) && DIGITS.test(w)) out[out.length - 1] = prev + w;
    else out.push(w);
  }
  return out;
}

/**
 * True when `heard` is the last words of `spoken`, opened no earlier than EDGE_MS before the app finished saying it, or
 * its first words, opened before the app finished and less than EDGE_MS after it began. `finishedAt` is Infinity while
 * the end is unknown: the head can match then, the tail cannot. An utterance that opened before `startedAt` is neither:
 * its `openedAt` (a turn's, or a piece's parent's) does not say when these words were heard. Nor is a run with a word
 * made only of digits: heard digits equal any spoken word, so «1000 lira» would be the tail of «kaç lira».
 */
function isHeadOrTail(heard: string[], spoken: string[], openedAt: number, startedAt: number, finishedAt: number): boolean {
  if (openedAt < startedAt || spoken.length < heard.length || heard.some(w => DIGITS.test(w))) return false;
  const eq = equalities(heard, spoken);
  const matchesAt = (off: number): boolean => eq.every((row, i) => row[off + i] === true);
  const tail = Number.isFinite(finishedAt) && openedAt >= finishedAt - EDGE_MS && matchesAt(spoken.length - heard.length);
  const head = openedAt < finishedAt && openedAt - startedAt < EDGE_MS && matchesAt(0);
  return tail || head;
}

/** Equality of every heard word against every spoken word, computed once per pair, not per DP cell. */
function equalities(heard: string[], spoken: string[]): boolean[][] {
  const hp = heard.map((w) => [...w]);
  const sp = spoken.map((w) => [...w]);
  return heard.map((h, i) => spoken.map((s, j) => wordsEqual(h, s, hp[i] as string[], sp[j] as string[])));
}

/** Best ratio over every contiguous run of the spoken words with the heard length ±1. */
function similarity(heard: string[], spoken: string[]): number {
  const n = heard.length;
  const m = spoken.length;
  if (m === 0) return 0;
  const eq = equalities(heard, spoken);
  let best = 0;
  for (const len of [n - 1, n, n + 1]) {
    const w = Math.min(Math.max(len, 1), m);
    for (let i = 0; i + w <= m; i++) {
      const d = wordDistance(n, w, i, eq);
      best = Math.max(best, 1 - d / Math.max(n, w));
    }
  }
  return best;
}

/** Ratio of the heard words against the whole spoken text, not a run of it (R38). */
function wholeSimilarity(heard: string[], spoken: string[]): number {
  if (spoken.length === 0) return 0;
  const d = wordDistance(heard.length, spoken.length, 0, equalities(heard, spoken));
  return 1 - d / Math.max(heard.length, spoken.length);
}

/** `a` is heard, `b` was spoken. */
function wordsEqual(a: string, b: string, ca: string[], cb: string[]): boolean {
  if (a === b || DIGITS.test(a)) return true; // heard digits match any one spoken word: number words come back as digits
  if (DIGITS.test(b)) return false; // spoken digits match only digits heard
  if (ca.length < FUZZY_MIN_LETTERS || cb.length < FUZZY_MIN_LETTERS) return false;
  if (Math.abs(ca.length - cb.length) > 1) return false;
  return withinOneEdit(ca, cb);
}

function withinOneEdit(a: string[], b: string[]): boolean {
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i++;
  if (a.length === b.length) {
    i++; // substitution
    while (i < a.length && a[i] === b[i]) i++;
    return i >= a.length;
  }
  const [l, s] = a.length > b.length ? [a, b] : [b, a];
  let j = i; // skip one char of the longer word
  while (j + 1 < l.length && l[j + 1] === s[j]) j++;
  return j + 1 >= l.length;
}

/** Word-level Levenshtein of heard[0..n) against spoken[off..off+w), using the equality matrix. */
function wordDistance(n: number, w: number, off: number, eq: boolean[][]): number {
  let prev = Array.from({ length: w + 1 }, (_, j) => j);
  for (let i = 1; i <= n; i++) {
    const row = eq[i - 1] as boolean[];
    const cur = [i];
    for (let j = 1; j <= w; j++) {
      cur[j] = Math.min(
        (prev[j] as number) + 1,
        (cur[j - 1] as number) + 1,
        (prev[j - 1] as number) + (row[off + j - 1] ? 0 : 1),
      );
    }
    prev = cur;
  }
  return prev[w] as number;
}
