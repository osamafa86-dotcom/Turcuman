import type Anthropic from "@anthropic-ai/sdk";
import type { BetaMessageStreamParams } from "@anthropic-ai/sdk/resources/beta/messages/messages";
import type { Config } from "../config.js";
import { buildMessages, buildSystemPrompt } from "./prompt.js";
import { TranslationError, type TranslateRequest, type Translator } from "./types.js";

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
