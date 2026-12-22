import type { Lang } from "../protocol.js";
import { normalizeForCompare } from "../text/normalize.js";

/** A word with something to compare, and the index after its last token. */
export interface Word { key: string; end: number }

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
    if (key !== "") words.push({ key, end });
    else if (last) last.end = end;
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
 * edit distance to them. Among equals, the one that ends in the last word sent; else the shortest.
 */
export function sentHead(toks: readonly { text: string }[], sent: readonly string[], lang: Lang): number {
  const words = wordsOf(toks, lang);
  const lastSent = sent[sent.length - 1];
  // cost[j]: distance between the words so far and the first j of `sent`
  let cost = Array.from({ length: sent.length + 1 }, (_, j) => j);
  let best = { distance: cost[sent.length]!, exact: false, end: 0 };
  words.forEach((word, i) => {
    const next = [i + 1];
    sent.forEach((key, j) => next.push(Math.min(cost[j]! + substitute(word.key, key), cost[j + 1]! + 1, next[j]! + 1)));
    cost = next;
    const distance = cost[sent.length]!;
    const exact = word.key === lastSent;
    if (distance < best.distance || (distance === best.distance && exact && !best.exact)) best = { distance, exact, end: word.end };
  });
  return best.end;
}
