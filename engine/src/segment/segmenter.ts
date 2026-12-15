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
    const prevTail = this.tail;
    this.tail = [];
    let endpoint = false;

    for (const t of tokens) {
      if (t.endpoint) {
        endpoint = true;
        if (this.open) {
          const useTail = this.open.finals.length === 0;
          const tail = this.tail.length > 0 ? this.tail : prevTail;
          events.push(this.close(this.open, this.open.finals, useTail ? tail : []));
        }
        this.open = null;
        this.tail = [];
        continue;
      }
      const tok: Tok = { text: t.text, language: t.language, confidence: t.confidence, arrival: now };
      if (!t.isFinal) { this.tail.push(tok); continue; }
      if (!this.open) this.openNew([]);
      const open = this.open!;
      if (this.switchesLanguage(open, tok)) {
        const carried = open.finals.pop()!;
        events.push(this.close(open, open.finals, []));
        this.openNew([carried]);
      }
      this.open!.finals.push(tok);
    }

    if (!endpoint) {
      for (let pass = 0; pass < 2 && this.open && this.shouldCut(now); pass++) {
        events.push(...this.cut(now));
      }
    }

    if (!this.open && this.tail.length > 0) this.openNew([]);
    if (this.open) {
      const partial = this.partial(this.open);
      if (partial) events.push(partial);
    }
    return events;
  }

  flush(): SegEvent[] {
    if (!this.open) return [];
    const open = this.open;
    const ev = this.close(open, open.finals, this.tail);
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
    let at = open.finals.length;
    for (let i = open.finals.length - 1; i >= 0; i--) {
      const t = open.finals[i]!;
      if (t.arrival < now - this.o.lookbackMs) break;
      if (SENTENCE_END.test(t.text.trimEnd())) { at = i + 1; break; }
    }
    const head = open.finals.slice(0, at);
    const rest = open.finals.slice(at);
    const ev = this.close(open, head, []);
    this.open = null;
    if (rest.length > 0 || this.tail.length > 0) {
      this.openNew(rest);
      this.open!.forced = open.forced;
    }
    return [ev];
  }

  private pairLang(t: Tok): Lang | null {
    return t.language === this.o.mine ? this.o.mine : t.language === this.o.guest ? this.o.guest : null;
  }

  /** Two consecutive final tokens (the open utterance's last and the new one) both in the other pair language. */
  private switchesLanguage(open: Open, next: Tok): boolean {
    if (open.forced || this.forced || open.finals.length < 2) return false;
    const last = open.finals[open.finals.length - 1]!;
    const a = this.pairLang(last), b = this.pairLang(next);
    if (!a || !b) return false;
    const decided = this.decide(open.finals.slice(0, -1));
    return decided !== null && a !== decided && b !== decided;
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
