import type { LogFn } from "./server.js";

/** The error's code, else its name, for a log line; never its message or stack, which could hold transcript text. */
export function errorCode(err: unknown): string {
  if (err !== null && typeof err === "object" && "code" in err && typeof err.code === "string") return err.code;
  return err instanceof Error ? err.name : "unknown";
}

/** The part of `process` the guards use, so a test can pass an EventEmitter. */
export interface ProcessLike {
  on(event: "unhandledRejection" | "uncaughtException", listener: (err: unknown) => void): unknown;
  exit(code: number): unknown;
}

/**
 * M-c: a stray rejection is logged by its code and the engine keeps serving the other sessions;
 * an uncaught exception leaves the process in an unknown state, so it is logged and the process
 * exits 1 for the host to restart it.
 */
export function guardProcess(proc: ProcessLike, log: LogFn): void {
  proc.on("unhandledRejection", err => log("unhandled_rejection", { code: errorCode(err) }));
  proc.on("uncaughtException", err => {
    log("uncaught_exception", { code: errorCode(err) });
    proc.exit(1);
  });
}
