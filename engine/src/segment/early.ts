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

/** The cheapest way to read one word list for another: what it costs, and how many words it finds again (as they were or revised). */
interface Alignment { cost: number; matched: number }

/** The cheapest; among equals the one with the most words in common. */
const cheapest = (...ways: Alignment[]): Alignment =>
  ways.reduce((a, b) => b.cost < a.cost || (b.cost === a.cost && b.matched > a.matched) ? b : a);

/**
 * How many tokens at the head of `toks` are the words `sent`: the prefix of words with the smallest
 * edit distance to them. Among equals, one that ends in the last word sent; else one that ends a
 * sentence, for whole sentences went out; else the shortest. None when even the best has no word in
 * common with them (it is new text) or is further away than `maxDistance`.
 */
export function sentHead(toks: readonly { text: string }[], sent: readonly string[], lang: Lang, maxDistance = Infinity): number {
  const lastSent = sent[sent.length - 1];
  // row[j]: the words so far against the first j of `sent`
  let row: Alignment[] = Array.from({ length: sent.length + 1 }, (_, j) => ({ cost: j, matched: 0 }));
  let best = { ...row[sent.length]!, rank: 0, end: 0 };
  wordsOf(toks, lang).forEach((word, i) => {
    const next: Alignment[] = [{ cost: i + 1, matched: 0 }];
    sent.forEach((key, j) => {
      const swap = substitute(word.key, key);
      const [before, above, left] = [row[j]!, row[j + 1]!, next[j]!];
      next.push(cheapest(
        { cost: before.cost + swap, matched: before.matched + (swap < 1 ? 1 : 0) },
        { cost: above.cost + 1, matched: above.matched },
        { cost: left.cost + 1, matched: left.matched },
      ));
    });
    row = next;
    const whole = row[sent.length]!;
    const rank = word.key === lastSent ? 2 : word.endsSentence ? 1 : 0;
    if (whole.cost < best.cost || (whole.cost === best.cost && rank > best.rank)) best = { ...whole, rank, end: word.end };
  });
  return best.matched === 0 || best.cost > maxDistance ? 0 : best.end;
}
