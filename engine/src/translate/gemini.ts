import {
  FinishReason, HarmBlockThreshold, HarmCategory, ThinkingLevel,
  type Content, type GenerateContentConfig, type GenerateContentParameters, type GenerateContentResponse, type SafetySetting,
} from "@google/genai";
import type { Config, GeminiThinkingLevel } from "../config.js";
import { alternativesSystemPrompt, alternativesUserText, OPTIONS_SCHEMA, pickAlternatives } from "./alternatives.js";
import { buildMessages, buildSystemPrompt, stripMarkers } from "./prompt.js";
import { TranslationError, type AlternativesProvider, type AlternativesRequest, type TranslateRequest, type Translator } from "./types.js";

/** The part of `GoogleGenAI` the two Gemini stages use; a real `GoogleGenAI` instance satisfies it. */
export interface GeminiClient {
  models: {
    generateContentStream(params: GenerateContentParameters): Promise<AsyncGenerator<GenerateContentResponse>>;
    generateContent(params: GenerateContentParameters): Promise<GenerateContentResponse>;
  };
}

const MAX_OUTPUT_TOKENS = 2048;
const ALT_MAX_OUTPUT_TOKENS = 1024;

const THINKING_LEVELS: Record<GeminiThinkingLevel, ThinkingLevel> = {
  minimal: ThinkingLevel.MINIMAL,
  low: ThinkingLevel.LOW,
  medium: ThinkingLevel.MEDIUM,
  high: ThinkingLevel.HIGH,
};

/** Speech between two people is translated whatever it says: the four adjustable filters are off. */
const SAFETY_SETTINGS: SafetySetting[] = [
  HarmCategory.HARM_CATEGORY_HARASSMENT,
  HarmCategory.HARM_CATEGORY_HATE_SPEECH,
  HarmCategory.HARM_CATEGORY_SEXUALLY_EXPLICIT,
  HarmCategory.HARM_CATEGORY_DANGEROUS_CONTENT,
].map(category => ({ category, threshold: HarmBlockThreshold.BLOCK_NONE }));

/** Finish reasons that mean the model declined the content rather than failed. */
const DECLINED: ReadonlySet<FinishReason> = new Set([
  FinishReason.SAFETY, FinishReason.PROHIBITED_CONTENT, FinishReason.BLOCKLIST, FinishReason.SPII, FinishReason.RECITATION,
]);

const MARKER = /[⟦⟧]/;

/**
 * What both Gemini stages send besides their own output settings: the thinking level from the
 * settings (never a thinking budget, which the lite models refuse), safety filters off, the abort
 * signal and no automatic continuation. No sampling parameters, as for Claude.
 */
function baseConfig(cfg: Config, systemInstruction: string, abortSignal: AbortSignal): GenerateContentConfig {
  return {
    systemInstruction,
    thinkingConfig: { thinkingLevel: THINKING_LEVELS[cfg.geminiThinkingLevel] },
    safetySettings: SAFETY_SETTINGS,
    abortSignal,
    // R81: one request per call. Left on, the SDK would resend on a CONTINUATION finish reason,
    // each time with its own timeout, retry and bill; here CONTINUATION is an ordinary failure.
    automaticContinuation: false,
  };
}

/** The text of a response's first candidate, without thought parts. */
function partsText(response: GenerateContentResponse): string[] {
  return (response.candidates?.[0]?.content?.parts ?? []).flatMap(p => (p.thought || p.text === undefined ? [] : [p.text]));
}

/**
 * One streamed request per utterance (models.generateContentStream). The outcome is decided once
 * the stream has ended, from the last finish reason and any prompt block reason.
 *
 * Marker guard: these models sometimes put ⟦ ⟧ around a word although the source marked none. When
 * the source has no marker, both characters are removed from every delta (and a delta left empty is
 * not yielded); when it has one, deltas pass through as they are.
 */
export class GeminiTranslator implements Translator {
  constructor(private readonly client: GeminiClient, private readonly cfg: Config) {}

  async *translate(req: TranslateRequest, signal: AbortSignal): AsyncGenerator<string> {
    if (signal.aborted) return;
    // The request has its own controller, so that a consumer that stops early also ends it.
    const request = new AbortController();
    const onAbort = (): void => request.abort();
    signal.addEventListener("abort", onAbort, { once: true });
    const guard = !MARKER.test(req.source);
    let finishReason: FinishReason | undefined;
    let blocked = false;
    let yielded = false;
    let completed = false;
    try {
      const stream = await this.client.models.generateContentStream(this.params(req, request.signal));
      for await (const chunk of stream) {
        if (signal.aborted) return;
        if (chunk.promptFeedback?.blockReason !== undefined) blocked = true;
        finishReason = chunk.candidates?.[0]?.finishReason ?? finishReason;
        for (const part of partsText(chunk)) {
          const delta = guard ? stripMarkers(part) : part;
          if (delta === "") continue;
          yielded = true;
          yield delta;
          if (signal.aborted) return;
        }
      }
      completed = true;
    } catch (err) {
      if (signal.aborted) return;
      throw new TranslationError("translation_failed", { cause: err });
    } finally {
      signal.removeEventListener("abort", onAbort);
      if (!completed) request.abort();
    }
    if (signal.aborted) return;
    if (blocked) throw new TranslationError("translation_declined");
    if (finishReason === FinishReason.STOP && yielded) return;
    if (finishReason !== undefined && DECLINED.has(finishReason)) throw new TranslationError("translation_declined");
    throw new TranslationError("translation_failed");
  }

  private params(req: TranslateRequest, abortSignal: AbortSignal): GenerateContentParameters {
    const contents: Content[] = buildMessages(req, this.cfg.contextExchanges)
      .map(m => ({ role: m.role === "assistant" ? "model" : "user", parts: [{ text: m.content }] }));
    return {
      model: this.cfg.translationModel,
      contents,
      config: { ...baseConfig(this.cfg, buildSystemPrompt(req.from, req.to), abortSignal), maxOutputTokens: MAX_OUTPUT_TOKENS },
    };
  }
}

/**
 * One non-streaming request (models.generateContent) with JSON output ({ options: string[] }),
 * the same prompt, user text and filtering as ClaudeAlternatives. Every failure throws an Error
 * whose message has no transcript text; the original is its `cause`.
 */
export class GeminiAlternatives implements AlternativesProvider {
  constructor(private readonly client: GeminiClient, private readonly cfg: Config) {}

  async alternatives(req: AlternativesRequest, signal: AbortSignal): Promise<string[]> {
    if (signal.aborted) throw new Error("alternatives aborted", { cause: signal.reason });
    let response: GenerateContentResponse;
    try {
      response = await this.client.models.generateContent({
        model: this.cfg.translationModel,
        contents: [{ role: "user", parts: [{ text: alternativesUserText(req, this.cfg.contextExchanges) }] }],
        config: {
          ...baseConfig(this.cfg, alternativesSystemPrompt(req.lang), signal),
          maxOutputTokens: ALT_MAX_OUTPUT_TOKENS,
          responseMimeType: "application/json",
          responseJsonSchema: OPTIONS_SCHEMA,
        },
      });
    } catch (err) {
      throw new Error("alternatives request failed", { cause: err });
    }
    if (signal.aborted) throw new Error("alternatives aborted", { cause: signal.reason });
    const blockReason = response.promptFeedback?.blockReason;
    if (blockReason !== undefined) throw new Error(`alternatives blocked: ${blockReason}`);
    const finishReason = response.candidates?.[0]?.finishReason;
    if (finishReason !== FinishReason.STOP) throw new Error(`alternatives stopped: ${finishReason ?? "none"}`);
    return pickAlternatives(partsText(response).join(""), req);
  }
}
