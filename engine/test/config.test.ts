import { readFileSync } from "node:fs";
import { loadConfig, voiceFor } from "../src/config.js";
import { VOICE_KINDS } from "../src/protocol.js";

/** R95 (R98): the engine refuses an APP_TOKEN shorter than 6 characters. */
const APP_TOKEN = "test-app-token-0123456789abcdef";

const SECRETS = {
  SONIOX_API_KEY: "a", GEMINI_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f",
};
/** The required set when the vendor is claude: the Anthropic key in place of the Gemini key. */
const CLAUDE = {
  TRANSLATION_VENDOR: "claude", SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f",
};

test("loadConfig applies defaults and names missing secrets", () => {
  const c = loadConfig({ SONIOX_API_KEY: "a", GEMINI_API_KEY: "b", ELEVENLABS_API_KEY: "c", APP_TOKEN, VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" });
  expect(c).toMatchObject({ flagConfidence: 0.3, maxUtteranceMs: 12000, echoThreshold: 0.72, ttsMinChunk: 12,
    contextExchanges: 6, sessionMaxS: 1800, translationVendor: "gemini", translationModel: "gemini-3.5-flash-lite",
    geminiThinkingLevel: "minimal", translationEffort: "low", ttsModel: "eleven_flash_v2_5" });
  expect(() => loadConfig({})).toThrow(/GEMINI_API_KEY.*ELEVENLABS_API_KEY.*APP_TOKEN/s);
  expect(() => loadConfig({ STT_VENDOR: "soniox" })).toThrow(/SONIOX_API_KEY.*GEMINI_API_KEY.*ELEVENLABS_API_KEY.*APP_TOKEN/s);
});

test("every default from the global constraints", () => {
  expect(loadConfig(SECRETS)).toEqual({
    flagConfidence: 0.3, maxUtteranceMs: 12000, forceCutLookbackMs: 6000, echoThreshold: 0.72, echoTailMs: 600,
    ttsMinChunk: 12, contextExchanges: 6, sessionMaxS: 1800, idleS: 120, helloTimeoutMs: 5000, dailyMinutes: 120,
    sttKeepaliveMs: 10000, maxTextFrame: 8192, maxAudioFrame: 6400,
    sttVendor: "elevenlabs", elevenLabsSttModel: "scribe_v3_live", sttSilenceMs: 800, sttSecondTry: "on",
    earlySentences: "off", earlyAfterWords: 2, earlyStableMs: 900,
    sonioxModel: "stt-rt-v5", translationVendor: "gemini", translationModel: "gemini-3.5-flash-lite",
    geminiThinkingLevel: "minimal", translationEffort: "low",
    translationFallbackModel: "gemini-3.5-flash-lite", translationFallbackThinkingLevel: "minimal", translationFirstTextMs: 2500,
    translationFallbacks: "default", ttsModel: "eleven_flash_v2_5", ttsTextNormalization: "on", echoTrim: "on", echoFragments: "on",
    speakInGaps: "on", speakHoldMaxMs: 6000,
    sonioxUrl: "wss://stt-rt.soniox.com/transcribe-websocket", elevenLabsBaseUrl: "https://api.elevenlabs.io",
    sonioxApiKey: "a", geminiApiKey: "b", anthropicApiKey: "", elevenLabsApiKey: "c", appToken: APP_TOKEN, voiceCalmId: "e", voiceClearId: "f",
    voices: { "woman-calm": {}, "woman-clear": {}, "man-calm": {}, "man-clear": {} },
    port: 8080, devPage: false,
    maxAudioRate: 1.5, audioBurstMs: 2000, maxPendingReplays: 3, maxSessions: 50,
    ipConnectLimit: 30, ipConnectWindowS: 60, trustedProxyHops: 0, maxSendBuffer: 1048576,
  });
});

test.each([["FLAG_CONFIDENCE", "flagConfidence"], ["ECHO_THRESHOLD", "echoThreshold"]] as const)("%s overrides %s", (name, key) => {
  expect(loadConfig({ ...SECRETS, [name]: "0.25" })[key]).toBe(0.25);
});

const INTEGERS = [
  ["MAX_UTTERANCE_MS", "maxUtteranceMs"], ["FORCE_CUT_LOOKBACK_MS", "forceCutLookbackMs"], ["ECHO_TAIL_MS", "echoTailMs"],
  ["TTS_MIN_CHUNK", "ttsMinChunk"], ["CONTEXT_EXCHANGES", "contextExchanges"], ["SESSION_MAX_S", "sessionMaxS"],
  ["IDLE_S", "idleS"], ["HELLO_TIMEOUT_MS", "helloTimeoutMs"], ["DAILY_MINUTES", "dailyMinutes"],
  ["STT_KEEPALIVE_MS", "sttKeepaliveMs"], ["MAX_TEXT_FRAME", "maxTextFrame"], ["MAX_AUDIO_FRAME", "maxAudioFrame"],
  ["PORT", "port"],
] as const;

test.each(INTEGERS)("%s overrides %s with an integer", (name, key) => {
  expect(loadConfig({ ...SECRETS, [name]: "7" })[key]).toBe(7);
});

test.each(INTEGERS)("B9: %s refuses a fraction, naming the variable", name => {
  expect(() => loadConfig({ ...SECRETS, [name]: "0.25" })).toThrow(new RegExp(`^${name} must be an integer`));
});

test("B9: PORT is 1–65535", () => {
  for (const bad of ["0", "65536", "-80"]) expect(() => loadConfig({ ...SECRETS, PORT: bad }), bad).toThrow(/^PORT /);
  expect(loadConfig({ ...SECRETS, PORT: "1" }).port).toBe(1);
  expect(loadConfig({ ...SECRETS, PORT: "65535" }).port).toBe(65535);
});

test("B9: limits, timeouts and sizes are positive; zero or below fails at start, naming the variable", () => {
  for (const name of ["SESSION_MAX_S", "IDLE_S", "DAILY_MINUTES", "HELLO_TIMEOUT_MS", "STT_KEEPALIVE_MS",
    "MAX_UTTERANCE_MS", "FORCE_CUT_LOOKBACK_MS", "MAX_TEXT_FRAME", "MAX_AUDIO_FRAME"]) {
    for (const bad of ["0", "-1"]) expect(() => loadConfig({ ...SECRETS, [name]: bad }), `${name}=${bad}`).toThrow(new RegExp(`^${name} `));
  }
  expect(() => loadConfig({ ...SECRETS, MAX_AUDIO_FRAME: "-6400" })).toThrow(/^MAX_AUDIO_FRAME must be/);
  expect(() => loadConfig({ ...SECRETS, SESSION_MAX_S: "0" })).toThrow(/^SESSION_MAX_S must be/);
});

test("B9: an echo tail, a chunk floor and a context of zero are allowed; below zero is not", () => {
  expect(loadConfig({ ...SECRETS, ECHO_TAIL_MS: "0", TTS_MIN_CHUNK: "0", CONTEXT_EXCHANGES: "0" }))
    .toMatchObject({ echoTailMs: 0, ttsMinChunk: 0, contextExchanges: 0 });
  for (const name of ["ECHO_TAIL_MS", "TTS_MIN_CHUNK", "CONTEXT_EXCHANGES"])
    expect(() => loadConfig({ ...SECRETS, [name]: "-1" }), name).toThrow(new RegExp(`^${name} `));
});

test("B9: the two thresholds lie in 0–1", () => {
  for (const name of ["FLAG_CONFIDENCE", "ECHO_THRESHOLD"]) {
    for (const bad of ["-0.1", "1.5"]) expect(() => loadConfig({ ...SECRETS, [name]: bad }), `${name}=${bad}`).toThrow(new RegExp(`^${name} `));
    expect(loadConfig({ ...SECRETS, [name]: "1" })).toBeDefined();
  }
});

test.each(["abc", "12ms", "NaN", "Infinity", "1/2"])("a numeric variable that is not a finite number throws naming it: %s", (bad) => {
  expect(() => loadConfig({ ...SECRETS, ECHO_THRESHOLD: bad })).toThrow(/ECHO_THRESHOLD/);
  expect(() => loadConfig({ ...SECRETS, PORT: bad })).toThrow(/PORT/);
});

test("a blank variable counts as unset", () => {
  const c = loadConfig({ ...SECRETS, IDLE_S: "", TTS_MODEL: "  ", TRANSLATION_EFFORT: "" });
  expect(c).toMatchObject({ idleS: 120, ttsModel: "eleven_flash_v2_5", translationEffort: "low" });
});

test("vendor settings, URLs, port and dev page come from the environment", () => {
  const c = loadConfig({ ...CLAUDE, SONIOX_MODEL: "stt-x", TRANSLATION_MODEL: "claude-sonnet-5-5", TRANSLATION_EFFORT: "medium",
    TRANSLATION_FALLBACKS: "none", TTS_MODEL: "eleven_v4_turbo", SONIOX_URL: "ws://127.0.0.1:9001/ws",
    ELEVENLABS_BASE_URL: "http://127.0.0.1:9002", PORT: "9000", DEV_PAGE: "1" });
  expect(c).toMatchObject({ sonioxModel: "stt-x", translationModel: "claude-sonnet-5-5", translationEffort: "medium",
    translationFallbacks: "none", ttsModel: "eleven_v4_turbo", sonioxUrl: "ws://127.0.0.1:9001/ws",
    elevenLabsBaseUrl: "http://127.0.0.1:9002", port: 9000, devPage: true });
  expect(loadConfig({ ...SECRETS, DEV_PAGE: "true" }).devPage).toBe(false);
});

test("translation effort accepts only the five levels", () => {
  for (const e of ["low", "medium", "high", "xhigh", "max"]) {
    expect(loadConfig({ ...SECRETS, TRANSLATION_EFFORT: e }).translationEffort).toBe(e);
  }
  for (const bad of ["LOW", "none", "minimal"]) {
    expect(() => loadConfig({ ...SECRETS, TRANSLATION_EFFORT: bad })).toThrow(/TRANSLATION_EFFORT/);
  }
});

test("translation fallbacks accepts only default or none", () => {
  expect(loadConfig({ ...SECRETS, TRANSLATION_FALLBACKS: "default" }).translationFallbacks).toBe("default");
  expect(loadConfig({ ...SECRETS, TRANSLATION_FALLBACKS: "none" }).translationFallbacks).toBe("none");
  for (const bad of ["off", "claude-opus-5", "[]"]) {
    expect(() => loadConfig({ ...SECRETS, TRANSLATION_FALLBACKS: bad })).toThrow(/TRANSLATION_FALLBACKS/);
  }
});

test("one error lists every missing secret in order, and only the missing ones", () => {
  expect(() => loadConfig({})).toThrow(
    "missing required environment variables: GEMINI_API_KEY, ELEVENLABS_API_KEY, APP_TOKEN, VOICE_CALM_ID, VOICE_CLEAR_ID");
  expect(() => loadConfig({ TRANSLATION_VENDOR: "claude" })).toThrow(
    "missing required environment variables: ANTHROPIC_API_KEY, ELEVENLABS_API_KEY, APP_TOKEN, VOICE_CALM_ID, VOICE_CLEAR_ID");
  expect(() => loadConfig({ STT_VENDOR: "soniox" })).toThrow(
    "missing required environment variables: SONIOX_API_KEY, GEMINI_API_KEY, ELEVENLABS_API_KEY, APP_TOKEN, VOICE_CALM_ID, VOICE_CLEAR_ID");
  expect(() => loadConfig({ STT_VENDOR: "soniox", TRANSLATION_VENDOR: "claude" })).toThrow(
    "missing required environment variables: SONIOX_API_KEY, ANTHROPIC_API_KEY, ELEVENLABS_API_KEY, APP_TOKEN, VOICE_CALM_ID, VOICE_CLEAR_ID");
  let message = "";
  try {
    loadConfig({ STT_VENDOR: "soniox", SONIOX_API_KEY: "sk-soniox-SECRET", ELEVENLABS_API_KEY: " ", APP_TOKEN: "tok-SECRET", VOICE_CLEAR_ID: "voice-SECRET" });
  } catch (e) {
    message = (e as Error).message;
  }
  expect(message).toMatch(/GEMINI_API_KEY, ELEVENLABS_API_KEY, VOICE_CALM_ID$/);
  expect(message).not.toMatch(/SONIOX_API_KEY|APP_TOKEN|VOICE_CLEAR_ID|SECRET/);
});

test("M8: with STT_VENDOR=elevenlabs STT_KEEPALIVE_MS must be below 15000; with soniox the old rule stands", () => {
  expect(loadConfig({ ...SECRETS, STT_KEEPALIVE_MS: "14999" }).sttKeepaliveMs).toBe(14999);
  for (const bad of ["15000", "60000"]) {
    expect(() => loadConfig({ ...SECRETS, STT_KEEPALIVE_MS: bad }), bad).toThrow("STT_KEEPALIVE_MS must be below 15000 with STT_VENDOR=elevenlabs");
    expect(() => loadConfig({ ...SECRETS, STT_VENDOR: "elevenlabs", STT_KEEPALIVE_MS: bad }), bad).toThrow(/^STT_KEEPALIVE_MS must be below 15000/);
  }
  for (const ok of ["14999", "15000", "60000"]) {
    expect(loadConfig({ ...SECRETS, STT_VENDOR: "soniox", STT_KEEPALIVE_MS: ok }).sttKeepaliveMs, ok).toBe(Number(ok));
  }
  expect(() => loadConfig({ ...SECRETS, STT_VENDOR: "soniox", STT_KEEPALIVE_MS: "0" })).toThrow(/^STT_KEEPALIVE_MS must be at least 1/);
});

test("R95: APP_TOKEN shorter than 6 characters fails at start, naming the rule and never the value", () => {
  const short = "abc12"; // 5
  expect(short).toHaveLength(5);
  let message = "";
  try {
    loadConfig({ ...SECRETS, APP_TOKEN: short });
  } catch (e) {
    message = (e as Error).message;
  }
  expect(message).toBe("APP_TOKEN must be at least 6 characters");
  expect(message).not.toContain(short);
  const enough = `${short}x`; // 6
  expect(loadConfig({ ...SECRETS, APP_TOKEN: enough }).appToken).toBe(enough);
  // A missing or blank token keeps the missing-variables error, which comes first.
  expect(() => loadConfig({ ...SECRETS, APP_TOKEN: "  " })).toThrow("missing required environment variables: APP_TOKEN");
});

test("R76: the Gemini key is required only for gemini, the Anthropic key only for claude", () => {
  // gemini (the default): no Anthropic key needed, its field is empty.
  expect(loadConfig(SECRETS)).toMatchObject({ translationVendor: "gemini", geminiApiKey: "b", anthropicApiKey: "" });
  expect(loadConfig({ ...SECRETS, TRANSLATION_VENDOR: "gemini" }).translationVendor).toBe("gemini");
  // claude: no Gemini key needed, its field is empty.
  expect(loadConfig(CLAUDE)).toMatchObject({ translationVendor: "claude", anthropicApiKey: "b", geminiApiKey: "" });
  // The other vendor's key, when set, is still read.
  expect(loadConfig({ ...SECRETS, ANTHROPIC_API_KEY: "z" }).anthropicApiKey).toBe("z");
  // The chosen vendor's key missing names that key only.
  const { GEMINI_API_KEY: _g, ...noGemini } = SECRETS;
  expect(() => loadConfig({ ...noGemini, ANTHROPIC_API_KEY: "x" })).toThrow(/^missing required environment variables: GEMINI_API_KEY$/);
  const { ANTHROPIC_API_KEY: _a, ...noAnthropic } = CLAUDE;
  expect(() => loadConfig({ ...noAnthropic, GEMINI_API_KEY: "x" })).toThrow(/^missing required environment variables: ANTHROPIC_API_KEY$/);
});

test("R76: TRANSLATION_VENDOR accepts only gemini or claude", () => {
  for (const bad of ["Gemini", "anthropic", "openai"]) {
    expect(() => loadConfig({ ...SECRETS, TRANSLATION_VENDOR: bad })).toThrow(/^TRANSLATION_VENDOR must be one of: gemini, claude$/);
  }
  expect(loadConfig({ ...SECRETS, TRANSLATION_VENDOR: " " }).translationVendor).toBe("gemini");
});

test("R76: the model default depends on the vendor; a set value wins for either", () => {
  expect(loadConfig(SECRETS).translationModel).toBe("gemini-3.5-flash-lite");
  expect(loadConfig(CLAUDE).translationModel).toBe("claude-opus-5-5");
  expect(loadConfig({ ...SECRETS, TRANSLATION_MODEL: "gemini-3.8-flash" }).translationModel).toBe("gemini-3.8-flash");
  expect(loadConfig({ ...CLAUDE, TRANSLATION_MODEL: "claude-sonnet-5-5" }).translationModel).toBe("claude-sonnet-5-5");
  // .env.example leaves it empty, so switching the vendor switches the model with it.
  expect(loadConfig({ ...SECRETS, TRANSLATION_MODEL: "" }).translationModel).toBe("gemini-3.5-flash-lite");
  expect(loadConfig({ ...CLAUDE, TRANSLATION_MODEL: "" }).translationModel).toBe("claude-opus-5-5");
});

test("R76: GEMINI_THINKING_LEVEL is minimal, low, medium or high, default minimal, checked for either vendor", () => {
  expect(loadConfig(SECRETS).geminiThinkingLevel).toBe("minimal");
  expect(loadConfig(CLAUDE).geminiThinkingLevel).toBe("minimal");
  for (const level of ["minimal", "low", "medium", "high"]) {
    expect(loadConfig({ ...SECRETS, GEMINI_THINKING_LEVEL: level }).geminiThinkingLevel).toBe(level);
  }
  for (const bad of ["MINIMAL", "xhigh", "none", "0"]) {
    expect(() => loadConfig({ ...SECRETS, GEMINI_THINKING_LEVEL: bad })).toThrow(/^GEMINI_THINKING_LEVEL must be one of: minimal, low, medium, high$/);
    expect(() => loadConfig({ ...CLAUDE, GEMINI_THINKING_LEVEL: bad })).toThrow(/^GEMINI_THINKING_LEVEL /);
  }
});

/** SECRETS without the Soniox key: enough for the default speech-to-text vendor. */
const { SONIOX_API_KEY: _s, ...NO_SONIOX } = SECRETS;

test("R82: STT_VENDOR is elevenlabs or soniox, default elevenlabs; anything else fails naming it", () => {
  expect(loadConfig(SECRETS).sttVendor).toBe("elevenlabs");
  expect(loadConfig({ ...SECRETS, STT_VENDOR: " " }).sttVendor).toBe("elevenlabs");
  expect(loadConfig({ ...SECRETS, STT_VENDOR: "elevenlabs" }).sttVendor).toBe("elevenlabs");
  expect(loadConfig({ ...SECRETS, STT_VENDOR: "soniox" }).sttVendor).toBe("soniox");
  for (const bad of ["ElevenLabs", "Soniox", "eleven", "gemini"]) {
    expect(() => loadConfig({ ...SECRETS, STT_VENDOR: bad })).toThrow(/^STT_VENDOR must be one of: elevenlabs, soniox$/);
  }
});

test("R82: the Soniox key is required only for soniox; the ElevenLabs key always", () => {
  // elevenlabs (the default): no Soniox key needed, its field is empty.
  expect(loadConfig(NO_SONIOX)).toMatchObject({ sttVendor: "elevenlabs", sonioxApiKey: "", elevenLabsApiKey: "c" });
  // When set, it is still read.
  expect(loadConfig(SECRETS).sonioxApiKey).toBe("a");
  // soniox: the Soniox key missing names that key only.
  expect(() => loadConfig({ ...NO_SONIOX, STT_VENDOR: "soniox" })).toThrow(/^missing required environment variables: SONIOX_API_KEY$/);
  expect(loadConfig({ ...SECRETS, STT_VENDOR: "soniox" }).sonioxApiKey).toBe("a");
  // The ElevenLabs key is required for either vendor (speech uses it too).
  const { ELEVENLABS_API_KEY: _e, ...noEleven } = SECRETS;
  expect(() => loadConfig(noEleven)).toThrow(/^missing required environment variables: ELEVENLABS_API_KEY$/);
  expect(() => loadConfig({ ...noEleven, STT_VENDOR: "soniox" })).toThrow(/^missing required environment variables: ELEVENLABS_API_KEY$/);
});

test("R82: ELEVENLABS_STT_MODEL defaults to scribe_v3_live and can be set", () => {
  expect(loadConfig(SECRETS).elevenLabsSttModel).toBe("scribe_v3_live");
  expect(loadConfig({ ...SECRETS, ELEVENLABS_STT_MODEL: "scribe_v4_live" }).elevenLabsSttModel).toBe("scribe_v4_live");
  expect(loadConfig({ ...SECRETS, STT_VENDOR: "soniox" }).elevenLabsSttModel).toBe("scribe_v3_live");
});

test("R89: STT_SILENCE_MS is a whole number from 500 to 3000, default 800, checked for either vendor", () => {
  expect(loadConfig(SECRETS).sttSilenceMs).toBe(800);
  expect(loadConfig({ ...SECRETS, STT_SILENCE_MS: "500" }).sttSilenceMs).toBe(500);
  expect(loadConfig({ ...SECRETS, STT_SILENCE_MS: "3000" }).sttSilenceMs).toBe(3000);
  for (const bad of ["499", "3001", "0"]) {
    expect(() => loadConfig({ ...SECRETS, STT_SILENCE_MS: bad }), bad).toThrow(/^STT_SILENCE_MS must be from 500 to 3000$/);
    expect(() => loadConfig({ ...SECRETS, STT_VENDOR: "soniox", STT_SILENCE_MS: bad }), bad).toThrow(/^STT_SILENCE_MS /);
  }
  expect(() => loadConfig({ ...SECRETS, STT_SILENCE_MS: "800.5" })).toThrow(/^STT_SILENCE_MS must be an integer/);
});

test("R88: the FLAG_CONFIDENCE default depends on the speech-to-text vendor; a set value wins for either", () => {
  expect(loadConfig(SECRETS).flagConfidence).toBe(0.3);
  expect(loadConfig({ ...SECRETS, STT_VENDOR: "elevenlabs" }).flagConfidence).toBe(0.3);
  expect(loadConfig({ ...SECRETS, STT_VENDOR: "soniox" }).flagConfidence).toBe(0.6);
  expect(loadConfig({ ...SECRETS, FLAG_CONFIDENCE: "0.45" }).flagConfidence).toBe(0.45);
  expect(loadConfig({ ...SECRETS, STT_VENDOR: "soniox", FLAG_CONFIDENCE: "0.45" }).flagConfidence).toBe(0.45);
  expect(loadConfig({ ...SECRETS, FLAG_CONFIDENCE: "" }).flagConfidence).toBe(0.3);
});

test("R82: the Soniox settings keep their names and defaults, and are read whatever the vendor", () => {
  expect(loadConfig(NO_SONIOX)).toMatchObject({ sonioxModel: "stt-rt-v5", sonioxUrl: "wss://stt-rt.soniox.com/transcribe-websocket" });
  expect(loadConfig({ ...NO_SONIOX, SONIOX_MODEL: "stt-x", SONIOX_URL: "ws://127.0.0.1:1/x" }))
    .toMatchObject({ sonioxModel: "stt-x", sonioxUrl: "ws://127.0.0.1:1/x" });
});

test("error messages never echo values", () => {
  const values = { ...SECRETS, ANTHROPIC_API_KEY: "sk-ant-SECRET", GEMINI_API_KEY: "gem-SECRET" };
  for (const env of [{ ...values, PORT: "SECRET" }, { ...values, TRANSLATION_EFFORT: "SECRET" }, { ...values, TRANSLATION_FALLBACKS: "SECRET" },
    { ...values, TRANSLATION_VENDOR: "SECRET" }, { ...values, GEMINI_THINKING_LEVEL: "SECRET" },
    { ...values, STT_VENDOR: "SECRET" }, { ...values, STT_SILENCE_MS: "98765" },
    { ...values, PORT: "98765" }, { ...values, IDLE_S: "0.98765" }]) {
    expect(() => loadConfig(env)).toThrow();
    try { loadConfig(env); } catch (e) { expect((e as Error).message).not.toMatch(/SECRET|98765/); }
  }
});

// R57: the abuse limits of Task 13 step 1 — default, override, range (errors name the variable).
const RANGES = [
  ["MAX_AUDIO_RATE", "maxAudioRate", 1, 4],
  ["AUDIO_BURST_MS", "audioBurstMs", 200, 10000],
  ["MAX_PENDING_REPLAYS", "maxPendingReplays", 1, 20],
  ["MAX_SESSIONS", "maxSessions", 1, 10000],
  ["IP_CONNECT_LIMIT", "ipConnectLimit", 1, 10000],
  ["IP_CONNECT_WINDOW_S", "ipConnectWindowS", 1, 3600],
  ["TRUSTED_PROXY_HOPS", "trustedProxyHops", 0, 5],
  ["MAX_SEND_BUFFER", "maxSendBuffer", 65536, 16777216],
] as const;

test.each(RANGES)("R57: %s overrides %s within %d–%d and refuses values outside", (name, key, min, max) => {
  expect(loadConfig({ ...SECRETS, [name]: String(min) })[key]).toBe(min);
  expect(loadConfig({ ...SECRETS, [name]: String(max) })[key]).toBe(max);
  for (const bad of [min - 1, max + 1]) {
    expect(() => loadConfig({ ...SECRETS, [name]: String(bad) }), `${name}=${bad}`).toThrow(new RegExp(`^${name} must be from ${min} to ${max}$`));
  }
});

test("R57: MAX_AUDIO_RATE may be fractional; the whole-number limits may not", () => {
  expect(loadConfig({ ...SECRETS, MAX_AUDIO_RATE: "2.25" }).maxAudioRate).toBe(2.25);
  expect(() => loadConfig({ ...SECRETS, MAX_AUDIO_RATE: "fast" })).toThrow(/^MAX_AUDIO_RATE /);
  for (const name of ["AUDIO_BURST_MS", "MAX_PENDING_REPLAYS", "MAX_SESSIONS", "IP_CONNECT_LIMIT", "IP_CONNECT_WINDOW_S", "TRUSTED_PROXY_HOPS", "MAX_SEND_BUFFER"])
    expect(() => loadConfig({ ...SECRETS, [name]: "3.5" }), name).toThrow(new RegExp(`^${name} must be an integer`));
});

// R68: a frame larger than the inbound bucket could never be paid for, so every full-size frame
// would be dropped for ever without an error. The bucket holds 32000 × rate × burst / 1000 bytes.
test("R68: MAX_AUDIO_FRAME may not exceed the inbound audio bucket; the error names the three variables", () => {
  // Smallest bucket: 32000 × 1 × 200 / 1000 = 6400 bytes, exactly the default frame.
  expect(loadConfig({ ...SECRETS, MAX_AUDIO_RATE: "1", AUDIO_BURST_MS: "200" }).maxAudioFrame).toBe(6400);
  // Largest bucket: 32000 × 4 × 10000 / 1000 = 1 280 000 bytes.
  expect(loadConfig({ ...SECRETS, MAX_AUDIO_RATE: "4", AUDIO_BURST_MS: "10000", MAX_AUDIO_FRAME: "1280000" }).maxAudioFrame).toBe(1280000);
  for (const env of [
    { ...SECRETS, MAX_AUDIO_RATE: "1", AUDIO_BURST_MS: "200", MAX_AUDIO_FRAME: "6401" },
    { ...SECRETS, MAX_AUDIO_RATE: "4", AUDIO_BURST_MS: "10000", MAX_AUDIO_FRAME: "1280001" },
    { ...SECRETS, MAX_AUDIO_FRAME: "96001" }, // defaults: 32000 × 1.5 × 2000 / 1000 = 96 000
  ]) {
    expect(() => loadConfig(env), env.MAX_AUDIO_FRAME).toThrow(/^MAX_AUDIO_FRAME .*MAX_AUDIO_RATE.*AUDIO_BURST_MS/);
    try { loadConfig(env); } catch (e) { expect((e as Error).message).not.toMatch(/\d/); }
  }
});

test("with no per-language voice a kind tries its own word's last resort, then the other", () => {
  const c = loadConfig(SECRETS);
  for (const lang of ["ar", "tr", "en"] as const) {
    expect(voiceFor(c, "woman-calm", lang)).toEqual({ candidates: ["e", "f"] });
    expect(voiceFor(c, "man-calm", lang)).toEqual({ candidates: ["e", "f"] });
    expect(voiceFor(c, "woman-clear", lang)).toEqual({ candidates: ["f", "e"] });
    expect(voiceFor(c, "man-clear", lang)).toEqual({ candidates: ["f", "e"] });
  }
});
test("only some voices set: unset ones are skipped, each id once, in the stated order", () => {
  const c = loadConfig({ ...SECRETS, VOICE_WOMAN_CALM_TR: "wc-tr", VOICE_MAN_CLEAR_TR: "mx-tr" });
  expect(voiceFor(c, "woman-calm", "tr").candidates).toEqual(["wc-tr", "mx-tr", "e", "f"]);
  expect(voiceFor(c, "woman-clear", "tr").candidates).toEqual(["wc-tr", "mx-tr", "f", "e"]);
  expect(voiceFor(c, "man-calm", "tr").candidates).toEqual(["mx-tr", "wc-tr", "e", "f"]);
  expect(voiceFor(c, "man-clear", "tr").candidates).toEqual(["mx-tr", "wc-tr", "f", "e"]);
  expect(voiceFor(c, "woman-calm", "en").candidates).toEqual(["e", "f"]); // nothing set for English
  // the same id set twice is tried once; a last resort that is also a per-language voice is not repeated
  const dup = loadConfig({ ...SECRETS, VOICE_MAN_CALM_AR: "e", VOICE_WOMAN_CLEAR_AR: "f", VOICE_MAN_CLEAR_AR: "x" });
  expect(voiceFor(dup, "man-calm", "ar").candidates).toEqual(["e", "x", "f"]);
});
test("the full set: six distinct ids in the order own, same sex, other sex (same word first), last resorts", () => {
  const env: Record<string, string> = { ...SECRETS };
  for (const k of ["WOMAN_CALM", "WOMAN_CLEAR", "MAN_CALM", "MAN_CLEAR"]) for (const l of ["AR", "TR", "EN"]) env[`VOICE_${k}_${l}`] = `${k}-${l}`;
  const c = loadConfig(env);
  expect(voiceFor(c, "man-calm", "tr").candidates).toEqual(["MAN_CALM-TR", "MAN_CLEAR-TR", "WOMAN_CALM-TR", "WOMAN_CLEAR-TR", "e", "f"]);
  expect(voiceFor(c, "woman-clear", "ar").candidates).toEqual(["WOMAN_CLEAR-AR", "WOMAN_CALM-AR", "MAN_CLEAR-AR", "MAN_CALM-AR", "f", "e"]);
  expect(voiceFor(c, "woman-calm", "en").candidates).toEqual(["WOMAN_CALM-EN", "WOMAN_CLEAR-EN", "MAN_CALM-EN", "MAN_CLEAR-EN", "e", "f"]);
  expect(voiceFor(c, "man-clear", "en").candidates).toEqual(["MAN_CLEAR-EN", "MAN_CALM-EN", "WOMAN_CLEAR-EN", "WOMAN_CALM-EN", "f", "e"]);
  for (const kind of VOICE_KINDS) for (const lang of ["ar", "tr", "en"] as const) {
    const ids = voiceFor(c, kind, lang).candidates;
    expect(ids).toHaveLength(6);
    expect(new Set(ids).size).toBe(6);
  }
  const blank = loadConfig({ ...SECRETS, VOICE_WOMAN_CALM_TR: "", VOICE_WOMAN_CLEAR_TR: "   " });
  expect(voiceFor(blank, "woman-calm", "tr").candidates).toEqual(["e", "f"]);
});
test("the two last resorts are trimmed like the twelve", () => {
  const c = loadConfig({ ...SECRETS, VOICE_CALM_ID: "  e  ", VOICE_CLEAR_ID: "\tf\n" });
  expect(c.voiceCalmId).toBe("e");
  expect(c.voiceClearId).toBe("f");
  expect(voiceFor(c, "man-calm", "tr").candidates).toEqual(["e", "f"]);
});

/** Reads a `NAME=value` settings file: blank lines and `#` comments are skipped, each line splits at the first `=`. */
function parseEnvFile(path: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const line of readFileSync(path, "utf8").split("\n")) {
    const t = line.trim();
    if (t === "" || t.startsWith("#")) continue;
    const i = t.indexOf("=");
    if (i > 0) out[t.slice(0, i)] = t.slice(i + 1);
  }
  return out;
}

test("the deployed settings file names only voice variables the engine reads, and gives every kind a voice of its own in every language", () => {
  const file = parseEnvFile("../deploy/vps/engine.env");
  const known = new Set(["VOICE_CALM_ID", "VOICE_CLEAR_ID",
    ...["WOMAN_CALM", "WOMAN_CLEAR", "MAN_CALM", "MAN_CLEAR"].flatMap(k => ["AR", "TR", "EN"].map(l => `VOICE_${k}_${l}`))]);
  expect(Object.keys(file).filter(n => n.startsWith("VOICE_")).filter(n => !known.has(n))).toEqual([]);
  const c = loadConfig({ ...SECRETS, ...file });
  const ids = new Set<string>();
  for (const kind of VOICE_KINDS) for (const lang of ["ar", "tr", "en"] as const) {
    const first = voiceFor(c, kind, lang).candidates[0];
    expect(file[`VOICE_${kind.toUpperCase().replace("-", "_")}_${lang.toUpperCase()}`]).toBe(first);
    ids.add(first!);
  }
  expect(ids.size).toBe(12);
  expect(c.voiceCalmId).toBe(voiceFor(c, "man-calm", "ar").candidates[0]);
  expect(c.voiceClearId).toBe(voiceFor(c, "woman-clear", "ar").candidates[0]);
});

test("the slow-start fallback settings default to flash-lite at minimal after 2500 ms; the range and an empty model are checked", () => {
  expect(loadConfig(SECRETS)).toMatchObject({
    translationFallbackModel: "gemini-3.5-flash-lite", translationFallbackThinkingLevel: "minimal", translationFirstTextMs: 2500,
  });
  // Unlike the other settings, an empty value is a choice here: no fallback.
  expect(loadConfig({ ...SECRETS, TRANSLATION_FALLBACK_MODEL: "" }).translationFallbackModel).toBe("");
  expect(loadConfig({ ...SECRETS, TRANSLATION_FALLBACK_MODEL: "gemini-x" }).translationFallbackModel).toBe("gemini-x");
  expect(loadConfig({ ...SECRETS, TRANSLATION_FALLBACK_THINKING_LEVEL: "low" }).translationFallbackThinkingLevel).toBe("low");
  expect(() => loadConfig({ ...SECRETS, TRANSLATION_FALLBACK_THINKING_LEVEL: "MINIMAL" })).toThrow(/^TRANSLATION_FALLBACK_THINKING_LEVEL must be one of: minimal, low, medium, high$/);
  expect(loadConfig({ ...SECRETS, TRANSLATION_FIRST_TEXT_MS: "500" }).translationFirstTextMs).toBe(500);
  expect(loadConfig({ ...SECRETS, TRANSLATION_FIRST_TEXT_MS: "10000" }).translationFirstTextMs).toBe(10000);
  for (const bad of ["100", "10001"]) {
    expect(() => loadConfig({ ...SECRETS, TRANSLATION_FIRST_TEXT_MS: bad })).toThrow(/^TRANSLATION_FIRST_TEXT_MS must be from 500 to 10000$/);
  }
});

test("TTS_TEXT_NORMALIZATION is on or off, default on", () => {
  expect(loadConfig(SECRETS).ttsTextNormalization).toBe("on");
  expect(loadConfig({ ...SECRETS, TTS_TEXT_NORMALIZATION: "off" }).ttsTextNormalization).toBe("off");
  expect(() => loadConfig({ ...SECRETS, TTS_TEXT_NORMALIZATION: "auto" })).toThrow(/^TTS_TEXT_NORMALIZATION must be one of: on, off$/);
});

test("ECHO_TRIM is on or off, default on", () => {
  expect(loadConfig(SECRETS).echoTrim).toBe("on");
  expect(loadConfig({ ...SECRETS, ECHO_TRIM: "off" }).echoTrim).toBe("off");
  expect(() => loadConfig({ ...SECRETS, ECHO_TRIM: "auto" })).toThrow(/^ECHO_TRIM must be one of: on, off$/);
});

test("ECHO_FRAGMENTS is on or off, default on", () => {
  expect(loadConfig(SECRETS).echoFragments).toBe("on");
  expect(loadConfig({ ...SECRETS, ECHO_FRAGMENTS: "off" }).echoFragments).toBe("off");
  expect(() => loadConfig({ ...SECRETS, ECHO_FRAGMENTS: "auto" })).toThrow(/^ECHO_FRAGMENTS must be one of: on, off$/);
});

test("SPEAK_IN_GAPS is on or off, default on; SPEAK_HOLD_MAX_MS is a whole number from 1000 to 30000, default 6000", () => {
  expect(loadConfig(SECRETS)).toMatchObject({ speakInGaps: "on", speakHoldMaxMs: 6000 });
  expect(loadConfig({ ...SECRETS, SPEAK_IN_GAPS: "off" }).speakInGaps).toBe("off");
  expect(() => loadConfig({ ...SECRETS, SPEAK_IN_GAPS: "auto" })).toThrow(/^SPEAK_IN_GAPS must be one of: on, off$/);
  for (const ok of [1000, 30000]) expect(loadConfig({ ...SECRETS, SPEAK_HOLD_MAX_MS: String(ok) }).speakHoldMaxMs).toBe(ok);
  for (const bad of ["999", "30001"]) {
    expect(() => loadConfig({ ...SECRETS, SPEAK_HOLD_MAX_MS: bad }), bad).toThrow("SPEAK_HOLD_MAX_MS must be from 1000 to 30000");
  }
  expect(() => loadConfig({ ...SECRETS, SPEAK_HOLD_MAX_MS: "1000.5" })).toThrow("SPEAK_HOLD_MAX_MS must be an integer");
});

test("STT_SECOND_TRY is on or off, default on", () => {
  expect(loadConfig(SECRETS).sttSecondTry).toBe("on");
  expect(loadConfig({ ...SECRETS, STT_SECOND_TRY: "off" }).sttSecondTry).toBe("off");
  expect(() => loadConfig({ ...SECRETS, STT_SECOND_TRY: "auto" })).toThrow(/^STT_SECOND_TRY must be one of: on, off$/);
});

test("EARLY_SENTENCES is on or off, default off; EARLY_AFTER_WORDS is 1-5 and EARLY_STABLE_MS 300-3000, whole numbers", () => {
  expect(loadConfig(SECRETS)).toMatchObject({ earlySentences: "off", earlyAfterWords: 2, earlyStableMs: 900 });
  expect(loadConfig({ ...SECRETS, EARLY_SENTENCES: "on" }).earlySentences).toBe("on");
  for (const bad of ["On", "0", "false"]) {
    expect(() => loadConfig({ ...SECRETS, EARLY_SENTENCES: bad }), bad).toThrow(/^EARLY_SENTENCES must be one of: on, off$/);
  }
  for (const [name, key, min, max] of [["EARLY_AFTER_WORDS", "earlyAfterWords", 1, 5], ["EARLY_STABLE_MS", "earlyStableMs", 300, 3000]] as const) {
    for (const ok of [min, max]) expect(loadConfig({ ...SECRETS, [name]: String(ok) })[key], `${name}=${ok}`).toBe(ok);
    for (const bad of [min - 1, max + 1]) {
      expect(() => loadConfig({ ...SECRETS, [name]: String(bad) }), `${name}=${bad}`).toThrow(`${name} must be from ${min} to ${max}`);
    }
    expect(() => loadConfig({ ...SECRETS, [name]: `${min}.5` })).toThrow(`${name} must be an integer`);
  }
});
