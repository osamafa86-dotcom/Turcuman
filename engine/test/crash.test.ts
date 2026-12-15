import { EventEmitter } from "node:events";
import { errorCode, guardProcess } from "../src/crash.js";

function fakeProcess() {
  const proc = Object.assign(new EventEmitter(), { exit: vi.fn() });
  const logs: { event: string; fields: Record<string, unknown> }[] = [];
  guardProcess(proc, (event, fields) => { logs.push({ event, fields }); });
  return { proc, logs };
}

test("M-c: an unhandled rejection logs its code only and the process keeps running", () => {
  const { proc, logs } = fakeProcess();
  proc.emit("unhandledRejection", Object.assign(new Error("Merhaba, nasılsın?"), { code: "ECONNRESET" }));
  proc.emit("unhandledRejection", new TypeError("كيف حالك"));
  proc.emit("unhandledRejection", "a bare string with transcript text");
  expect(logs).toEqual([
    { event: "unhandled_rejection", fields: { code: "ECONNRESET" } },
    { event: "unhandled_rejection", fields: { code: "TypeError" } },
    { event: "unhandled_rejection", fields: { code: "unknown" } },
  ]);
  expect(proc.exit).not.toHaveBeenCalled();
});

test("M-c: an uncaught exception logs its code and exits 1 so the host restarts the engine", () => {
  const { proc, logs } = fakeProcess();
  proc.emit("uncaughtException", new RangeError("Evet, hâlâ kiralık mı?"));
  expect(logs).toEqual([{ event: "uncaught_exception", fields: { code: "RangeError" } }]);
  expect(proc.exit).toHaveBeenCalledWith(1);
});

test("errorCode gives a string code, else the error's name, else unknown; never the message", () => {
  expect(errorCode(Object.assign(new Error("secret"), { code: "EMFILE" }))).toBe("EMFILE");
  expect(errorCode(Object.assign(new Error("secret"), { code: 42 }))).toBe("Error");
  expect(errorCode({ message: "secret" })).toBe("unknown");
  expect(errorCode(null)).toBe("unknown");
});
