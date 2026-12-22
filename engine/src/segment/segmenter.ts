import type { Flag, Lang, Who } from "../protocol.js";
import type { SttToken } from "../stt/types.js";
import { hasLetters, hasSpeech, normalizeForCompare } from "../text/normalize.js";
import { NUMBER_STOP, SENTENCE_END, sentHead, wordsOf } from "./early.js";

export type SegEvent =
  | { kind: "partial"; id: string; who: Who; lang: Lang; text: string; splitFrom?: string }
  | { kind: "final"; id: string; who: Who; lang: Lang; text: string; flags: Flag[]; splitFrom?: string;
      /** This final went out before the vendor's commit. */
      early?: true }
  | { kind: "dropped"; id: string; reason: "noise" };

interface Tok { text: string; language?: string; confidence?: number; arrival: number }
interface Open { id: string; finals: Tok[]; forced: Who | null; lastKey: string | null; from: string | null }

const WORD_CHAR = /[\p{L}\p{M}\p{N}]/u;
const textOf = (toks: Tok[]): string => toks.map(t => t.text).join("").trim();

export class Segmenter {
  private open: Open | null = null;
  private tail: Tok[] = [];
  private forced: Who | null = null;
  private counter = 0;
  private prevWho: Who | null = null;
  /** Keys of the words that went out early since the last endpoint. */
  private sent: string[] = [];
  /** A partial stopped agreeing with what went out, or `holdEarly` was called: nothing (more) goes out early before the endpoint. */
  private frozen = false;
  /** For each sentence end of the last tail: the keys of all words up to it (`sent` included), and since when they are the same. */
  private since = new Map<string, number>();

  constructor(private readonly o: {
    mine: Lang; guest: Lang; flagConfidence: number; maxUtteranceMs: number; lookbackMs: number; now: () => number;
    /** A sentence of the hypothesis goes out once `afterWords` words follow it and it is the same for `stableMs`; absent: never before the commit. */
    early?: { afterWords: number; stableMs: number };
    /**
     * For the log, at each endpoint at which words had gone out early: how many words had gone out (`sent`), how many
     * words left the commit for them (`removed`), whether none did (`whole`), and whether early sending had stopped (`frozen`).
     */
    onReconciled?: (counts: { sent: number; removed: number; whole: boolean; frozen: boolean }) => void;
  }) {}

  forceWho(who: Who | null): void { this.forced = who; }

  /**
   * The open utterance began while the app was speaking: nothing of it goes out early, for the echo test needs
   * the whole run. It lasts until the next endpoint. Nothing changes once a sentence of this run has gone out.
   */
  holdEarly(): void {
    if (this.open && this.sent.length === 0) this.frozen = true;
  }

  push(tokens: SttToken[]): SegEvent[] {
    const now = this.o.now();
    const events: SegEvent[] = [];
    this.tail = [];
    let endpoint = false;

    for (const t of this.withoutSent(tokens)) {
      if (t.endpoint) {
        endpoint = true;
        if (!this.open && this.tail.length > 0) this.openNew([]);
        if (this.open) {
          // finals if any, else this message's own non-final tokens; never an earlier push's tail
          events.push(...this.close(this.open, this.open.finals, this.open.finals.length === 0 ? this.tail : []));
        }
        this.open = null;
        this.tail = [];
        this.forgetSent();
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
        events.push(...this.close(open, open.finals, []));
        this.openNew(carried, open.from ?? open.id);
      }
    }

    if (!endpoint) {
      for (let pass = 0; pass < 2 && this.open && this.shouldCut(now); pass++) {
        events.push(...this.cut(now));
      }
    }

    const heard = textOf(this.tail) !== "";
    if (!this.open && heard) this.openNew([]);
    events.push(...this.sendEarly(now));
    if (this.open && this.open.finals.length === 0 && !heard && this.sent.length === 0) {
      // R39: no final tokens and the non-final text is gone: the recogniser withdrew its hypothesis.
      // Not after an early sentence: such a hypothesis shrinks and grows again, so the endpoint decides.
      events.push({ kind: "dropped", id: this.open.id, reason: "noise" });
      this.open = null;
      this.frozen = false; // nothing went out, so only `holdEarly` can have set it, for the utterance that is gone
    } else if (this.open) {
      const partial = this.partial(this.open);
      if (partial) events.push(partial);
    }
    return events;
  }

  flush(): SegEvent[] {
    this.forgetSent();
    if (!this.open) return [];
    const open = this.open;
    const events = this.close(open, open.finals, open.finals.length === 0 ? this.tail : []);
    this.open = null;
    this.tail = [];
    return events;
  }

  private forgetSent(): void {
    this.sent = [];
    this.frozen = false;
    this.since.clear();
  }

  /**
   * The message without the words at its head that went out early; one that carries the endpoint is a commit,
   * and keeps the sentences of that head that never went out. A partial that no longer agrees with them ends
   * early sending until the endpoint.
   */
  private withoutSent(tokens: SttToken[]): SttToken[] {
    if (this.sent.length === 0) return tokens;
    const endpoint = tokens.findIndex(t => t.endpoint);
    if (endpoint >= 0) {
      const commit = tokens.slice(0, endpoint);
      const { head, kept } = sentHead(commit, this.sent, this.o.guest, "commit");
      const left = [...kept.flatMap(([from, to]) => commit.slice(from, to)), ...commit.slice(head)];
      const removed = wordsOf(commit, this.o.guest).length - wordsOf(left, this.o.guest).length;
      this.o.onReconciled?.({ sent: this.sent.length, removed, whole: left.length === commit.length, frozen: this.frozen });
      return [...left, ...tokens.slice(endpoint)];
    }
    const { head, agrees } = sentHead(tokens, this.sent, this.o.guest, "partial");
    // which of its words went out is a guess from here on, so `sent` stays as it is and the commit decides
    if (!agrees) this.frozen = true;
    return tokens.slice(head);
  }

  /**
   * Sends the finished sentences of the hypothesis out as finals, up to the last one that is followed by
   * enough words and has been the same for long enough; the rest becomes the tail of a new utterance.
   */
  private sendEarly(now: number): SegEvent[] {
    const early = this.o.early;
    if (!early) return [];
    const open = this.open;
    const before = this.since;
    this.since = new Map();
    if (!open || open.forced || this.forced || this.frozen || open.finals.length > 0) return [];

    const total = wordsOf(this.tail, this.o.guest).length;
    let ready: { end: number; keys: string[] } | null = null;
    let end = 0;
    for (const sentence of this.sentences(this.tail)) {
      end += sentence.length;
      const last = sentence[sentence.length - 1]!.text.trim();
      if (!SENTENCE_END.test(last) || NUMBER_STOP.test(last)) continue;
      const keys = wordsOf(this.tail.slice(0, end), this.o.guest).map(w => w.key);
      if (keys.length === 0) continue; // punctuation alone says nothing
      const id = [...this.sent, ...keys].join(" ");
      const since = before.get(id) ?? now;
      this.since.set(id, since);
      if (total - keys.length >= early.afterWords && now - since >= early.stableMs) ready = { end, keys };
    }
    if (!ready) return [];

    const events = this.close(open, this.tail.slice(0, ready.end), [])
      .map((e): SegEvent => e.kind === "final" ? { ...e, flags: [], early: true } : e);
    this.sent.push(...ready.keys);
    this.tail = this.tail.slice(ready.end);
    this.openNew([]);
    return events;
  }

  private openNew(finals: Tok[], from: string | null = null): void {
    this.open = { id: `u${++this.counter}`, finals, forced: this.forced, lastKey: null, from };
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
    const events = this.close(open, head, []);
    this.open = null;
    if (rest.length > 0 || textOf(this.tail) !== "") {
      this.openNew(rest, open.from);
      this.open!.forced = open.forced; // same speech: the remainder keeps its parent's speaker even if forceWho changed since
    }
    return events;
  }

  private pairLang(t: Tok): Lang | null {
    return t.language === this.o.mine ? this.o.mine : t.language === this.o.guest ? this.o.guest : null;
  }

  /** Language of a word: character majority of its tagged tokens; null on tie or none, and for «alo» (a word of five letters or fewer). */
  private wordLang(toks: Tok[]): Lang | null {
    const text = textOf(toks);
    if (text.replace(/[^\p{L}]/gu, "").length <= 5 && this.isAlo(text)) return null;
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

  private attribute(open: Open, toks: Tok[], own: Lang | null = null): { who: Who; lang: Lang } {
    if (open.forced) return { who: open.forced, lang: open.forced === "me" ? this.o.mine : this.o.guest };
    const text = textOf(toks);
    // Digits only have no language, whatever the tags say: nothing decides, as for any such utterance.
    const spoken = hasSpeech(text) && !hasLetters(text) ? null : own ?? this.decide(toks);
    const lang = spoken ?? (this.prevWho === "guest" ? this.o.guest : this.o.mine);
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
    return { kind: "partial", id: open.id, who, lang, text, ...(open.from ? { splitFrom: open.from } : {}) };
  }

  /** Final tokens as sentences: one ends at a token ending in `. ? ! ؟ …`; tokens after the last such token form the last. */
  private sentences(finals: Tok[]): Tok[][] {
    const out: Tok[][] = [];
    let cur: Tok[] = [];
    for (const t of finals) {
      cur.push(t);
      if (SENTENCE_END.test(t.text.trimEnd())) { out.push(cur); cur = []; }
    }
    if (cur.length > 0) out.push(cur);
    return out;
  }

  /** True when every word is «alo» or «ألو»: Arabic «ألو» comes back written «Alo», so such a text has no language. */
  private isAlo(text: string): boolean {
    const alo = (words: string[]): boolean => words.length > 0 && words.every(w => w === "alo" || w === "الو");
    return alo(normalizeForCompare(text, this.o.mine)) || alo(normalizeForCompare(text, this.o.guest));
  }

  /** Language of a sentence: that of most of its words (a word with no language counts for neither); null on a tie or when no word has one. */
  private sentenceLang(toks: Tok[]): Lang | null {
    let m = 0, g = 0;
    let word: Tok[] = [];
    const count = (): void => {
      if (word.length === 0) return;
      const l = this.wordLang(word);
      if (l === this.o.mine) m++; else if (l === this.o.guest) g++;
    };
    for (const t of toks) {
      if (/^\s/u.test(t.text)) { count(); word = []; }
      word.push(t);
    }
    count();
    return m === g ? null : m > g ? this.o.mine : this.o.guest;
  }

  /** Consecutive sentences of one language form a group; a sentence with no language joins the group before it (after it, when first). */
  private groups(finals: Tok[]): { lang: Lang | null; toks: Tok[] }[] {
    const groups: { lang: Lang | null; toks: Tok[] }[] = [];
    let lead: Tok[] = [];
    for (const sentence of this.sentences(finals)) {
      const lang = this.sentenceLang(sentence);
      const last = groups[groups.length - 1];
      if (lang === null) {
        if (last) last.toks.push(...sentence); else lead.push(...sentence);
      } else if (last && last.lang === lang) {
        last.toks.push(...sentence);
      } else {
        groups.push({ lang, toks: [...lead, ...sentence] });
        lead = [];
      }
    }
    return groups.length === 0 ? [{ lang: null, toks: finals }] : groups;
  }

  private close(open: Open, finals: Tok[], tail: Tok[]): SegEvent[] {
    const whole = [...finals, ...tail].map(t => t.text).join("").trim();
    if (!hasSpeech(whole)) return [{ kind: "dropped", id: open.id, reason: "noise" }];
    const groups = tail.length === 0 && !open.forced ? this.groups(finals) : [{ lang: null, toks: finals }];
    const parent = open.from ?? open.id;
    return groups.map((g, i) => {
      const toks = i === groups.length - 1 ? [...g.toks, ...tail] : g.toks;
      const raw = toks.map(t => t.text).join("");
      const { who, lang } = this.attribute(open, toks, g.lang);
      this.prevWho = who;
      const lead = raw.length - raw.trimStart().length;
      const id = i === 0 ? open.id : `u${++this.counter}`;
      const from = i === 0 ? open.from : parent;
      return { kind: "final", id, who, lang, text: raw.trim(), flags: this.flags(g.toks, lead), ...(from ? { splitFrom: from } : {}) };
    });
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
