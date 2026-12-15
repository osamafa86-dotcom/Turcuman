import Anthropic from "@anthropic-ai/sdk";
import { loadConfig, type Config } from "./config.js";
import { errorCode, guardProcess } from "./crash.js";
import { createServer, type LogFn } from "./server.js";
import { UsageLimiter } from "./session/limits.js";
import { Session } from "./session/session.js";
import { sonioxFactory } from "./stt/soniox.js";
import { ClaudeAlternatives, ClaudeTranslator } from "./translate/claude.js";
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

  // Rule 12: one client for both Claude stages, with a short timeout and one retry (the SDK
  // defaults, 10 minutes and 2 retries, are far too long for live speech). M-a: 8 s for now;
  // Task 12 tunes it against measured latencies.
  const anthropic = new Anthropic({ apiKey: cfg.anthropicApiKey, timeout: 8_000, maxRetries: 1 });
  const stt = sonioxFactory(cfg);
  const translator = new ClaudeTranslator(anthropic, cfg);
  const alternatives = new ClaudeAlternatives(anthropic, cfg);
  const tts = new ElevenLabsTts(cfg);
  const limiter = new UsageLimiter({ dailyMinutes: cfg.dailyMinutes, now: Date.now });

  const server = createServer({
    config: cfg,
    limiter,
    log,
    makeSession: deps => new Session({ ...deps, stt, translator, alternatives, tts, config: cfg, now: Date.now, log }),
  });
  const port = await server.listen(cfg.port);
  log("listening", { port });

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
