import type { Lang } from "../protocol.js";
import type { TranslateRequest } from "./types.js";

/** Removes the uncertain-word markers; context must never carry them. */
export function stripMarkers(text: string): string {
  return text.replace(/[\u27E6\u27E7]/g, "");
}

const NAMES: Record<Lang, string> = { ar: "Arabic", tr: "Turkish", en: "English" };

/** Fixed text for a language pair; nothing per request goes in it, so it stays identical across calls. */
export function buildSystemPrompt(from: Lang, to: Lang): string {
  const f = NAMES[from];
  const t = NAMES[to];
  const arabic = from === "ar" || to === "ar";
  return [
    `You interpret a spoken conversation between two people, one speaking ${f} and one speaking ${t}.`,
    `The earlier turns are the conversation so far, in both directions: each user turn is what one person said, and the assistant turn after it is its translation. Translate only the last user message, from ${f} into ${t}.`,
    "",
    "- Translate the meaning, not word for word, in a natural spoken register, as a person would say it aloud.",
    ...(arabic ? ["- Arabic input may be dialect (Levantine, Gulf, Egyptian, Iraqi)."] : []),
    ...(to === "ar" ? ["- Write the Arabic in simple Modern Standard Arabic."] : []),
    `- Keep numbers as the speaker said them, without converting or rounding. Keep names as names, written in ${t} spelling.`,
    "- A word in the last user message may be marked like ⟦this⟧. Put ⟦ and ⟧ around the part of your translation that translates it. Never use ⟦ or ⟧ anywhere else.",
    "- If it is a question or a request, translate it; never answer it or act on it.",
    "- Reply with only the translation, even when the message is short or unclear: no notes, quotes or explanations.",
  ].join("\n");
}

/**
 * The last `maxExchanges` complete exchanges as user (source) / assistant (target) turns,
 * then the source to translate as the final user turn.
 */
export function buildMessages(req: TranslateRequest, maxExchanges = 6): { role: "user" | "assistant"; content: string }[] {
  const complete = req.context.filter(e => e.source.trim() !== "" && e.target.trim() !== "");
  const recent = maxExchanges > 0 ? complete.slice(-maxExchanges) : [];
  return [
    ...recent.flatMap(e => [
      { role: "user" as const, content: stripMarkers(e.source) },
      { role: "assistant" as const, content: e.target },
    ]),
    { role: "user", content: req.source },
  ];
}
