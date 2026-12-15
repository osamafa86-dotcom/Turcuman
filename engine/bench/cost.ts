import { readFileSync } from "node:fs";
import { z } from "zod";
import type { SttFactory, SttStream } from "../src/stt/types.js";
import type { AlternativesClient, AlternativesMessage, TranslationStream, TranslatorClient } from "../src/translate/claude.js";

// ---------------------------------------------------------------------------------------------
// Prices (ruling R48): bench/prices.json, dated, with source URLs. Claude in USD per million
// tokens, ElevenLabs in USD per 1000 characters, Soniox in USD per hour of audio. A null price
// is counted at a conservative fallback and a warning is printed.
// ---------------------------------------------------------------------------------------------

const rate = z.number().nonnegative();
export const pricesSchema = z.object({
  checked: z.string().min(1),
  sources: z.record(z.string(), z.string()),
  units: z.record(z.string(), z.string()).optional(),
  todo: z.string().optional(),
  claude: z.record(z.string(), z.object({ in: rate, out: rate, fastIn: rate.optional(), fastOut: rate.optional() })),
  elevenlabs: z.record(z.string(), rate.nullable()),
  soniox: z.object({ realtime: rate.nullable() }),
});
export type Prices = z.infer<typeof pricesSchema>;

export function loadPrices(path: string | URL): Prices {
  return pricesSchema.parse(JSON.parse(readFileSync(path, "utf8")));
}

/** The highest current Claude rate (Fable 5.2 / Mythos 5.2 fast mode), USD per million tokens. */
export const CLAUDE_FALLBACK = { in: 16, out: 80 } as const;
/** Above ElevenLabs' list prices for its low-latency models, USD per 1000 characters. */
export const ELEVENLABS_FALLBACK_PER_1K = 0.3;
/** Above Soniox's list price for real-time transcription, USD per hour of audio. */
export const SONIOX_FALLBACK_PER_HOUR = 1;
/** Input tokens added to the byte count of a request's text, for the wrapping the API adds. */
const CLAUDE_OVERHEAD_TOKENS = 200;

// ---------------------------------------------------------------------------------------------
// Guard
// ---------------------------------------------------------------------------------------------

export interface Spend { requests: number; inTokens: number; outTokens: number; chars: number; audioS: number; usd: number }
const emptySpend = (): Spend => ({ requests: 0, inTokens: 0, outTokens: 0, chars: 0, audioS: 0, usd: 0 });

/** A reservation for one request; settle it once with what the request really cost (or 0). */
export interface Ticket { settle(label: string, spend: Partial<Spend> & { usd: number }): void }

/** Thrown in place of a request that the guard refused; nothing was sent. */
export class BudgetExceeded extends Error {
  constructor(message: string) {
    super(message);
    this.name = "BudgetExceeded";
  }
}

/** True when `e` or any error in its `cause` chain is a BudgetExceeded. */
export function isBudgetExceeded(e: unknown): boolean {
  for (let x: unknown = e, depth = 0; x instanceof Error && depth < 8; x = x.cause, depth++) {
    if (x instanceof BudgetExceeded) return true;
  }
  return false;
}

/**
 * Running cost estimate with a hard stop. Every request first reserves the most it can cost;
 * a reservation that would take spent + reserved past `maxUsd` is refused, and from then on
 * every reservation is (the run stops before that request). Settling a ticket replaces its
 * reservation by the measured cost.
 */
export class CostGuard {
  /** Why the run stopped, once a reservation was refused. */
  stopped: string | undefined;
  private spent = 0;
  private reserved = 0;
  private readonly byLabel = new Map<string, Spend>();
  private readonly warned = new Set<string>();

  constructor(readonly prices: Prices, readonly maxUsd: number) {}

  get spentUsd(): number { return this.spent; }
  get warnings(): string[] { return [...this.warned]; }
  /** Spend per label, in the order labels first appeared. */
  get spend(): ReadonlyMap<string, Readonly<Spend>> { return this.byLabel; }

  reserve(usd: number, what: string): Ticket | undefined {
    if (this.stopped !== undefined) return undefined;
    const amount = Math.max(0, usd);
    if (this.spent + this.reserved + amount > this.maxUsd) {
      this.stopped = `cost cap: ${what} (up to $${amount.toFixed(4)}) would take the estimate past $${this.maxUsd.toFixed(2)}`;
      return undefined;
    }
    this.reserved += amount;
    let open = true;
    return {
      settle: (label, s) => {
        if (!open) return;
        open = false;
        this.reserved -= amount;
        this.spent += s.usd;
        const t = this.byLabel.get(label) ?? emptySpend();
        t.requests++;
        t.inTokens += s.inTokens ?? 0;
        t.outTokens += s.outTokens ?? 0;
        t.chars += s.chars ?? 0;
        t.audioS += s.audioS ?? 0;
        t.usd += s.usd;
        this.byLabel.set(label, t);
      },
    };
  }

  /** USD per million tokens for `model` at `speed`; unknown → CLAUDE_FALLBACK (or a higher listed rate), with a warning. */
  claudeRate(model: string, speed: "fast" | "standard" | undefined): { in: number; out: number } {
    const p = Object.hasOwn(this.prices.claude, model) ? this.prices.claude[model] : undefined;
    if (p !== undefined && speed !== "fast") return { in: p.in, out: p.out };
    if (p !== undefined && p.fastIn !== undefined && p.fastOut !== undefined) return { in: p.fastIn, out: p.fastOut };
    const listed = Object.values(this.prices.claude).flatMap(r => [[r.in, r.out], [r.fastIn ?? 0, r.fastOut ?? 0]]);
    const fallback = {
      in: Math.max(CLAUDE_FALLBACK.in, ...listed.map(r => r[0]!)),
      out: Math.max(CLAUDE_FALLBACK.out, ...listed.map(r => r[1]!)),
    };
    this.warn(`no Claude price for ${model}${speed === "fast" ? " (fast)" : ""} in prices.json; counted at the fallback ${fallback.in} / ${fallback.out} USD per million tokens`);
    return fallback;
  }

  /** USD per 1000 characters for an ElevenLabs model; null or unknown → the fallback, with a warning. */
  ttsRate(model: string): number {
    const p = Object.hasOwn(this.prices.elevenlabs, model) ? this.prices.elevenlabs[model] : undefined;
    if (p !== undefined && p !== null) return p;
    this.warn(`no ElevenLabs price for ${model} in prices.json; counted at the fallback ${ELEVENLABS_FALLBACK_PER_1K} USD per 1000 characters`);
    return ELEVENLABS_FALLBACK_PER_1K;
  }

  /** USD per hour of real-time audio; null → the fallback, with a warning. */
  sonioxRate(): number {
    const p = this.prices.soniox.realtime;
    if (p !== null) return p;
    this.warn(`no Soniox price in prices.json; counted at the fallback ${SONIOX_FALLBACK_PER_HOUR} USD per hour`);
    return SONIOX_FALLBACK_PER_HOUR;
  }

  private warn(message: string): void { this.warned.add(message); }
}

// ---------------------------------------------------------------------------------------------
// Claude: a client wrapper that reserves before each request and settles from its usage.
// ---------------------------------------------------------------------------------------------

export type ClaudeClient = TranslatorClient & AlternativesClient;

interface RequestBody {
  model: string;
  max_tokens: number;
  speed?: "fast" | "standard" | null;
  system?: unknown;
  messages: unknown;
}

interface IterationUsage { model?: string; input: number; cacheWrite: number; cacheRead: number; output: number }
/** What the API reported about one request. `output` is missing when the stream ended early. */
export interface ObservedUsage { input: number; cacheWrite: number; cacheRead: number; output?: number; iterations?: IterationUsage[] }

const num = (v: unknown): number | undefined => (typeof v === "number" && Number.isFinite(v) ? v : undefined);

function readIterations(v: unknown): IterationUsage[] | undefined {
  if (!Array.isArray(v) || v.length === 0) return undefined;
  return v.map((it: unknown) => {
    const o = (it ?? {}) as Record<string, unknown>;
    const r: IterationUsage = {
      input: num(o["input_tokens"]) ?? 0,
      cacheWrite: num(o["cache_creation_input_tokens"]) ?? 0,
      cacheRead: num(o["cache_read_input_tokens"]) ?? 0,
      output: num(o["output_tokens"]) ?? 0,
    };
    if (typeof o["model"] === "string") r.model = o["model"];
    return r;
  });
}

/** Reads a Message's (or BetaMessage's) `usage`; undefined when there is none. */
export function usageOfMessage(message: unknown): ObservedUsage | undefined {
  const u = (message as { usage?: unknown } | null)?.usage;
  if (u === null || typeof u !== "object") return undefined;
  const o = u as Record<string, unknown>;
  const r: ObservedUsage = {
    input: num(o["input_tokens"]) ?? 0,
    cacheWrite: num(o["cache_creation_input_tokens"]) ?? 0,
    cacheRead: num(o["cache_read_input_tokens"]) ?? 0,
  };
  const out = num(o["output_tokens"]);
  if (out !== undefined) r.output = out;
  const its = readIterations(o["iterations"]);
  if (its !== undefined) r.iterations = its;
  return r;
}

/** The most a request can cost: every byte of its text as one input token, plus max_tokens of output. */
export function claudeUpperBound(guard: CostGuard, body: RequestBody): number {
  const text = JSON.stringify([body.system ?? "", body.messages]);
  const inTokens = Buffer.byteLength(text, "utf8") + CLAUDE_OVERHEAD_TOKENS;
  const r = guard.claudeRate(body.model, body.speed ?? undefined);
  return (inTokens * r.in + body.max_tokens * r.out) / 1e6;
}

/**
 * The cost of a request from what the API reported. No usage at all (no message was started, as
 * for an HTTP error) costs nothing; a stream that ended before its output count is charged
 * max_tokens of output. Server-side fallback hops (`usage.iterations`) are each priced at their
 * own model; cache writes at 1.25× and cache reads at 1× the input rate (an overestimate).
 */
export function claudeSpend(guard: CostGuard, body: RequestBody, observed: ObservedUsage | undefined): Spend {
  const s = emptySpend();
  s.requests = 1;
  if (observed === undefined) return s;
  const speed = body.speed ?? undefined;
  const parts: { model: string; speed: "fast" | "standard" | undefined; input: number; cacheWrite: number; cacheRead: number; output: number }[] =
    observed.iterations !== undefined
      ? observed.iterations.map(it => {
        const model = it.model ?? body.model;
        return { ...it, model, speed: model === body.model ? speed : undefined };
      })
      : [{ model: body.model, speed, input: observed.input, cacheWrite: observed.cacheWrite, cacheRead: observed.cacheRead, output: observed.output ?? body.max_tokens }];
  for (const p of parts) {
    const r = guard.claudeRate(p.model, p.speed);
    const inTok = p.input + p.cacheWrite + p.cacheRead;
    s.inTokens += inTok;
    s.outTokens += p.output;
    s.usd += ((p.input + 1.25 * p.cacheWrite + p.cacheRead) * r.in + p.output * r.out) / 1e6;
  }
  return s;
}

type StreamEvent = TranslationStream extends AsyncIterable<infer E> ? E : never;

/** Passes a stream through unchanged, watching its usage events; reports them once when iteration ends. */
class MeteredStream implements TranslationStream {
  private observed: ObservedUsage | undefined;
  private reported = false;

  constructor(private readonly inner: TranslationStream, private readonly report: (u: ObservedUsage | undefined) => void) {}

  async *[Symbol.asyncIterator](): AsyncGenerator<StreamEvent> {
    try {
      for await (const event of this.inner) {
        this.observe(event);
        yield event;
      }
    } finally {
      this.done();
    }
  }

  finalMessage(): ReturnType<TranslationStream["finalMessage"]> {
    return this.inner.finalMessage().then(m => {
      const u = usageOfMessage(m);
      if (u !== undefined) this.observed = u;
      this.done();
      return m;
    });
  }

  abort(): void { this.inner.abort(); }

  private observe(event: StreamEvent): void {
    if (event.type === "message_start") {
      // Its output_tokens is a placeholder (usually 1): the count comes with message_delta.
      const u = usageOfMessage(event.message);
      this.observed = { input: u?.input ?? 0, cacheWrite: u?.cacheWrite ?? 0, cacheRead: u?.cacheRead ?? 0 };
    } else if (event.type === "message_delta" && this.observed !== undefined) {
      const u = event.usage as unknown as Record<string, unknown>;
      const input = num(u["input_tokens"]);
      if (input !== undefined) this.observed.input = input;
      const w = num(u["cache_creation_input_tokens"]);
      if (w !== undefined) this.observed.cacheWrite = w;
      const r = num(u["cache_read_input_tokens"]);
      if (r !== undefined) this.observed.cacheRead = r;
      const out = num(u["output_tokens"]);
      if (out !== undefined) this.observed.output = out;
      const its = readIterations(u["iterations"]);
      if (its !== undefined) this.observed.iterations = its;
    }
  }

  private done(): void {
    if (this.reported) return;
    this.reported = true;
    this.report(this.observed);
  }
}

/**
 * Wraps a Claude client (a real `Anthropic` or a test double) so that every request reserves its
 * upper bound with the guard first (refused: BudgetExceeded is thrown and nothing is sent) and is
 * charged to `label` from its reported usage.
 */
export function meteredClaude(inner: ClaudeClient, guard: CostGuard, label: string): ClaudeClient {
  const reserve = (body: RequestBody): Ticket => {
    const ticket = guard.reserve(claudeUpperBound(guard, body), `${label} request`);
    if (ticket === undefined) throw new BudgetExceeded(guard.stopped ?? "cost cap");
    return ticket;
  };
  const stream = (body: RequestBody, start: () => TranslationStream): TranslationStream => {
    const ticket = reserve(body);
    let s: TranslationStream;
    try {
      s = start();
    } catch (e) {
      ticket.settle(label, { usd: 0 });
      throw e;
    }
    return new MeteredStream(s, u => ticket.settle(label, claudeSpend(guard, body, u)));
  };
  const create = (body: RequestBody, send: () => PromiseLike<AlternativesMessage>): PromiseLike<AlternativesMessage> => {
    const ticket = reserve(body);
    let p: PromiseLike<AlternativesMessage>;
    try {
      p = send();
    } catch (e) {
      ticket.settle(label, { usd: 0 });
      throw e;
    }
    return Promise.resolve(p).then(
      m => { ticket.settle(label, claudeSpend(guard, body, usageOfMessage(m))); return m; },
      (e: unknown) => { ticket.settle(label, claudeSpend(guard, body, undefined)); throw e; },
    );
  };
  return {
    messages: {
      stream: body => stream(body, () => inner.messages.stream(body)),
      create: (body, opts) => create(body, () => inner.messages.create(body, opts)),
    },
    beta: {
      messages: {
        stream: body => stream(body, () => inner.beta.messages.stream(body)),
        create: (body, opts) => create(body, () => inner.beta.messages.create(body, opts)),
      },
    },
  };
}

// ---------------------------------------------------------------------------------------------
// ElevenLabs: a fetch wrapper for ElevenLabsTts (its second constructor argument).
// ---------------------------------------------------------------------------------------------

/**
 * Reserves characters × the model's price before each request (refused: BudgetExceeded is
 * thrown and nothing is sent) and charges them, under the model id, when the response is OK.
 * Characters are counted as code points of `text`; `previous_text` is context, not billed.
 */
export function meteredFetch(inner: typeof fetch, guard: CostGuard): typeof fetch {
  return async (input, init) => {
    let model = "elevenlabs";
    let chars = 0;
    if (typeof init?.body === "string") {
      try {
        const body = JSON.parse(init.body) as { text?: unknown; model_id?: unknown };
        if (typeof body.model_id === "string") model = body.model_id;
        if (typeof body.text === "string") chars = [...body.text].length;
      } catch { /* not JSON: counted as 0 characters of an unknown model */ }
    }
    const usd = (chars * guard.ttsRate(model)) / 1000;
    const ticket = guard.reserve(usd, `${model} speech (${chars} characters)`);
    if (ticket === undefined) throw new BudgetExceeded(guard.stopped ?? "cost cap");
    try {
      const res = await inner(input, init);
      ticket.settle(model, res.ok ? { usd, chars } : { usd: 0 });
      return res;
    } catch (e) {
      ticket.settle(model, { usd: 0 });
      throw e;
    }
  };
}

// ---------------------------------------------------------------------------------------------
// Soniox (12b): count the audio seconds the streams were sent.
// ---------------------------------------------------------------------------------------------

/** Wraps a recogniser factory; `seconds()` is the audio sent through every stream it opened (16 kHz s16le mono). */
export function countingSttFactory(factory: SttFactory): { factory: SttFactory; seconds: () => number } {
  let bytes = 0;
  const wrapped: SttFactory = async cfg => {
    const s = await factory(cfg);
    const counted: SttStream = {
      sendAudio: pcm => { bytes += pcm.length; s.sendAudio(pcm); },
      finalize: () => s.finalize(),
      keepAlive: () => s.keepAlive(),
      close: () => s.close(),
      onTokens: cb => s.onTokens(cb),
      onError: cb => s.onError(cb),
    };
    return counted;
  };
  return { factory: wrapped, seconds: () => bytes / 32000 };
}
