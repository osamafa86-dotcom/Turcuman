import { loadConfig, type Config } from "./config.js";
import { errorCode, guardProcess } from "./crash.js";
import { createServer, type LogFn } from "./server.js";
import { UsageLimiter } from "./session/limits.js";
import { Session } from "./session/session.js";
import { makeStt } from "./stt/index.js";
import { makeTranslation } from "./translate/index.js";
import { ElevenLabsTts } from "./tts/elevenlabs.js";

/** One JSON line per event on stdout (rule 13). Fields are ids, sizes, durations and codes only. */
const log: LogFn = (event, fields) => {
  process.stdout.write(`${JSON.stringify({ t: new Date().toISOString(), event, ...fields })}\n`);
};

async function main(): Promise<void> {
  guardProcess(process, log);
  let cfg: Config;
  try {
    cfg = loadConfig(process.env);
  } catch (err) {
    // loadConfig names variables, never their values (rule 15).
    process.stderr.write(`config: ${err instanceof Error ? err.message : "invalid"}\n`);
    process.exit(1);
  }

  // R91: STT_VENDOR chooses the speech-to-text vendor.
  const stt = makeStt(cfg);
  // R79: only the chosen vendor's client is built (rule 12's timeout and retry live there).
  const { translator, alternatives } = makeTranslation(cfg, log);
  const tts = new ElevenLabsTts(cfg, fetch, log);
  const limiter = new UsageLimiter({ dailyMinutes: cfg.dailyMinutes, now: Date.now });

  const server = createServer({
    config: cfg,
    limiter,
    log,
    makeSession: deps => new Session({ ...deps, stt, translator, alternatives, tts, config: cfg, now: Date.now, log }),
  });
  const port = await server.listen(cfg.port);
  // M9: what this container runs; vendor names and a switch, never a secret or a URL.
  log("listening", {
    port, stt: cfg.sttVendor, translation: cfg.translationVendor, devPage: cfg.devPage,
    // Model names and levels are no secrets; they show a primary model that never works behind the fallback.
    translationModel: cfg.translationModel, thinkingLevel: cfg.geminiThinkingLevel,
    fallbackModel: cfg.translationFallbackModel, fallbackThinkingLevel: cfg.translationFallbackThinkingLevel,
  });

  // Rule 14: a signal closes the server gracefully, then the process exits 0. `once`, so a second
  // signal during shutdown falls back to Node's default and ends the process at once.
  const stop = (): void => {
    log("shutdown", {});
    server.close().then(() => process.exit(0), () => process.exit(1));
  };
  process.once("SIGTERM", stop);
  process.once("SIGINT", stop);
}

main().catch((err: unknown) => {
  log("fatal", { code: errorCode(err) });
  process.exit(1);
});
