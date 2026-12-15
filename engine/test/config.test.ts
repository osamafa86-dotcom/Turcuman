import { loadConfig } from "../src/config.js";

const SECRETS = {
  SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c",
  APP_TOKEN: "d", VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f",
};

test("loadConfig applies defaults and names missing secrets", () => {
  const c = loadConfig({ SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c", APP_TOKEN: "d", VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" });
  expect(c).toMatchObject({ flagConfidence: 0.6, maxUtteranceMs: 12000, echoThreshold: 0.72, ttsMinChunk: 12,
    contextExchanges: 6, sessionMaxS: 1800, translationModel: "claude-opus-5-5", translationEffort: "low", ttsModel: "eleven_flash_v2_5" });
  expect(() => loadConfig({})).toThrow(/SONIOX_API_KEY.*ANTHROPIC_API_KEY.*ELEVENLABS_API_KEY.*APP_TOKEN/s);
});

test("every default from the global constraints", () => {
  expect(loadConfig(SECRETS)).toEqual({
    flagConfidence: 0.6, maxUtteranceMs: 12000, forceCutLookbackMs: 6000, echoThreshold: 0.72, echoTailMs: 600,
    ttsMinChunk: 12, contextExchanges: 6, sessionMaxS: 1800, idleS: 120, helloTimeoutMs: 5000, dailyMinutes: 120,
    sttKeepaliveMs: 10000, maxTextFrame: 8192, maxAudioFrame: 6400,
    sonioxModel: "stt-rt-v5", translationModel: "claude-opus-5-5", translationEffort: "low",
    translationFallbacks: "default", ttsModel: "eleven_flash_v2_5",
    sonioxUrl: "wss://stt-rt.soniox.com/transcribe-websocket", elevenLabsBaseUrl: "https://api.elevenlabs.io",
    sonioxApiKey: "a", anthropicApiKey: "b", elevenLabsApiKey: "c", appToken: "d", voiceCalmId: "e", voiceClearId: "f",
    port: 8080, devPage: false,
  });
});

test.each([
  ["FLAG_CONFIDENCE", "flagConfidence"], ["MAX_UTTERANCE_MS", "maxUtteranceMs"],
  ["FORCE_CUT_LOOKBACK_MS", "forceCutLookbackMs"], ["ECHO_THRESHOLD", "echoThreshold"], ["ECHO_TAIL_MS", "echoTailMs"],
  ["TTS_MIN_CHUNK", "ttsMinChunk"], ["CONTEXT_EXCHANGES", "contextExchanges"], ["SESSION_MAX_S", "sessionMaxS"],
  ["IDLE_S", "idleS"], ["HELLO_TIMEOUT_MS", "helloTimeoutMs"], ["DAILY_MINUTES", "dailyMinutes"],
  ["STT_KEEPALIVE_MS", "sttKeepaliveMs"], ["MAX_TEXT_FRAME", "maxTextFrame"], ["MAX_AUDIO_FRAME", "maxAudioFrame"],
  ["PORT", "port"],
] as const)("%s overrides %s", (name, key) => {
  expect(loadConfig({ ...SECRETS, [name]: "0.25" })[key]).toBe(0.25);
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
  const c = loadConfig({ ...SECRETS, SONIOX_MODEL: "stt-x", TRANSLATION_MODEL: "claude-sonnet-5-5", TRANSLATION_EFFORT: "medium",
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
    "SONIOX_API_KEY, ANTHROPIC_API_KEY, ELEVENLABS_API_KEY, APP_TOKEN, VOICE_CALM_ID, VOICE_CLEAR_ID");
  let message = "";
  try {
    loadConfig({ SONIOX_API_KEY: "sk-soniox-SECRET", ELEVENLABS_API_KEY: " ", APP_TOKEN: "tok-SECRET", VOICE_CLEAR_ID: "voice-SECRET" });
  } catch (e) {
    message = (e as Error).message;
  }
  expect(message).toMatch(/ANTHROPIC_API_KEY, ELEVENLABS_API_KEY, VOICE_CALM_ID$/);
  expect(message).not.toMatch(/SONIOX_API_KEY|APP_TOKEN|VOICE_CLEAR_ID|SECRET/);
});

test("error messages never echo values", () => {
  const values = { ...SECRETS, ANTHROPIC_API_KEY: "sk-ant-SECRET" };
  for (const env of [{ ...values, PORT: "SECRET" }, { ...values, TRANSLATION_EFFORT: "SECRET" }, { ...values, TRANSLATION_FALLBACKS: "SECRET" }]) {
    expect(() => loadConfig(env)).toThrow();
    try { loadConfig(env); } catch (e) { expect((e as Error).message).not.toContain("SECRET"); }
  }
});
