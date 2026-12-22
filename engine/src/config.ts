import { inboundAudioCapacity } from "./limits/audio-rate.js";
import { VOICE_KINDS, type Lang, type VoiceKind } from "./protocol.js";

export type SttVendor = "elevenlabs" | "soniox";
export type TranslationVendor = "gemini" | "claude";
export type TranslationEffort = "low" | "medium" | "high" | "xhigh" | "max";
export type TranslationFallbacks = "default" | "none";
export type GeminiThinkingLevel = "minimal" | "low" | "medium" | "high";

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

  /** R82: which vendor serves speech-to-text. */
  sttVendor: SttVendor;
  /** ElevenLabs only. */
  elevenLabsSttModel: string;
  /** R89, ElevenLabs only: the pause that ends an utterance (the vendor's VAD silence threshold). */
  sttSilenceMs: number;
  /** ElevenLabs only: speech answered with an empty commit is sent once more on a new link; off drops it. */
  sttSecondTry: "on" | "off";
  /** ElevenLabs only: a finished sentence of the running text goes out before the vendor's commit. */
  earlySentences: "on" | "off";
  /** ElevenLabs only: how many words must follow such a sentence. */
  earlyAfterWords: number;
  /** ElevenLabs only: how long such a sentence must have been unchanged (ms). */
  earlyStableMs: number;
  /** Soniox only. */
  sonioxModel: string;
  /** R76: which vendor serves translation and word alternatives. */
  translationVendor: TranslationVendor;
  translationModel: string;
  /** Gemini only. */
  geminiThinkingLevel: GeminiThinkingLevel;
  /**
   * Gemini only. The fast model that takes over when `translationModel` has produced no text after
   * `translationFirstTextMs` or failed before any, and that serves the word alternatives. "" means none.
   */
  translationFallbackModel: string;
  /** Gemini only. The thinking level of `translationFallbackModel`. */
  translationFallbackThinkingLevel: GeminiThinkingLevel;
  /** Gemini only. How long the strong model may take to its first text before the fast model takes over. */
  translationFirstTextMs: number;
  /** Claude only. */
  translationEffort: TranslationEffort;
  /** Claude only. "default": server-side fallback on a refusal (beta); "none": plain Messages API. */
  translationFallbacks: TranslationFallbacks;
  ttsModel: string;
  /** ElevenLabs `apply_text_normalization`: "on" makes the vendor read numbers, times and amounts as words. */
  ttsTextNormalization: "on" | "off";
  /** Cut echo sentences off the start and end of a heard text; off keeps it whole unless all of it is echo. */
  echoTrim: "on" | "off";
  /** One or two heard words are also echo when they are the first or the last words of a spoken text. */
  echoFragments: "on" | "off";
  /** The audio of a translation waits while someone is talking; off starts it as soon as the translation is ready. */
  speakInGaps: "on" | "off";
  /** The longest such wait (ms). */
  speakHoldMaxMs: number;
  /** Soniox only. */
  sonioxUrl: string;
  elevenLabsBaseUrl: string;

  /** Empty when the speech-to-text vendor is not soniox and the variable is unset. */
  sonioxApiKey: string;
  /** Empty when the vendor is not gemini and the variable is unset. */
  geminiApiKey: string;
  /** Empty when the vendor is not claude and the variable is unset. */
  anthropicApiKey: string;
  elevenLabsApiKey: string;
  appToken: string;
  voiceCalmId: string;
  voiceClearId: string;
  /** Optional vendor voice ids by kind and language (VOICE_<KIND>_<LANG>); a missing entry is not set. */
  voices: Record<VoiceKind, Partial<Record<Lang, string>>>;

  port: number;
  devPage: boolean;

  /** R52: inbound audio may run at most this many times real time (fractional allowed). */
  maxAudioRate: number;
  /** R52: how much audio above the rate a client may send at once, in ms of speech at the rate. */
  audioBurstMs: number;
  /** R53: replays accepted and not yet finished (waiting plus the one being synthesised) per session. */
  maxPendingReplays: number;
  /** R54: connections on the session path at once, server-wide. */
  maxSessions: number;
  /** R55: session-path upgrades and /dev requests per client address per window. */
  ipConnectLimit: number;
  ipConnectWindowS: number;
  /** R55: proxies in front of the server whose X-Forwarded-For entries are trusted; 0 uses the socket address. */
  trustedProxyHops: number;
  /** R56: bytes a socket may hold unsent before its session is closed with 1011. */
  maxSendBuffer: number;
}

const STT_VENDORS: readonly SttVendor[] = ["elevenlabs", "soniox"];
/** R88: ElevenLabs' word confidences run lower than Soniox's (correct words 0.35–0.76). */
const STT_FLAG_CONFIDENCE: Record<SttVendor, number> = { elevenlabs: 0.3, soniox: 0.6 };
const VENDORS: readonly TranslationVendor[] = ["gemini", "claude"];
/** Each vendor's key; only the chosen vendor's is required (R76). */
const VENDOR_KEYS = { gemini: "GEMINI_API_KEY", claude: "ANTHROPIC_API_KEY" } as const;
const VENDOR_MODELS: Record<TranslationVendor, string> = { gemini: "gemini-3.5-flash-lite", claude: "claude-opus-5-5" };
const THINKING_LEVELS: readonly GeminiThinkingLevel[] = ["minimal", "low", "medium", "high"];
const EFFORTS: readonly TranslationEffort[] = ["low", "medium", "high", "xhigh", "max"];
const FALLBACKS: readonly TranslationFallbacks[] = ["default", "none"];
/** ElevenLabs closes a speech-to-text link that receives nothing for about this long (ms). */
const ELEVENLABS_IDLE_CLOSE_MS = 15_000;
/** R95 (R60): the shortest APP_TOKEN the engine starts with. The owner set it to 6 (R98). */
const MIN_APP_TOKEN = 6;

const VOICE_LANGS: readonly Lang[] = ["ar", "tr", "en"];

function readVoices(get: (name: string) => string | undefined): Config["voices"] {
  const voices: Config["voices"] = { "woman-calm": {}, "woman-clear": {}, "man-calm": {}, "man-clear": {} };
  for (const kind of VOICE_KINDS) {
    for (const lang of VOICE_LANGS) {
      const v = get(`VOICE_${kind.replace("-", "_").toUpperCase()}_${lang.toUpperCase()}`);
      if (v !== undefined) voices[kind][lang] = v.trim();
    }
  }
  return voices;
}

/**
 * The voices to try for a kind in a language, in order, each id once and unset ones skipped: the kind's own;
 * the other kind of the same sex; the two kinds of the other sex (the one with the same word first); then
 * the last resort of the kind's word (`VOICE_CALM_ID` for a calm kind, `VOICE_CLEAR_ID` for a clear one) and
 * the other last resort. Never empty: both last resorts are required.
 */
export function voiceFor(cfg: Config, kind: VoiceKind, lang: Lang): { candidates: string[] } {
  const calm = kind.endsWith("-calm");
  const sex = kind.startsWith("woman") ? "woman" : "man";
  const otherSex = sex === "woman" ? "man" : "woman";
  const word = calm ? "calm" : "clear";
  const otherWord = calm ? "clear" : "calm";
  const ordered: (string | undefined)[] = [
    cfg.voices[kind][lang],
    cfg.voices[`${sex}-${otherWord}`][lang],
    cfg.voices[`${otherSex}-${word}`][lang],
    cfg.voices[`${otherSex}-${otherWord}`][lang],
    calm ? cfg.voiceCalmId : cfg.voiceClearId,
    calm ? cfg.voiceClearId : cfg.voiceCalmId,
  ];
  return { candidates: [...new Set(ordered.filter((id): id is string => id !== undefined))] };
}

/**
 * Reads the engine's settings from the environment. A blank variable counts as unset, except
 * TRANSLATION_FALLBACK_MODEL: blank (or whitespace) there means no fallback model.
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
  /** A fraction in 0–1 (a confidence or a similarity). */
  const ratio = (name: string, fallback: number): number => {
    const n = num(name, fallback);
    if (n < 0 || n > 1) throw new Error(`${name} must be between 0 and 1`);
    return n;
  };
  /** A number in [min, max], fractions allowed. */
  const range = (name: string, fallback: number, min: number, max: number): number => {
    const n = num(name, fallback);
    if (n < min || n > max) throw new Error(`${name} must be from ${min} to ${max}`);
    return n;
  };
  /** A whole number in [min, max]: counts, sizes, milliseconds and seconds (B9). */
  const int = (name: string, fallback: number, min: number, max = Number.MAX_SAFE_INTEGER): number => {
    const n = num(name, fallback);
    if (!Number.isInteger(n)) throw new Error(`${name} must be an integer`);
    if (n < min || n > max) throw new Error(max === Number.MAX_SAFE_INTEGER ? `${name} must be at least ${min}` : `${name} must be from ${min} to ${max}`);
    return n;
  };
  const oneOf = <T extends string>(name: string, allowed: readonly T[], fallback: T): T => {
    const v = get(name);
    if (v === undefined) return fallback;
    const found = allowed.find(a => a === v);
    if (found === undefined) throw new Error(`${name} must be one of: ${allowed.join(", ")}`);
    return found;
  };

  const sttVendor = oneOf("STT_VENDOR", STT_VENDORS, "elevenlabs");
  const vendor = oneOf("TRANSLATION_VENDOR", VENDORS, "gemini");
  // R82: the Soniox key only for soniox; the ElevenLabs key always (speech uses it too).
  const required = [...(sttVendor === "soniox" ? ["SONIOX_API_KEY"] : []), VENDOR_KEYS[vendor],
    "ELEVENLABS_API_KEY", "APP_TOKEN", "VOICE_CALM_ID", "VOICE_CLEAR_ID"];
  const missing = required.filter(name => get(name) === undefined);
  if (missing.length > 0) throw new Error(`missing required environment variables: ${missing.join(", ")}`);
  const secret = (name: string): string => get(name) ?? "";
  // R95: the token is the only gate to vendor spending. R98: the owner chose the floor of 6.
  if (secret("APP_TOKEN").length < MIN_APP_TOKEN) throw new Error(`APP_TOKEN must be at least ${MIN_APP_TOKEN} characters`);

  const cfg: Config = {
    flagConfidence: ratio("FLAG_CONFIDENCE", STT_FLAG_CONFIDENCE[sttVendor]),
    maxUtteranceMs: int("MAX_UTTERANCE_MS", 12000, 1),
    forceCutLookbackMs: int("FORCE_CUT_LOOKBACK_MS", 6000, 1),
    echoThreshold: ratio("ECHO_THRESHOLD", 0.72),
    echoTailMs: int("ECHO_TAIL_MS", 600, 0),
    ttsMinChunk: int("TTS_MIN_CHUNK", 12, 0),
    contextExchanges: int("CONTEXT_EXCHANGES", 6, 0),
    sessionMaxS: int("SESSION_MAX_S", 1800, 1),
    idleS: int("IDLE_S", 120, 1),
    helloTimeoutMs: int("HELLO_TIMEOUT_MS", 5000, 1),
    dailyMinutes: int("DAILY_MINUTES", 120, 1),
    sttKeepaliveMs: int("STT_KEEPALIVE_MS", 10000, 1),
    maxTextFrame: int("MAX_TEXT_FRAME", 8192, 1),
    maxAudioFrame: int("MAX_AUDIO_FRAME", 6400, 1),

    sttVendor,
    elevenLabsSttModel: str("ELEVENLABS_STT_MODEL", "scribe_v3_live"),
    sttSilenceMs: int("STT_SILENCE_MS", 800, 500, 3000),
    sttSecondTry: oneOf("STT_SECOND_TRY", ["on", "off"] as const, "on"),
    earlySentences: oneOf("EARLY_SENTENCES", ["on", "off"] as const, "off"),
    earlyAfterWords: int("EARLY_AFTER_WORDS", 2, 1, 5),
    earlyStableMs: int("EARLY_STABLE_MS", 900, 300, 3000),
    sonioxModel: str("SONIOX_MODEL", "stt-rt-v5"),
    translationVendor: vendor,
    translationModel: str("TRANSLATION_MODEL", VENDOR_MODELS[vendor]),
    geminiThinkingLevel: oneOf("GEMINI_THINKING_LEVEL", THINKING_LEVELS, "minimal"),
    // An empty value is a choice here (no fallback), so the variable is read as it is, not through `str`.
    translationFallbackModel: (env["TRANSLATION_FALLBACK_MODEL"] ?? "gemini-3.5-flash-lite").trim(),
    translationFallbackThinkingLevel: oneOf("TRANSLATION_FALLBACK_THINKING_LEVEL", THINKING_LEVELS, "minimal"),
    translationFirstTextMs: int("TRANSLATION_FIRST_TEXT_MS", 2500, 500, 10000),
    translationEffort: oneOf("TRANSLATION_EFFORT", EFFORTS, "low"),
    translationFallbacks: oneOf("TRANSLATION_FALLBACKS", FALLBACKS, "default"),
    ttsModel: str("TTS_MODEL", "eleven_flash_v2_5"),
    ttsTextNormalization: oneOf("TTS_TEXT_NORMALIZATION", ["on", "off"] as const, "on"),
    echoTrim: oneOf("ECHO_TRIM", ["on", "off"] as const, "on"),
    echoFragments: oneOf("ECHO_FRAGMENTS", ["on", "off"] as const, "on"),
    speakInGaps: oneOf("SPEAK_IN_GAPS", ["on", "off"] as const, "on"),
    speakHoldMaxMs: int("SPEAK_HOLD_MAX_MS", 6000, 1000, 30000),
    sonioxUrl: str("SONIOX_URL", "wss://stt-rt.soniox.com/transcribe-websocket"),
    elevenLabsBaseUrl: str("ELEVENLABS_BASE_URL", "https://api.elevenlabs.io"),

    sonioxApiKey: secret("SONIOX_API_KEY"),
    geminiApiKey: secret("GEMINI_API_KEY"),
    anthropicApiKey: secret("ANTHROPIC_API_KEY"),
    elevenLabsApiKey: secret("ELEVENLABS_API_KEY"),
    appToken: secret("APP_TOKEN"),
    voiceCalmId: secret("VOICE_CALM_ID").trim(),
    voiceClearId: secret("VOICE_CLEAR_ID").trim(),
    voices: readVoices(get),

    port: int("PORT", 8080, 1, 65535),
    devPage: env.DEV_PAGE === "1",

    maxAudioRate: range("MAX_AUDIO_RATE", 1.5, 1, 4),
    audioBurstMs: int("AUDIO_BURST_MS", 2000, 200, 10000),
    maxPendingReplays: int("MAX_PENDING_REPLAYS", 3, 1, 20),
    maxSessions: int("MAX_SESSIONS", 50, 1, 10000),
    ipConnectLimit: int("IP_CONNECT_LIMIT", 30, 1, 10000),
    ipConnectWindowS: int("IP_CONNECT_WINDOW_S", 60, 1, 3600),
    trustedProxyHops: int("TRUSTED_PROXY_HOPS", 0, 0, 5),
    maxSendBuffer: int("MAX_SEND_BUFFER", 1048576, 65536, 16777216),
  };
  // ElevenLabs closes a link that receives nothing for about 15 s; a keepalive at or past that comes too late.
  if (sttVendor === "elevenlabs" && cfg.sttKeepaliveMs >= ELEVENLABS_IDLE_CLOSE_MS) {
    throw new Error(`STT_KEEPALIVE_MS must be below ${ELEVENLABS_IDLE_CLOSE_MS} with STT_VENDOR=elevenlabs`);
  }
  // R68: a frame the inbound bucket can never pay for would be dropped silently on every send.
  if (cfg.maxAudioFrame > inboundAudioCapacity(cfg.maxAudioRate, cfg.audioBurstMs)) {
    throw new Error("MAX_AUDIO_FRAME must not exceed the inbound audio burst that MAX_AUDIO_RATE and AUDIO_BURST_MS allow");
  }
  return cfg;
}
