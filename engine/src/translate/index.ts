import Anthropic from "@anthropic-ai/sdk";
import { GoogleGenAI } from "@google/genai";
import type { Config } from "../config.js";
import { ClaudeAlternatives, ClaudeTranslator } from "./claude.js";
import { FirstTextFallback } from "./first-text-fallback.js";
import type { LogFn } from "../server.js";
import { GeminiAlternatives, GeminiTranslator, type GeminiClient } from "./gemini.js";
import type { AlternativesProvider, Translator } from "./types.js";

/**
 * Rule 12: a short timeout and at most one retry; the SDK defaults are far too long for live
 * speech. M-a: 8 s for now; Task 12 tunes it against measured latencies.
 */
const TIMEOUT_MS = 8_000;
/**
 * R99: the Gemini SDK also sends its timeout to the server as the request's deadline, and the
 * server answers HTTP 400 ("Minimum allowed deadline is 10s") to a shorter one. With 8 s every
 * translation failed on the deployed engine. 10 s is the shortest deadline the server takes.
 */
const GEMINI_TIMEOUT_MS = 10_000;

/**
 * Builds the translation and alternatives stages of the vendor TRANSLATION_VENDOR names, on one
 * client of that vendor's SDK. The other vendor's client is never built, so its key may be absent.
 */
export function makeTranslation(cfg: Config, log?: LogFn): { translator: Translator; alternatives: AlternativesProvider } {
  switch (cfg.translationVendor) {
    case "gemini": {
      // HttpOptions.timeout bounds each attempt, a streamed body included; retryOptions.attempts
      // counts the first request, so 2 is at most one retry. The SDK retries an HTTP 408, 429,
      // 500, 502, 503, 504 or 529, and an attempt that timed out before the response began.
      const client: GeminiClient = new GoogleGenAI({
        apiKey: cfg.geminiApiKey,
        httpOptions: { timeout: GEMINI_TIMEOUT_MS, retryOptions: { attempts: 2 } },
      });
      const main = new GeminiTranslator(client, cfg);
      if (cfg.translationFallbackModel === "" || cfg.translationFallbackModel === cfg.translationModel) {
        return { translator: main, alternatives: new GeminiAlternatives(client, cfg) };
      }
      // The strong model may stall or fail at the start; the fast model then translates instead.
      // The word alternatives always run on the fast model.
      const fast: Config = { ...cfg, translationModel: cfg.translationFallbackModel, geminiThinkingLevel: cfg.translationFallbackThinkingLevel };
      return {
        translator: new FirstTextFallback(main, new GeminiTranslator(client, fast), cfg.translationFirstTextMs,
          reason => {
            // A failing log must never fail the translation.
            try { log?.("translation_fallback", { reason }); } catch { /* ignored */ }
          }),
        alternatives: new GeminiAlternatives(client, fast),
      };
    }
    case "claude": {
      const client = new Anthropic({ apiKey: cfg.anthropicApiKey, timeout: TIMEOUT_MS, maxRetries: 1 });
      return { translator: new ClaudeTranslator(client, cfg), alternatives: new ClaudeAlternatives(client, cfg) };
    }
  }
}
