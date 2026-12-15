import type Anthropic from "@anthropic-ai/sdk";
import type { BetaMessageStreamParams, MessageCreateParamsNonStreaming as BetaMessageCreateParamsNonStreaming } from "@anthropic-ai/sdk/resources/beta/messages/messages";
import type { Config } from "../config.js";
import { alternativesSystemPrompt, alternativesUserText, OPTIONS_SCHEMA, pickAlternatives } from "./alternatives.js";
import { buildMessages, buildSystemPrompt } from "./prompt.js";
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

const MAX_TOKENS = 4096;
const FALLBACK_BETA = "server-side-fallback-2026-07-01";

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
  constructor(private readonly client: TranslatorClient, private readonly cfg: Config) {}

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
      max_tokens: MAX_TOKENS,
      output_config: { effort: this.cfg.translationEffort },
      system: buildSystemPrompt(req.from, req.to),
      messages: buildMessages(req, this.cfg.contextExchanges),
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

const ALT_MAX_TOKENS = 1024;
const OPTIONS_FORMAT = { type: "json_schema", schema: OPTIONS_SCHEMA } as const;

/**
 * One non-streaming Messages API call with a JSON-schema output format ({ options: string[] }).
 * Thinking cannot be disabled on the default model, so no `thinking` field is sent; effort is set
 * explicitly. No sampling parameters. Uses the same beta server-side fallback path as the translator.
 * Every failure throws an Error whose message has no transcript text; the original is its `cause`.
 */
export class ClaudeAlternatives implements AlternativesProvider {
  constructor(private readonly client: AlternativesClient, private readonly cfg: Config) {}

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
    return pickAlternatives(message.content.flatMap(b => (b.type === "text" ? [b.text] : [])).join(""), req);
  }

  private send(req: AlternativesRequest, signal: AbortSignal): PromiseLike<AlternativesMessage> {
    const user = alternativesUserText(req, this.cfg.contextExchanges);
    const body = {
      model: this.cfg.translationModel,
      max_tokens: ALT_MAX_TOKENS,
      output_config: { effort: this.cfg.translationEffort, format: OPTIONS_FORMAT },
      system: alternativesSystemPrompt(req.lang),
      messages: [{ role: "user" as const, content: user }],
    };
    if (this.cfg.translationFallbacks === "default") {
      return this.client.beta.messages.create({ ...body, betas: [FALLBACK_BETA], fallbacks: "default" }, { signal });
    }
    return this.client.messages.create(body, { signal });
  }
}
