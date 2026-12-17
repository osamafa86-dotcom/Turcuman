import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { FirstTextFallback } from "../src/translate/first-text-fallback.js";
import { TranslationError, type TranslateRequest, type Translator } from "../src/translate/types.js";

const REQ: TranslateRequest = { from: "tr", to: "ar", source: "merhaba", context: [] };

type Gen = (signal: AbortSignal) => AsyncGenerator<string>;
interface Fake extends Translator { calls: AbortSignal[] }

/** A translator whose behaviour is a generator; it records the signal of every call. */
function fake(gen: Gen): Fake {
  const calls: AbortSignal[] = [];
  return { calls, translate(_req, signal) { calls.push(signal); return gen(signal); } };
}

const sleep = (ms: number): Promise<void> => new Promise(resolve => setTimeout(resolve, ms));

/** Resolves when the signal aborts, so a fake can end quietly like a real translator. */
const aborted = (signal: AbortSignal): Promise<void> =>
  new Promise(resolve => (signal.aborted ? resolve() : signal.addEventListener("abort", () => resolve(), { once: true })));

const textOf = (...parts: string[]): Fake => fake(async function* () { for (const p of parts) yield p; });

function collect(it: AsyncIterable<string>): { text: Promise<string>; error: Promise<unknown> } {
  let out = "";
  const done = (async () => { for await (const d of it) out += d; })();
  return { text: done.then(() => out, () => out), error: done.then(() => undefined, e => e) };
}

const unhandled: unknown[] = [];
const onUnhandled = (reason: unknown): void => { unhandled.push(reason); };

beforeEach(() => {
  vi.useFakeTimers();
  unhandled.length = 0;
  process.on("unhandledRejection", onUnhandled);
});
afterEach(() => {
  process.off("unhandledRejection", onUnhandled);
  vi.useRealTimers();
});

test("aFastFirstTextKeepsThePrimary", async () => {
  const primary = fake(async function* () { await sleep(100); yield "a"; yield "b"; });
  const fallback = textOf("X");
  const onFallback = vi.fn();
  const run = collect(new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, new AbortController().signal));
  await vi.advanceTimersByTimeAsync(3000);
  expect(await run.text).toBe("ab");
  expect(fallback.calls).toHaveLength(0);
  expect(onFallback).not.toHaveBeenCalled();
});

test("aSlowStartSwitchesToTheFallback", async () => {
  const primary = fake(async function* (signal) { await aborted(signal); });
  const fallback = textOf("fast", " text");
  const onFallback = vi.fn();
  const run = collect(new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, new AbortController().signal));
  await vi.advanceTimersByTimeAsync(2499);
  expect(onFallback).not.toHaveBeenCalled();
  await vi.advanceTimersByTimeAsync(1);
  expect(await run.text).toBe("fast text");
  expect(primary.calls[0]!.aborted).toBe(true);
  expect(onFallback).toHaveBeenCalledTimes(1);
  expect(onFallback).toHaveBeenCalledWith("slow");
});

test("aLateAnswerFromTheSlowModelIsIgnored", async () => {
  // This primary ignores its signal: after the switch it yields text and then rejects.
  const primary = fake(async function* () { await sleep(2600); yield "late"; throw new TranslationError("translation_failed"); });
  const fallback = fake(async function* () { await sleep(500); yield "fast"; });
  const onFallback = vi.fn();
  const run = collect(new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, new AbortController().signal));
  await vi.advanceTimersByTimeAsync(5000);
  expect(await run.text).toBe("fast");
  expect(await run.error).toBeUndefined();
  await vi.advanceTimersByTimeAsync(0);
  expect(unhandled).toEqual([]);
});

test("aFailureBeforeTextFallsBack", async () => {
  const primary = fake(async function* () { await sleep(50); throw new TranslationError("translation_failed"); });
  const fallback = textOf("fast");
  const onFallback = vi.fn();
  const run = collect(new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, new AbortController().signal));
  await vi.advanceTimersByTimeAsync(50);
  expect(await run.text).toBe("fast");
  expect(onFallback).toHaveBeenCalledTimes(1);
  expect(onFallback).toHaveBeenCalledWith("failed");
  expect(vi.getTimerCount()).toBe(0);
});

test("aRefusalIsNotRetried", async () => {
  const primary = fake(async function* () { await sleep(10); throw new TranslationError("translation_declined"); });
  const fallback = textOf("fast");
  const onFallback = vi.fn();
  const run = collect(new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, new AbortController().signal));
  await vi.advanceTimersByTimeAsync(10);
  expect(await run.error).toMatchObject({ name: "TranslationError", code: "translation_declined" });
  expect(fallback.calls).toHaveLength(0);
  expect(onFallback).not.toHaveBeenCalled();
  expect(vi.getTimerCount()).toBe(0);
});

test("anEmptyPrimaryFallsBack", async () => {
  for (const parts of [[], [""], ["", ""]]) {
    const fallback = textOf("fast");
    const onFallback = vi.fn();
    const run = collect(new FirstTextFallback(textOf(...parts), fallback, 2500, onFallback).translate(REQ, new AbortController().signal));
    expect(await run.text).toBe("fast");
    expect(onFallback).toHaveBeenCalledWith("failed");
    expect(onFallback).toHaveBeenCalledTimes(1);
  }
  expect(vi.getTimerCount()).toBe(0);
});

test("anErrorAfterTextPropagates", async () => {
  const primary = fake(async function* () { yield "a"; throw new TranslationError("translation_failed"); });
  const fallback = textOf("fast");
  const onFallback = vi.fn();
  const seen: string[] = [];
  let error: unknown;
  try {
    for await (const d of new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, new AbortController().signal)) seen.push(d);
  } catch (e) { error = e; }
  expect(seen).toEqual(["a"]);
  expect(error).toMatchObject({ code: "translation_failed" });
  expect(fallback.calls).toHaveLength(0);
  expect(onFallback).not.toHaveBeenCalled();
  expect(vi.getTimerCount()).toBe(0);
});

test("anAbortBeforeTheSwitchStartsNoFallback", async () => {
  const primary = fake(async function* (signal) { await aborted(signal); });
  const fallback = textOf("fast");
  const onFallback = vi.fn();
  const ctl = new AbortController();
  const run = collect(new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, ctl.signal));
  await vi.advanceTimersByTimeAsync(1000);
  ctl.abort();
  expect(await run.text).toBe("");
  expect(primary.calls[0]!.aborted).toBe(true);
  await vi.advanceTimersByTimeAsync(5000);
  expect(fallback.calls).toHaveLength(0);
  expect(onFallback).not.toHaveBeenCalled();
  expect(vi.getTimerCount()).toBe(0);
});

test("anAbortDuringTheFallbackEndsQuietly", async () => {
  const primary = fake(async function* (signal) { await aborted(signal); });
  const fallback = fake(async function* (signal) { await aborted(signal); });
  const onFallback = vi.fn();
  const ctl = new AbortController();
  const run = collect(new FirstTextFallback(primary, fallback, 2500, onFallback).translate(REQ, ctl.signal));
  await vi.advanceTimersByTimeAsync(2500);
  expect(fallback.calls).toHaveLength(1);
  ctl.abort();
  expect(await run.text).toBe("");
  expect(await run.error).toBeUndefined();
  expect(fallback.calls[0]!.aborted).toBe(true);
  expect(onFallback).toHaveBeenCalledWith("slow");
});
