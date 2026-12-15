import type { Config, TranslationEffort } from "../src/config.js";

export type Stage = "text" | "full";

/** One translation candidate: `model[@effort][+fast]`, e.g. `claude-opus-5-5@low+fast`. */
export interface Candidate {
  /** The spec as given; it names the candidate in rows, summary and cost. */
  label: string;
  model: string;
  /** Unset: the engine's TRANSLATION_EFFORT (default low), what the engine would send. */
  effort?: TranslationEffort;
  speed?: "fast";
}

export interface BenchArgs {
  stage: Stage;
  models: Candidate[];
  ttsModels: string[];
  /** Only the first n sentences of the set (text stage) or clips (full stage). */
  limit?: number;
  maxUsd: number;
  /** Markdown file for the table and summary. */
  out?: string;
  /** Full stage: directory of 16 kHz s16le mono WAV or raw PCM clips. */
  audio?: string;
}

export const DEFAULT_MODELS = "claude-opus-5-5@low,claude-opus-5-5@low+fast,claude-sonnet-5-5,claude-haiku-5-5";
export const DEFAULT_TTS_MODELS = "eleven_flash_v2_5,eleven_v4_turbo";
export const DEFAULT_MAX_USD = 2;

const EFFORTS: readonly TranslationEffort[] = ["low", "medium", "high", "xhigh", "max"];
const FLAGS = ["stage", "models", "tts-models", "limit", "max-usd", "out", "audio"] as const;
type Flag = (typeof FLAGS)[number];

export const USAGE = `usage: pnpm --filter engine bench -- [--stage text|full] [options]

  --stage text|full     text (default): written sentences through Claude and ElevenLabs.
                        full: recorded audio through the real Session with Soniox (deployed host only).
  --models <list>       translation candidates, model[@effort][+fast], comma separated
                        (default ${DEFAULT_MODELS})
  --tts-models <list>   speech models, comma separated (default ${DEFAULT_TTS_MODELS})
  --limit <n>           only the first n sentences (text) or clips (full)
  --max-usd <n>         stop before the estimate would pass this many dollars (default ${DEFAULT_MAX_USD})
  --out <file>          also write the tables, contract lines and cost as markdown
  --audio <dir>         full stage: directory of 16 kHz s16le mono .wav / .pcm clips`;

/** A bad command line: the CLI prints the message and the usage and exits 64. */
export class UsageError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "UsageError";
  }
}

export function parseCandidate(spec: string): Candidate {
  const m = /^([A-Za-z0-9][\w.-]*)(?:@([a-z]+))?(\+fast)?$/.exec(spec);
  if (m === null) throw new UsageError(`bad model spec "${spec}": expected model[@effort][+fast]`);
  const [, model = "", effort, fast] = m;
  const c: Candidate = { label: spec, model };
  if (effort !== undefined) {
    const found = EFFORTS.find(e => e === effort);
    if (found === undefined) throw new UsageError(`bad effort "${effort}" in "${spec}": one of ${EFFORTS.join(", ")}`);
    c.effort = found;
  }
  if (fast !== undefined) c.speed = "fast";
  return c;
}

function list(value: string, flag: string): string[] {
  const items = value.split(",").map(s => s.trim()).filter(s => s !== "");
  if (items.length === 0) throw new UsageError(`--${flag} needs at least one entry`);
  if (new Set(items).size !== items.length) throw new UsageError(`--${flag} lists an entry twice`);
  return items;
}

/** Parses the arguments after the script name. A bare `--` (as pnpm may pass it on) is ignored. */
export function parseArgs(argv: readonly string[]): BenchArgs {
  const seen = new Map<Flag, string>();
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg === "--") continue;
    if (arg === "--help" || arg === "-h") throw new UsageError("help");
    if (!arg.startsWith("--")) throw new UsageError(`unexpected argument "${arg}"`);
    const eq = arg.indexOf("=");
    const name = arg.slice(2, eq < 0 ? undefined : eq);
    const flag = FLAGS.find(f => f === name);
    if (flag === undefined) throw new UsageError(`unknown flag --${name}`);
    if (seen.has(flag)) throw new UsageError(`--${flag} given twice`);
    let value: string | undefined;
    if (eq >= 0) value = arg.slice(eq + 1);
    else {
      value = argv[i + 1];
      if (value === undefined || value.startsWith("--")) throw new UsageError(`--${flag} needs a value`);
      i++;
    }
    seen.set(flag, value);
  }

  const stageArg = seen.get("stage") ?? "text";
  if (stageArg !== "text" && stageArg !== "full") throw new UsageError(`--stage must be text or full`);
  const stage: Stage = stageArg;

  const args: BenchArgs = {
    stage,
    models: list(seen.get("models") ?? DEFAULT_MODELS, "models").map(parseCandidate),
    ttsModels: list(seen.get("tts-models") ?? DEFAULT_TTS_MODELS, "tts-models"),
    maxUsd: DEFAULT_MAX_USD,
  };
  for (const id of args.ttsModels) {
    if (!/^[\w.-]+$/.test(id)) throw new UsageError(`bad speech model id "${id}"`);
  }

  const limit = seen.get("limit");
  if (limit !== undefined) {
    const n = Number(limit);
    if (!Number.isInteger(n) || n < 1) throw new UsageError("--limit must be a whole number of at least 1");
    args.limit = n;
  }
  const maxUsd = seen.get("max-usd");
  if (maxUsd !== undefined) {
    const n = Number(maxUsd);
    if (!Number.isFinite(n) || n <= 0) throw new UsageError("--max-usd must be a number above 0");
    args.maxUsd = n;
  }
  const out = seen.get("out");
  if (out !== undefined) {
    if (out === "") throw new UsageError("--out needs a file name");
    args.out = out;
  }
  const audio = seen.get("audio");
  if (audio !== undefined) {
    // Never let an audio run start by accident: it opens Soniox, which this sandbox cannot reach.
    if (stage !== "full") throw new UsageError("--audio belongs to --stage full");
    args.audio = audio;
  }
  if (stage === "full" && args.audio === undefined) throw new UsageError("--stage full needs --audio <dir>");
  return args;
}

/** Claude Haiku has no server-side refusal fallback; the API docs say not to send `fallbacks` to it. */
const NO_SERVER_FALLBACK = /^claude-haiku-/;

/**
 * The engine config for one candidate: its model and effort (unset effort: the engine's). A model
 * with no server-side refusal fallback gets TRANSLATION_FALLBACKS=none, as it would in production.
 */
export function candidateConfig(cfg: Config, c: Candidate): Config {
  return {
    ...cfg,
    translationModel: c.model,
    translationEffort: c.effort ?? cfg.translationEffort,
    ...(NO_SERVER_FALLBACK.test(c.model) ? { translationFallbacks: "none" as const } : {}),
  };
}
