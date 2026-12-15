export type TranslationEffort = "low" | "medium" | "high" | "xhigh" | "max";
export type TranslationFallbacks = "default" | "none";

export interface Config {
  flagConfidence: number;
  maxUtteranceMs: number;
  forceCutLookbackMs: number;
  echoThreshold: number;
  echoTailMs: number;
  ttsMinChunk: number;
  contextExchanges: number;
  sessionMaxS: number;
  idleS: number;
  helloTimeoutMs: number;
  dailyMinutes: number;
  sttKeepaliveMs: number;
  maxTextFrame: number;
  maxAudioFrame: number;

  sonioxModel: string;
  translationModel: string;
  translationEffort: TranslationEffort;
  /** "default": server-side fallback on a refusal (beta); "none": plain Messages API. */
  translationFallbacks: TranslationFallbacks;
  ttsModel: string;
  sonioxUrl: string;
  elevenLabsBaseUrl: string;

  sonioxApiKey: string;
  anthropicApiKey: string;
  elevenLabsApiKey: string;
  appToken: string;
  voiceCalmId: string;
  voiceClearId: string;

  port: number;
  devPage: boolean;
}

const SECRETS = ["SONIOX_API_KEY", "ANTHROPIC_API_KEY", "ELEVENLABS_API_KEY", "APP_TOKEN", "VOICE_CALM_ID", "VOICE_CLEAR_ID"] as const;
const EFFORTS: readonly TranslationEffort[] = ["low", "medium", "high", "xhigh", "max"];
const FALLBACKS: readonly TranslationFallbacks[] = ["default", "none"];

/**
 * Reads the engine's settings from the environment. A blank variable counts as unset.
 * Errors name the variable and never echo its value.
 */
export function loadConfig(env: Record<string, string | undefined>): Config {
  const get = (name: string): string | undefined => {
    const v = env[name];
    return v === undefined || v.trim() === "" ? undefined : v;
  };
  const str = (name: string, fallback: string): string => get(name) ?? fallback;
  const num = (name: string, fallback: number): number => {
    const v = get(name);
    if (v === undefined) return fallback;
    const n = Number(v);
    if (!Number.isFinite(n)) throw new Error(`${name} must be a finite number`);
    return n;
  };
  const oneOf = <T extends string>(name: string, allowed: readonly T[], fallback: T): T => {
    const v = get(name);
    if (v === undefined) return fallback;
    const found = allowed.find(a => a === v);
    if (found === undefined) throw new Error(`${name} must be one of: ${allowed.join(", ")}`);
    return found;
  };

  const missing = SECRETS.filter(name => get(name) === undefined);
  if (missing.length > 0) throw new Error(`missing required environment variables: ${missing.join(", ")}`);
  const secret = (name: (typeof SECRETS)[number]): string => get(name) ?? "";

  return {
    flagConfidence: num("FLAG_CONFIDENCE", 0.6),
    maxUtteranceMs: num("MAX_UTTERANCE_MS", 12000),
    forceCutLookbackMs: num("FORCE_CUT_LOOKBACK_MS", 6000),
    echoThreshold: num("ECHO_THRESHOLD", 0.72),
    echoTailMs: num("ECHO_TAIL_MS", 600),
    ttsMinChunk: num("TTS_MIN_CHUNK", 12),
    contextExchanges: num("CONTEXT_EXCHANGES", 6),
    sessionMaxS: num("SESSION_MAX_S", 1800),
    idleS: num("IDLE_S", 120),
    helloTimeoutMs: num("HELLO_TIMEOUT_MS", 5000),
    dailyMinutes: num("DAILY_MINUTES", 120),
    sttKeepaliveMs: num("STT_KEEPALIVE_MS", 10000),
    maxTextFrame: num("MAX_TEXT_FRAME", 8192),
    maxAudioFrame: num("MAX_AUDIO_FRAME", 6400),

    sonioxModel: str("SONIOX_MODEL", "stt-rt-v5"),
    translationModel: str("TRANSLATION_MODEL", "claude-opus-5-5"),
    translationEffort: oneOf("TRANSLATION_EFFORT", EFFORTS, "low"),
    translationFallbacks: oneOf("TRANSLATION_FALLBACKS", FALLBACKS, "default"),
    ttsModel: str("TTS_MODEL", "eleven_flash_v2_5"),
    sonioxUrl: str("SONIOX_URL", "wss://stt-rt.soniox.com/transcribe-websocket"),
    elevenLabsBaseUrl: str("ELEVENLABS_BASE_URL", "https://api.elevenlabs.io"),

    sonioxApiKey: secret("SONIOX_API_KEY"),
    anthropicApiKey: secret("ANTHROPIC_API_KEY"),
    elevenLabsApiKey: secret("ELEVENLABS_API_KEY"),
    appToken: secret("APP_TOKEN"),
    voiceCalmId: secret("VOICE_CALM_ID"),
    voiceClearId: secret("VOICE_CLEAR_ID"),

    port: num("PORT", 8080),
    devPage: env.DEV_PAGE === "1",
  };
}
