// Live vendor bench (plan Task 12). `pnpm --filter engine bench -- --help` lists the flags;
// bench/README.md says how to run it. This file only wires the real process to runBench.
import { writeFileSync } from "node:fs";
import { parseArgs, USAGE, UsageError } from "./args.js";
import { loadPrices } from "./cost.js";
import { benchConfig, realWiring, runBench } from "./run.js";
import { loadSentences } from "./sentences.js";

const err = (line: string): void => { process.stderr.write(`${line}\n`); };

async function main(): Promise<number> {
  let args;
  try {
    args = parseArgs(process.argv.slice(2));
  } catch (e) {
    if (!(e instanceof UsageError)) throw e;
    if (e.message !== "help") err(e.message);
    err(USAGE);
    return e.message === "help" ? 0 : 64;
  }
  let cfg;
  try {
    cfg = benchConfig(process.env, args.stage);
  } catch (e) {
    err(`config: ${e instanceof Error ? e.message : "invalid"}`); // names variables, never values
    return 64;
  }
  const prices = loadPrices(new URL("./prices.json", import.meta.url));
  const sentences = args.stage === "text" ? loadSentences(new URL("./sentences.json", import.meta.url)) : undefined;
  return runBench(args, {
    cfg, prices, wiring: realWiring(cfg),
    ...(sentences === undefined ? {} : { sentences }),
    io: { out: text => process.stdout.write(text), err, writeFile: (path, text) => writeFileSync(path, text) },
  });
}

main().then(
  code => process.exit(code),
  (e: unknown) => {
    err(`bench: ${e instanceof Error ? e.message : "failed"}`);
    process.exit(1);
  },
);
