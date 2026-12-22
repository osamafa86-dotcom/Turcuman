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

/**
 * How many tokens at the head of `toks` are the words `sent`: the prefix of words with the smallest
 * edit distance to them. Among equals, one that ends in the last word sent; else one that ends a
 * sentence, for whole sentences went out; else the shortest.
 *
 * In doubt none, for a repeated word is better than lost speech. A partial that does not begin with the
 * first word sent (as it was or revised) is new or rewritten text. A commit has to be less than half of
 * the words sent, or less than one word, away.
 */
export function sentHead(toks: readonly { text: string }[], sent: readonly string[], lang: Lang, of: "partial" | "commit"): number {
  const words = wordsOf(toks, lang);
  const [first, firstSent, lastSent] = [words[0], sent[0], sent[sent.length - 1]];
  if (first === undefined || firstSent === undefined) return 0;
  if (of === "partial" && substitute(first.key, firstSent) === 1) return 0;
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
  return of === "commit" && best.distance >= Math.max(1, sent.length / 2) ? 0 : best.end;
}
