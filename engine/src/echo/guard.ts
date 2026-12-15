import type { Lang } from "../protocol.js";
import { normalizeForCompare } from "../text/normalize.js";

interface Report {
  startedAt?: number;
  endedAt?: number;
  seenAt: number;
}

interface Entry {
  lang: Lang;
  words: string[];
  spokeAt: number;
  audioMs: number;
}

/** Playback reports that never meet a spoke() are dropped after this long. */
const ORPHAN_REPORT_MS = 5 * 60_000;
const MIN_HEARD_WORDS = 3;
const FUZZY_MIN_LETTERS = 5;

/**
 * Decides whether a recognised utterance is the app's own spoken translation
 * coming back through the microphone.
 */
export class EchoGuard {
  private entries = new Map<string, Entry>();
  private reports = new Map<string, Report>();

  constructor(
    private o: { threshold: number; tailMs: number; now: () => number },
  ) {}

  /** Called at audio.end for a translation, with the total audio duration. */
  spoke(id: string, lang: Lang, text: string, audioMs: number): void {
    this.prune();
    this.entries.set(id, {
      lang,
      words: normalizeForCompare(text, lang),
      spokeAt: this.o.now(),
      audioMs,
    });
  }

  playback(id: string, state: "started" | "ended"): void {
    this.prune();
    const now = this.o.now();
    const r = this.reports.get(id) ?? { seenAt: now };
    if (state === "started") {
      r.startedAt = now;
      delete r.endedAt;
    } else {
      r.endedAt = now;
    }
    r.seenAt = now;
    this.reports.set(id, r);
  }

  isEcho(lang: Lang, text: string): boolean {
    this.prune();
    const heard = normalizeForCompare(text, lang);
    if (heard.length < MIN_HEARD_WORDS) return false;
    const now = this.o.now();
    for (const [id, e] of this.entries) {
      if (e.lang !== lang || now >= this.windowEnd(id, e)) continue;
      if (similarity(heard, e.words) >= this.o.threshold) return true;
    }
    return false;
  }

  /** Exclusive end of the entry's window; Infinity while playback is reported running. */
  private windowEnd(id: string, e: Entry): number {
    const r = this.reports.get(id);
    if (r?.endedAt !== undefined) return r.endedAt + this.o.tailMs;
    if (r?.startedAt !== undefined) return Infinity;
    return e.spokeAt + e.audioMs + this.o.tailMs;
  }

  private prune(): void {
    const now = this.o.now();
    for (const [id, e] of this.entries) {
      if (now >= this.windowEnd(id, e)) {
        this.entries.delete(id);
        this.reports.delete(id);
      }
    }
    for (const [id, r] of this.reports) {
      if (this.entries.has(id)) continue;
      // Report without (yet) a spoke(): keep it briefly, since it may arrive first.
      if (now - r.seenAt >= ORPHAN_REPORT_MS) this.reports.delete(id);
    }
  }
}

function similarity(heard: string[], spoken: string[]): number {
  const n = heard.length;
  const m = spoken.length;
  if (m === 0) return 0;
  // Word equality is computed once per (heard, spoken) pair, not once per DP cell.
  const hp = heard.map((w) => [...w]);
  const sp = spoken.map((w) => [...w]);
  const eq: boolean[][] = heard.map((h, i) =>
    spoken.map((s, j) => wordsEqual(h, s, hp[i] as string[], sp[j] as string[])),
  );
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

function wordsEqual(a: string, b: string, ca: string[], cb: string[]): boolean {
  if (a === b) return true;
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
