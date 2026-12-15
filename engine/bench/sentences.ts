import { readFileSync } from "node:fs";
import { z } from "zod";
import type { Lang } from "../src/protocol.js";
import { words } from "./checks.js";

/**
 * One written test sentence. A flagged sentence marks exactly one word as the session would send
 * it (`⟦word⟧`) and lists `expect`: stems of that word's counterpart in the target language, any
 * of which inside the translation's marked span counts as the marker kept.
 */
export interface BenchSentence { id: string; from: Lang; to: Lang; scene?: string; text: string; expect?: string[] }

const lang = z.enum(["ar", "tr", "en"]);
const sentenceSchema = z.object({
  id: z.string().regex(/^[a-z]{2}-\d{2}$/),
  from: lang,
  to: lang,
  scene: z.string().optional(),
  text: z.string().min(1),
  expect: z.array(z.string().min(1)).min(1).optional(),
}).strict();

/** The pairs the engine translates: Arabic to the guest's language and back. */
export const PAIRS: readonly string[] = ["ar→tr", "ar→en", "tr→ar", "en→ar"];
export const MIN_WORDS = 4;
export const MAX_WORDS = 25;
const FLAGGED = /^[^⟦⟧]*⟦([^⟦⟧\s]+)⟧[^⟦⟧]*$/u;

/** The flagged word of a sentence, or undefined when it has no markers. */
export function flaggedWord(text: string): string | undefined {
  return FLAGGED.exec(text)?.[1];
}

/** Validates a parsed sentence set; throws one error listing every problem. */
export function validateSentences(data: unknown): BenchSentence[] {
  const list = z.array(sentenceSchema).min(1).parse(data);
  const problems: string[] = [];
  const ids = new Set<string>();
  for (const s of list) {
    if (ids.has(s.id)) problems.push(`${s.id}: duplicate id`);
    ids.add(s.id);
    if (!PAIRS.includes(`${s.from}→${s.to}`)) problems.push(`${s.id}: pair ${s.from}→${s.to} is not one the engine translates`);
    const n = words(s.text);
    if (n < MIN_WORDS || n > MAX_WORDS) problems.push(`${s.id}: ${n} words, expected ${MIN_WORDS}–${MAX_WORDS}`);
    const marked = /[⟦⟧]/u.test(s.text);
    if (marked && flaggedWord(s.text) === undefined) problems.push(`${s.id}: markers must wrap exactly one word, once`);
    if (marked && s.expect === undefined) problems.push(`${s.id}: a flagged sentence needs expect`);
    if (!marked && s.expect !== undefined) problems.push(`${s.id}: expect without a flagged word`);
  }
  if (problems.length > 0) throw new Error(`bad sentence set:\n${problems.join("\n")}`);
  return list.map(s => {
    const out: BenchSentence = { id: s.id, from: s.from, to: s.to, text: s.text };
    if (s.scene !== undefined) out.scene = s.scene;
    if (s.expect !== undefined) out.expect = s.expect;
    return out;
  });
}

export function loadSentences(path: string | URL): BenchSentence[] {
  return validateSentences(JSON.parse(readFileSync(path, "utf8")));
}
