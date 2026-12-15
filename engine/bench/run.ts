import Anthropic from "@anthropic-ai/sdk";
import { loadConfig, type Config } from "../src/config.js";
import { sonioxFactory } from "../src/stt/soniox.js";
import type { SttFactory } from "../src/stt/types.js";
import { ClaudeAlternatives, ClaudeTranslator, type ClaudeRequestOptions } from "../src/translate/claude.js";
import type { AlternativesProvider, Translator } from "../src/translate/types.js";
import { ElevenLabsTts } from "../src/tts/elevenlabs.js";
import type { Tts } from "../src/tts/types.js";
import { candidateConfig, type BenchArgs, type Candidate } from "./args.js";
import { CostGuard, meteredClaude, meteredFetch, type Prices } from "./cost.js";
import { loadClips, runFullStage } from "./full.js";
import { exitCode, FULL_LABELS, renderReport, TEXT_LABELS, type StageResult } from "./report.js";
import type { BenchSentence } from "./sentences.js";
import { runTextStage } from "./text.js";

/** How the bench reaches the vendors; the real one is `realWiring`, tests pass fakes. */
export interface Wiring {
  translator(c: Candidate, guard: CostGuard): Translator;
  alternatives(c: Candidate, guard: CostGuard): AlternativesProvider;
  tts(model: string, guard: CostGuard): Tts;
  stt(): SttFactory;
}

export interface Io {
  out(text: string): void;
  err(line: string): void;
  writeFile(path: string, text: string): void;
}

const PLACEHOLDER = "unused-by-bench";

/**
 * Loads the engine config for a bench stage. Secrets the stage never sends are given a placeholder
 * when unset, so loadConfig accepts the environment: the text stage needs no Soniox key, app token
 * or second voice; the full stage no app token. Errors name variables, never values.
 */
export function benchConfig(env: Record<string, string | undefined>, stage: BenchArgs["stage"]): Config {
  const unused = stage === "text" ? ["SONIOX_API_KEY", "APP_TOKEN", "VOICE_CLEAR_ID"] : ["APP_TOKEN"];
  const filled: Record<string, string | undefined> = { ...env };
  for (const name of unused) if ((filled[name] ?? "").trim() === "") filled[name] = PLACEHOLDER;
  return loadConfig(filled);
}

/**
 * The real vendors, each behind the cost guard. One Anthropic client with the engine's own
 * settings (main.ts: 8 s timeout, one retry), so the bench measures what the engine would see.
 * `fetchImpl` reaches both Anthropic and ElevenLabs (tests pass a stub; live runs, the global fetch).
 */
export function realWiring(cfg: Config, fetchImpl: typeof fetch = fetch): Wiring {
  const anthropic = new Anthropic({ apiKey: cfg.anthropicApiKey, timeout: 8_000, maxRetries: 1, fetch: fetchImpl });
  const speed = (c: Candidate): ClaudeRequestOptions => (c.speed === undefined ? {} : { speed: c.speed });
  return {
    translator: (c, guard) => new ClaudeTranslator(meteredClaude(anthropic, guard, c.label), candidateConfig(cfg, c), speed(c)),
    alternatives: (c, guard) => new ClaudeAlternatives(meteredClaude(anthropic, guard, c.label), candidateConfig(cfg, c), speed(c)),
    tts: (model, guard) => new ElevenLabsTts({ ...cfg, ttsModel: model }, meteredFetch(fetchImpl, guard)),
    stt: () => sonioxFactory(cfg),
  };
}

/** Runs one stage, prints the report (and writes it with --out); returns the exit code. */
export async function runBench(args: BenchArgs, o: {
  cfg: Config;
  prices: Prices;
  /** Text stage: the sentence set. */
  sentences?: readonly BenchSentence[];
  wiring: Wiring;
  io: Io;
  /** Full stage: overrides for tests (pace, waits). */
  fullSession?: Parameters<typeof runFullStage>[0]["session"];
  now?: () => number;
}): Promise<number> {
  const guard = new CostGuard(o.prices, args.maxUsd);
  const settings = [
    `stage: ${args.stage}, ${new Date().toISOString()}`,
    `translation candidates: ${args.models.map(c => c.label).join(", ")} (effort unset: ${o.cfg.translationEffort}; fallbacks: ${o.cfg.translationFallbacks}${o.cfg.translationFallbacks === "none" ? "" : ", none for claude-haiku"})`,
    `speech models: ${args.ttsModels.join(", ")} (voice calm, rate 1)`,
    `cost cap: $${args.maxUsd.toFixed(2)}`,
  ];
  let result: StageResult;
  if (args.stage === "text") {
    if (o.sentences === undefined) throw new Error("the text stage needs the sentence set");
    const sentences = o.sentences.slice(0, args.limit);
    settings.push(`sentences: ${sentences.length} of ${o.sentences.length}; context ${o.cfg.contextExchanges} exchanges per pair`);
    const deps: Parameters<typeof runTextStage>[0] = {
      sentences, candidates: args.models, ttsModels: args.ttsModels, guard,
      translator: c => o.wiring.translator(c, guard),
      alternatives: c => o.wiring.alternatives(c, guard),
      tts: m => o.wiring.tts(m, guard),
      contextExchanges: o.cfg.contextExchanges,
      ttsMinChunk: o.cfg.ttsMinChunk,
      progress: line => o.io.err(line),
    };
    if (o.now !== undefined) deps.now = o.now;
    result = await runTextStage(deps);
  } else {
    if (args.audio === undefined) throw new Error("the full stage needs --audio");
    const clips = loadClips(args.audio, args.limit);
    settings.push(`clips: ${clips.length} from ${args.audio}; Soniox model ${o.cfg.sonioxModel}`);
    const deps: Parameters<typeof runFullStage>[0] = {
      clips, candidates: args.models, ttsModels: args.ttsModels, config: o.cfg, guard,
      stt: o.wiring.stt(),
      translator: c => o.wiring.translator(c, guard),
      alternatives: c => o.wiring.alternatives(c, guard),
      tts: m => o.wiring.tts(m, guard),
      progress: line => o.io.err(line),
    };
    if (o.fullSession !== undefined) deps.session = o.fullSession;
    result = await runFullStage(deps);
  }
  const report = renderReport({
    title: `Tercüman live bench — ${args.stage} stage`,
    settings, result, guard,
    labels: args.stage === "text" ? TEXT_LABELS : FULL_LABELS,
  });
  o.io.out(report);
  if (args.out !== undefined) o.io.writeFile(args.out, report);
  return exitCode(result, guard);
}
