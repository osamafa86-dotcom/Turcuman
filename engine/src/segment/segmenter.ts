import type { Flag, Lang, Who } from "../protocol.js";
import type { SttToken } from "../stt/types.js";
import { hasLetters } from "../text/normalize.js";

export type SegEvent =
  | { kind: "partial"; id: string; who: Who; lang: Lang; text: string }
  | { kind: "final"; id: string; who: Who; lang: Lang; text: string; flags: Flag[] }
  | { kind: "dropped"; id: string; reason: "noise" };

interface Tok { text: string; language?: string; confidence?: number; arrival: number }
interface Open { id: string; finals: Tok[]; forced: Who | null; lastKey: string | null }

const SENTENCE_END = /[.?!؟…]$/u;
const WORD_CHAR = /[\p{L}\p{M}\p{N}]/u;
const textOf = (toks: Tok[]): string => toks.map(t => t.text).join("").trim();

export class Segmenter {
  private open: Open | null = null;
  private tail: Tok[] = [];
  private forced: Who | null = null;
  private counter = 0;
  private prevWho: Who | null = null;

  constructor(private readonly o: { mine: Lang; guest: Lang; flagConfidence: number; maxUtteranceMs: number; lookbackMs: number; now: () => number }) {}

  forceWho(who: Who | null): void { this.forced = who; }

  push(tokens: SttToken[]): SegEvent[] {
    const now = this.o.now();
    const events: SegEvent[] = [];
    this.tail = [];
    let endpoint = false;

    for (const t of tokens) {
      if (t.endpoint) {
        endpoint = true;
        if (!this.open && this.tail.length > 0) this.openNew([]);
        if (this.open) {
          // finals if any, else this message's own non-final tokens; never an earlier push's tail
          events.push(this.close(this.open, this.open.finals, this.open.finals.length === 0 ? this.tail : []));
        }
        this.open = null;
        this.tail = [];
        continue;
      }
      const tok: Tok = { text: t.text, language: t.language, confidence: t.confidence, arrival: now };
      if (!t.isFinal) { this.tail.push(tok); continue; }
      if (!this.open) this.openNew([]);
      const open = this.open!;
      open.finals.push(tok);
      const at = this.switchIndex(open);
      if (at >= 0) {
        const carried = open.finals.splice(at);
        events.push(this.close(open, open.finals, []));
        this.openNew(carried);
      }
    }

    if (!endpoint) {
      for (let pass = 0; pass < 2 && this.open && this.shouldCut(now); pass++) {
        events.push(...this.cut(now));
      }
    }

    const heard = textOf(this.tail) !== "";
    if (!this.open && heard) this.openNew([]);
    if (this.open && this.open.finals.length === 0 && !heard) {
      // R39: no final tokens and the non-final text is gone: the recogniser withdrew its hypothesis.
      events.push({ kind: "dropped", id: this.open.id, reason: "noise" });
      this.open = null;
    } else if (this.open) {
      const partial = this.partial(this.open);
      if (partial) events.push(partial);
    }
    return events;
  }

  flush(): SegEvent[] {
    if (!this.open) return [];
    const open = this.open;
    const ev = this.close(open, open.finals, open.finals.length === 0 ? this.tail : []);
    this.open = null;
    this.tail = [];
    return [ev];
  }

  private openNew(finals: Tok[]): void {
    this.open = { id: `u${++this.counter}`, finals, forced: this.forced, lastKey: null };
  }

  private shouldCut(now: number): boolean {
    const f = this.open?.finals[0];
    return f !== undefined && now - f.arrival >= this.o.maxUtteranceMs;
  }

  private cut(now: number): SegEvent[] {
    const open = this.open!;
    let at = -1;
    for (let i = open.finals.length - 1; i >= 0; i--) {
      const t = open.finals[i]!;
      if (t.arrival < now - this.o.lookbackMs) break;
      if (SENTENCE_END.test(t.text.trimEnd())) { at = i + 1; break; }
    }
    if (at < 0) {
      // no sentence end in the window: cut before the last word start, never inside a word
      at = open.finals.length;
      for (let i = open.finals.length - 1; i >= 1; i--) {
        if (/^\s/u.test(open.finals[i]!.text)) { at = i; break; }
      }
    }
    const head = open.finals.slice(0, at);
    const rest = open.finals.slice(at);
    const ev = this.close(open, head, []);
    this.open = null;
    if (rest.length > 0 || textOf(this.tail) !== "") {
      this.openNew(rest);
      this.open!.forced = open.forced; // same speech: the remainder keeps its parent's speaker even if forceWho changed since
    }
    return [ev];
  }

  private pairLang(t: Tok): Lang | null {
    return t.language === this.o.mine ? this.o.mine : t.language === this.o.guest ? this.o.guest : null;
  }

  /** Language of a word: character majority of its tagged tokens; null on tie or none. */
  private wordLang(toks: Tok[]): Lang | null {
    let m = 0, g = 0;
    for (const t of toks) {
      const n = t.text.replace(/\s/gu, "").length;
      if (t.language === this.o.mine) m += n; else if (t.language === this.o.guest) g += n;
    }
    return m === g ? null : m > g ? this.o.mine : this.o.guest;
  }

  /**
   * Index in open.finals where a language switch begins, or -1. A switch is two consecutive final words
   * (a word runs up to the next token with leading whitespace) whose language is the other pair language
   * than the one the earlier words (by word count) decided.
   */
  private switchIndex(open: Open): number {
    if (open.forced || this.forced) return -1;
    const words: { start: number; toks: Tok[] }[] = [];
    open.finals.forEach((t, i) => {
      if (words.length === 0 || /^\s/u.test(t.text)) words.push({ start: i, toks: [t] });
      else words[words.length - 1]!.toks.push(t);
    });
    if (words.length < 3) return -1;
    const w1 = words[words.length - 2]!, w2 = words[words.length - 1]!;
    const l1 = this.wordLang(w1.toks), l2 = this.wordLang(w2.toks);
    if (!l1 || l1 !== l2) return -1;
    let m = 0, g = 0;
    for (const w of words.slice(0, -2)) {
      const l = this.wordLang(w.toks);
      if (l === this.o.mine) m++; else if (l === this.o.guest) g++;
    }
    if (m === g) return -1;
    const decided = m > g ? this.o.mine : this.o.guest;
    return l1 !== decided ? w1.start : -1;
  }

  /** Language with most characters, neighbour rule for unknown / third languages; null on tie or nothing. */
  private decide(toks: Tok[]): Lang | null {
    const counts = new Map<Lang, number>();
    let prev: Lang | null = null;
    for (const t of toks) {
      const own = this.pairLang(t);
      const lang = own ?? prev;
      if (own) prev = own;
      if (!lang) continue;
      counts.set(lang, (counts.get(lang) ?? 0) + t.text.replace(/\s/gu, "").length);
    }
    const m = counts.get(this.o.mine) ?? 0, g = counts.get(this.o.guest) ?? 0;
    if (m === g) return null;
    return m > g ? this.o.mine : this.o.guest;
  }

  private attribute(open: Open, toks: Tok[]): { who: Who; lang: Lang } {
    if (open.forced) return { who: open.forced, lang: open.forced === "me" ? this.o.mine : this.o.guest };
    const lang = this.decide(toks) ?? (this.prevWho === "guest" ? this.o.guest : this.o.mine);
    return { who: lang === this.o.mine ? "me" : "guest", lang };
  }

  private partial(open: Open): SegEvent | null {
    const toks = [...open.finals, ...this.tail];
    const text = toks.map(t => t.text).join("").trim();
    if (text === "") return null;
    const { who, lang } = this.attribute(open, toks);
    const key = `${who}|${lang}|${text}`;
    if (key === open.lastKey) return null;
    open.lastKey = key;
    return { kind: "partial", id: open.id, who, lang, text };
  }

  private close(open: Open, finals: Tok[], tail: Tok[]): SegEvent {
    const toks = [...finals, ...tail];
    const raw = toks.map(t => t.text).join("");
    const text = raw.trim();
    const { who, lang } = this.attribute(open, toks);
    if (!hasLetters(text)) return { kind: "dropped", id: open.id, reason: "noise" };
    this.prevWho = who;
    const lead = raw.length - raw.trimStart().length;
    return { kind: "final", id: open.id, who, lang, text, flags: this.flags(finals, lead) };
  }

  private flags(finals: Tok[], lead: number): Flag[] {
    interface Word { text: string; start: number; conf: number | null }
    const words: Word[] = [];
    let pos = 0;
    for (const t of finals) {
      let w = words[words.length - 1];
      if (!w || /^\s/u.test(t.text)) { w = { text: "", start: pos, conf: Infinity }; words.push(w); }
      w.text += t.text;
      w.conf = w.conf === null || t.confidence === undefined ? null : Math.min(w.conf, t.confidence);
      pos += t.text.length;
    }
    let best: { start: number; end: number; conf: number } | null = null;
    for (const w of words) {
      if (w.conf === null || !(w.conf < this.o.flagConfidence)) continue;
      let first = -1, last = -1;
      for (let i = 0; i < w.text.length;) {
        const cp = String.fromCodePoint(w.text.codePointAt(i)!);
        if (WORD_CHAR.test(cp)) { if (first < 0) first = i; last = i + cp.length; }
        i += cp.length;
      }
      if (first < 0) continue;
      if ((w.text.slice(first, last).match(/\p{L}/gu) ?? []).length < 2) continue;
      if (!best || w.conf < best.conf) best = { start: w.start + first - lead, end: w.start + last - lead, conf: w.conf };
    }
    return best ? [{ n: 0, start: best.start, end: best.end }] : [];
  }
}
