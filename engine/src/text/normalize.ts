import type { Lang } from "../protocol.js";

const ARABIC_MARKS = /[ً-ْٰـ]/g; // diacritics, dagger alef, tatweel
const WORD = /[\p{L}\p{N}\p{M}]+/gu;

/** Lowercase words for comparison: no punctuation, diacritics, tatweel or circumflex. */
export function normalizeForCompare(text: string, lang: Lang): string[] {
  const folded = text
    .normalize("NFKC")
    .replace(ARABIC_MARKS, "")
    .replace(/[أإآ]/g, "ا")
    .replace(/ى/g, "ي")
    .normalize("NFD")
    .replace(/̂/g, "")
    .normalize("NFC");
  const lower = lang === "tr" ? folded.toLocaleLowerCase("tr") : folded.toLowerCase();
  return lower.match(WORD) ?? [];
}

/** True when the text contains at least one letter in any script. */
export function hasLetters(text: string): boolean {
  return /\p{L}/u.test(text);
}

/** True when the text contains at least one letter or digit in any script: a number alone is speech. */
export function hasSpeech(text: string): boolean {
  return /[\p{L}\p{N}]/u.test(text);
}
