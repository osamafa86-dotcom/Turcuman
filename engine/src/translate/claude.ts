import type Anthropic from "@anthropic-ai/sdk";
import type { BetaMessageStreamParams, MessageCreateParamsNonStreaming as BetaMessageCreateParamsNonStreaming } from "@anthropic-ai/sdk/resources/beta/messages/messages";
import type { Config } from "../config.js";
import { normalizeForCompare } from "../text/normalize.js";
import { buildMessages, buildSystemPrompt, stripMarkers } from "./prompt.js";
import { TranslationError, type AlternativesProvider, type AlternativesRequest, type TranslateRequest, type Translator } from "./types.js";

/** The part of the SDK's MessageStream / BetaMessageStream that the translator uses. */
export interface TranslationStream extends AsyncIterable<Anthropic.MessageStreamEvent | Anthropic.Beta.BetaRawMessageStreamEvent> {
  finalMessage(): Promise<{ stop_reason: Anthropic.StopReason | Anthropic.Beta.BetaStopReason | null }>;
  abort(): void;
}

/** The part of the Anthropic client that the translator uses; a real `Anthropic` instance satisfies it. */
export interface TranslatorClient {
  messages: { stream(body: Anthropic.MessageStreamParams): TranslationStream };
  beta: { messages: { stream(body: BetaMessageStreamParams): TranslationStream } };
}

/** Exported for the bench's cost guard, which reserves the most a request can cost before it is sent. */
export const TRANSLATION_MAX_TOKENS = 4096;
const FALLBACK_BETA = "server-side-fallback-2026-07-01";

/**
 * Per-instance request options beyond the config. `speed: "fast"` is sent as the top-level
 * request parameter (fast mode; no beta flag on the default model). Unset: no `speed` field.
 * The engine itself never sets it; the bench compares it.
 */
export interface ClaudeRequestOptions { speed?: "fast" | "standard" }

/**
 * One streamed Messages API request per utterance. Thinking cannot be disabled on the default
 * model, so no `thinking` field is sent; effort is set explicitly. No sampling parameters.
 *
 * With `translationFallbacks: "default"` the request uses server-side fallback (beta): a refusal
 * is retried on a fallback model inside the same stream. If that happens after output has
 * started, the stream keeps the text already sent, marks the switch with a `fallback` content
 * block and the fallback model continues from that text, so every text delta is passed on as is.
 * A `refusal` stop reason on the final message means the whole chain declined.
 */
export class ClaudeTranslator implements Translator {
  constructor(private readonly client: TranslatorClient, private readonly cfg: Config, private readonly opts: ClaudeRequestOptions = {}) {}

  async *translate(req: TranslateRequest, signal: AbortSignal): AsyncGenerator<string> {
    if (signal.aborted) return;
    let stream: TranslationStream;
    try {
      stream = this.open(req);
    } catch (err) {
      throw new TranslationError("translation_failed", { cause: err });
    }
    const onAbort = (): void => stream.abort();
    signal.addEventListener("abort", onAbort, { once: true });
    let completed = false;
    let stopReason: Anthropic.StopReason | Anthropic.Beta.BetaStopReason | null;
    try {
      for await (const event of stream) {
        if (signal.aborted) return;
        if (event.type === "content_block_delta" && event.delta.type === "text_delta") yield event.delta.text;
      }
      if (signal.aborted) return;
      stopReason = (await stream.finalMessage()).stop_reason;
      completed = true;
    } catch (err) {
      if (signal.aborted) return;
      throw new TranslationError("translation_failed", { cause: err });
    } finally {
      signal.removeEventListener("abort", onAbort);
      if (!completed) stream.abort();
    }
    if (signal.aborted) return;
    if (stopReason === "end_turn" || stopReason === "stop_sequence") return;
    throw new TranslationError(stopReason === "refusal" ? "translation_declined" : "translation_failed");
  }

  private open(req: TranslateRequest): TranslationStream {
    const body = {
      model: this.cfg.translationModel,
      max_tokens: TRANSLATION_MAX_TOKENS,
      output_config: { effort: this.cfg.translationEffort },
      system: buildSystemPrompt(req.from, req.to),
      messages: buildMessages(req, this.cfg.contextExchanges),
      ...(this.opts.speed === undefined ? {} : { speed: this.opts.speed }),
    };
    if (this.cfg.translationFallbacks === "default") {
      return this.client.beta.messages.stream({ ...body, betas: [FALLBACK_BETA], fallbacks: "default" });
    }
    return this.client.messages.stream(body);
  }
}

/** The part of a Message / BetaMessage that the alternatives provider reads. */
export interface AlternativesMessage {
  stop_reason: Anthropic.StopReason | Anthropic.Beta.BetaStopReason | null;
  content: Array<Anthropic.ContentBlock | Anthropic.Beta.BetaContentBlock>;
}

/** The part of the Anthropic client that the alternatives provider uses; a real `Anthropic` instance satisfies it. */
export interface AlternativesClient {
  messages: { create(body: Anthropic.MessageCreateParamsNonStreaming, options?: { signal?: AbortSignal }): PromiseLike<AlternativesMessage> };
  beta: { messages: { create(body: BetaMessageCreateParamsNonStreaming, options?: { signal?: AbortSignal }): PromiseLike<AlternativesMessage> } };
}

/** Exported for the bench's cost guard (see TRANSLATION_MAX_TOKENS). */
export const ALTERNATIVES_MAX_TOKENS = 1024;
const LANG_NAMES = { ar: "Arabic", tr: "Turkish", en: "English" } as const;
const OPTIONS_FORMAT = {
  type: "json_schema",
  schema: {
    type: "object",
    properties: { options: { type: "array", items: { type: "string" } } },
    required: ["options"],
    additionalProperties: false,
  },
} as const;

function alternativesSystemPrompt(lang: AlternativesRequest["lang"]): string {
  const name = LANG_NAMES[lang];
  return [
    `The sentence is speech in ${name} as a speech recogniser heard it. The heard word may have been misheard.`,
    `Give up to 4 words in ${name} that sound like the heard word and would make the sentence natural.`,
    "Return them in options, most likely first.",
    `Single words or short names only, in the ${name} script, with no explanations.`,
    ...(lang === "ar" ? ["For Arabic, write the words without diacritics, as a recogniser writes them."] : []),
  ].join("\n");
}

/**
 * One non-streaming Messages API call with a JSON-schema output format ({ options: string[] }).
 * Thinking cannot be disabled on the default model, so no `thinking` field is sent; effort is set
 * explicitly. No sampling parameters. Uses the same beta server-side fallback path as the translator.
 * Every failure throws an Error whose message has no transcript text; the original is its `cause`.
 */
export class ClaudeAlternatives implements AlternativesProvider {
  constructor(private readonly client: AlternativesClient, private readonly cfg: Config, private readonly opts: ClaudeRequestOptions = {}) {}

  async alternatives(req: AlternativesRequest, signal: AbortSignal): Promise<string[]> {
    if (signal.aborted) throw new Error("alternatives aborted", { cause: signal.reason });
    let message: AlternativesMessage;
    try {
      message = await this.send(req, signal);
    } catch (err) {
      throw new Error("alternatives request failed", { cause: err });
    }
    if (signal.aborted) throw new Error("alternatives aborted", { cause: signal.reason });
    if (message.stop_reason !== "end_turn") throw new Error(`alternatives stopped: ${message.stop_reason ?? "none"}`);
    let options: string[];
    try {
      options = parseOptions(message);
    } catch (err) {
      throw new Error("alternatives output unparseable", { cause: err });
    }
    const key = (text: string): string => normalizeForCompare(stripMarkers(text), req.lang).join(" ");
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

  private send(req: AlternativesRequest, signal: AbortSignal): PromiseLike<AlternativesMessage> {
    const lines = req.context
      .filter(e => e.source.trim() !== "" && e.target.trim() !== "")
      .slice(-Math.max(0, this.cfg.contextExchanges))
      .flatMap(e => [stripMarkers(e.source), stripMarkers(e.target)]);
    const user = [
      ...(lines.length > 0 ? ["Earlier speech:", ...lines, ""] : []),
      `Sentence: ${stripMarkers(req.sentence)}`,
      `Heard word: ${stripMarkers(req.word)}`,
    ].join("\n");
    const body = {
      model: this.cfg.translationModel,
      max_tokens: ALTERNATIVES_MAX_TOKENS,
      output_config: { effort: this.cfg.translationEffort, format: OPTIONS_FORMAT },
      system: alternativesSystemPrompt(req.lang),
      messages: [{ role: "user" as const, content: user }],
      ...(this.opts.speed === undefined ? {} : { speed: this.opts.speed }),
    };
    if (this.cfg.translationFallbacks === "default") {
      return this.client.beta.messages.create({ ...body, betas: [FALLBACK_BETA], fallbacks: "default" }, { signal });
    }
    return this.client.messages.create(body, { signal });
  }
}

function parseOptions(message: AlternativesMessage): string[] {
  const text = message.content.flatMap(b => (b.type === "text" ? [b.text] : [])).join("");
  const data: unknown = JSON.parse(text);
  const options = typeof data === "object" && data !== null ? (data as { options?: unknown }).options : undefined;
  if (!Array.isArray(options) || !options.every((o): o is string => typeof o === "string")) throw new Error("options is not a string array");
  return options;
}
