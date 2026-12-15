import { normalizeForCompare } from "../text/normalize.js";
import { stripMarkers } from "./prompt.js";
import type { AlternativesRequest } from "./types.js";

/**
 * What every alternatives provider shares, whatever the vendor: the prompt, the user text, the
 * output schema and the step that turns the model's JSON into exactly two usable words.
 */

const LANG_NAMES = { ar: "Arabic", tr: "Turkish", en: "English" } as const;

/** The model's output: { options: string[] }, nothing else. Plain JSON Schema. */
export const OPTIONS_SCHEMA = {
  type: "object",
  properties: { options: { type: "array", items: { type: "string" } } },
  required: ["options"],
  additionalProperties: false,
} as const;

export function alternativesSystemPrompt(lang: AlternativesRequest["lang"]): string {
  const name = LANG_NAMES[lang];
  return [
    `The sentence is speech in ${name} as a speech recogniser heard it. The heard word may have been misheard.`,
    `Give up to 4 words in ${name} that sound like the heard word and would make the sentence natural.`,
    "Return them in options, most likely first.",
    `Single words or short names only, in the ${name} script, with no explanations.`,
    ...(lang === "ar" ? ["For Arabic, write the words without diacritics, as a recogniser writes them."] : []),
  ].join("\n");
}

/** The single user turn: the last `contextExchanges` complete exchanges, the sentence and the heard word, without markers. */
export function alternativesUserText(req: AlternativesRequest, contextExchanges: number): string {
  const lines = req.context
    .filter(e => e.source.trim() !== "" && e.target.trim() !== "")
    .slice(-Math.max(0, contextExchanges))
    .flatMap(e => [stripMarkers(e.source), stripMarkers(e.target)]);
  return [
    ...(lines.length > 0 ? ["Earlier speech:", ...lines, ""] : []),
    `Sentence: ${stripMarkers(req.sentence)}`,
    `Heard word: ${stripMarkers(req.word)}`,
  ].join("\n");
}

/**
 * Parses the model's JSON text and keeps the first two options that differ from the heard word
 * and from each other (trimmed, compared without markers through normalizeForCompare).
 * Throws an Error with no transcript text in its message.
 */
export function pickAlternatives(text: string, req: AlternativesRequest): string[] {
  let options: string[];
  try {
    options = parseOptions(text);
  } catch (err) {
    throw new Error("alternatives output unparseable", { cause: err });
  }
  const key = (t: string): string => normalizeForCompare(stripMarkers(t), req.lang).join(" ");
  const seen = new Set<string>([key(req.word)]);
  const kept: string[] = [];
  for (const raw of options) {
    const o = raw.trim();
    const k = key(o);
    if (k === "" || seen.has(k)) continue;
    seen.add(k);
    kept.push(o);
  }
  if (kept.length < 2) throw new Error("fewer than two usable alternatives");
  return kept.slice(0, 2);
}

function parseOptions(text: string): string[] {
  const data: unknown = JSON.parse(text);
  const options = typeof data === "object" && data !== null ? (data as { options?: unknown }).options : undefined;
  if (!Array.isArray(options) || !options.every((o): o is string => typeof o === "string")) throw new Error("options is not a string array");
  return options;
}
