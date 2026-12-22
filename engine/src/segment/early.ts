import type { Lang } from "../protocol.js";
import { normalizeForCompare } from "../text/normalize.js";

export const SENTENCE_END = /[.?!؟…]$/u;

/** A word with something to compare, the index after its last token, and whether a sentence ends with it. */
export interface Word { key: string; end: number; endsSentence: boolean }

/**
 * The words of a token list: each runs up to the next token with leading whitespace. Punctuation
 * standing alone has no key and belongs to the word before it (to the first word, when it leads).
 */
export function wordsOf(toks: readonly { text: string }[], lang: Lang): Word[] {
  const words: Word[] = [];
  for (let i = 0; i < toks.length;) {
    let text = toks[i]!.text;
    let end = i + 1;
    while (end < toks.length && !/^\s/u.test(toks[end]!.text)) text += toks[end++]!.text;
    const key = normalizeForCompare(text, lang).join("");
    const last = words[words.length - 1];
    const endsSentence = SENTENCE_END.test(text.trimEnd());
    if (key !== "") words.push({ key, end, endsSentence });
    else if (last) { last.end = end; last.endsSentence ||= endsSentence; }
    i = end;
  }
  return words;
}

/** What it costs to read one word for another: half when they begin alike, for the recogniser then revised the word. */
function substitute(a: string, b: string): number {
  if (a === b) return 0;
  return a.length >= 3 && b.length >= 3 && a.slice(0, 3) === b.slice(0, 3) ? 0.5 : 1;
}

/** A message next to the words that went out early. */
export interface Compared {
  /** How many tokens the prefix of its words closest to all of them has. */
  head: number;
  /** How far that prefix is from all of them. */
  distance: number;
  /** It holds none but them: it has no more words, and all of it is nearer to a beginning of them than that prefix is to all of them. */
  inside: boolean;
  /** At most a quarter of the words compared differ: of that beginning when it is inside; of all of them when it is not, and then it is anchored too. */
  agrees: boolean;
  /** It begins with the first of them, as it was or revised. */
  anchored: boolean;
}

/**
 * Compares the words of `toks` with the words `sent`, by edit distance. The prefix closest to all of
 * `sent` is, among equals, one that ends in the last word sent; else one that ends a sentence, for
 * whole sentences went out; else the shortest. The beginning of `sent` closest to all of the message
 * is the shortest among equals.
 */
export function compare(toks: readonly { text: string }[], sent: readonly string[], lang: Lang): Compared {
  const words = wordsOf(toks, lang);
  const [first, firstSent, lastSent] = [words[0], sent[0], sent[sent.length - 1]];
  // cost[j]: distance between the words so far and the first j of `sent`
  let cost = Array.from({ length: sent.length + 1 }, (_, j) => j);
  let best = { distance: cost[sent.length]!, rank: 0, end: 0 };
  words.forEach((word, i) => {
    const next = [i + 1];
    sent.forEach((key, j) => next.push(Math.min(cost[j]! + substitute(word.key, key), cost[j + 1]! + 1, next[j]! + 1)));
    cost = next;
    const distance = cost[sent.length]!;
    const rank = word.key === lastSent ? 2 : word.endsSentence ? 1 : 0;
    if (distance < best.distance || (distance === best.distance && rank > best.rank)) best = { distance, rank, end: word.end };
  });
  const nearest = Math.min(...cost);
  const begun = cost.indexOf(nearest);
  const inside = words.length <= sent.length && nearest < best.distance;
  const anchored = first !== undefined && firstSent !== undefined && substitute(first.key, firstSent) < 1;
  // a text that holds all of them but begins with another word may be a later sentence that reads like them
  const agrees = inside ? nearest * 4 <= begun : anchored && best.distance * 4 <= sent.length;
  return { head: best.end, distance: best.distance, inside, agrees, anchored };
}

/**
 * The whole sentences among `words`, the head of a commit, that never went out, as token ranges: on
 * the cheapest alignment of `words` with `sent`, every word of such a sentence is added and none
 * stands for a word sent. Among equally cheap alignments it is the one with most words matched (equal
 * or revised), and among those the one that finds the words sent earliest.
 */
function unsent(words: readonly Word[], sent: readonly string[]): [from: number, to: number][] {
  interface Way { cost: number; matched: number }
  const step = (from: Way, cost: number): Way => ({ cost: from.cost + cost, matched: from.matched + (cost < 1 ? 1 : 0) });
  const better = (a: Way, b: Way): boolean => a.cost < b.cost || (a.cost === b.cost && a.matched > b.matched);
  // ways[i][j]: the best way from the first i words to the first j of `sent`
  const ways: Way[][] = [Array.from({ length: sent.length + 1 }, (_, j) => ({ cost: j, matched: 0 }))];
  for (const [i, word] of words.entries()) {
    const row: Way[] = [{ cost: i + 1, matched: 0 }];
    sent.forEach((key, j) => {
      const moves = [step(ways[i]![j + 1]!, 1), step(ways[i]![j]!, substitute(word.key, key)), step(row[j]!, 1)];
      row.push(moves.reduce((a, b) => better(b, a) ? b : a));
    });
    ways.push(row);
  }
  // back from the end; where two ways are as good, the later word is the added one
  const added = words.map(() => false);
  for (let i = words.length, j = sent.length; i > 0;) {
    const here = ways[i]![j]!;
    const leads = (way: Way): boolean => way.cost === here.cost && way.matched === here.matched;
    if (j === 0 || leads(step(ways[i - 1]![j]!, 1))) added[--i] = true;
    else if (leads(step(ways[i - 1]![j - 1]!, substitute(words[i - 1]!.key, sent[j - 1]!)))) { i--; j--; }
    else j--;
  }
  const kept: [number, number][] = [];
  let from = 0, all = true;
  words.forEach((word, i) => {
    all &&= added[i]!;
    if (!word.endsSentence) return;
    if (all) kept.push([from, word.end]);
    from = word.end;
    all = true;
  });
  return kept;
}

/**
 * How many tokens leave the head of a message because their words went out early, which token ranges
 * of that head are kept all the same, and whether the message agrees with what went out.
 *
 * A partial that agrees loses the prefix closest to what went out, or all of itself when it is inside.
 * One that does not agree loses that prefix when it is anchored and nothing when it is not, for then
 * it is new or rewritten text. A commit loses the prefix when it is less than half of the words sent,
 * or less than one word, away: in doubt nothing, for a repeated word is better than lost speech. And it
 * keeps the whole sentences of that prefix that never went out.
 */
export function sentHead(toks: readonly { text: string }[], sent: readonly string[], lang: Lang, of: "partial" | "commit"):
    { head: number; kept: [from: number, to: number][]; agrees: boolean } {
  const is = compare(toks, sent, lang);
  const { agrees } = is;
  if (of === "commit") {
    if (is.distance >= Math.max(1, sent.length / 2)) return { head: 0, kept: [], agrees };
    return { head: is.head, kept: unsent(wordsOf(toks.slice(0, is.head), lang), sent), agrees };
  }
  if (agrees && is.inside) return { head: toks.length, kept: [], agrees };
  return { head: agrees || is.anchored ? is.head : 0, kept: [], agrees };
}
