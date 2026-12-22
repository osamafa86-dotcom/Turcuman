import { expect, test } from "vitest";
import { speechSpan } from "../src/stt/speech-span.js";

/** PCM s16le, 16 kHz, mono: 32 bytes a millisecond. */
const silence = (ms: number): Buffer => Buffer.alloc(ms * 32);
/** A 300 Hz sine. */
function tone(ms: number, amplitude = 8000): Buffer {
  const out = Buffer.alloc(ms * 32);
  for (let i = 0; i < out.length / 2; i++) out.writeInt16LE(Math.round(amplitude * Math.sin((2 * Math.PI * 300 * i) / 16_000)), i * 2);
  return out;
}
const join = (...parts: Buffer[]): Buffer => Buffer.concat(parts);
/** The span of `pcm`, which has one. */
function spanOf(pcm: Buffer): { again: Buffer; later: Buffer } {
  const span = speechSpan(pcm);
  if (typeof span === "string") throw new Error(`no span: ${span}`);
  return span;
}
/** What is heard again is `pcm` from `fromMs` to `toMs` (its end by default), and `later` is the rest after it. */
function expectSpan(pcm: Buffer, fromMs: number, toMs = pcm.length / 32): void {
  const span = spanOf(pcm);
  expect(span.again.length).toBe((toMs - fromMs) * 32);
  expect(span.again.equals(pcm.subarray(fromMs * 32, toMs * 32))).toBe(true);
  expect(span.later.equals(pcm.subarray(toMs * 32))).toBe(true);
}
/** What is heard again is the last `ms` of `pcm`; nothing is left for later. */
const expectTail = (pcm: Buffer, ms: number): void => expectSpan(pcm, pcm.length / 32 - ms);

test("silence has no speech", () => {
  expect(speechSpan(silence(3000))).toBe("no_speech");
  expect(speechSpan(tone(3000, 100))).toBe("no_speech");
  expect(speechSpan(Buffer.alloc(0))).toBe("no_speech");
});

test("the span starts 1.5 s before the speech and runs to the end", () => {
  const pcm = join(silence(4000), tone(1000), silence(1000));
  expect(spanOf(pcm).again).toHaveLength(112_000);
  expectTail(pcm, 3500);
});

test("a short pause inside the speech stays inside the span", () => {
  expectTail(join(silence(3000), tone(500), silence(400), tone(500), silence(1000)), 1500 + 500 + 400 + 500 + 1000);
});

test("an earlier stretch more than 700 ms before is left out", () => {
  expectTail(join(tone(500), silence(3000), tone(500), silence(1000)), 1500 + 500 + 1000);
});

test("a gap of 700 ms ends the stretch; 680 ms does not", () => {
  expectTail(join(silence(3000), tone(500), silence(700), tone(500), silence(1000)), 1500 + 500 + 1000);
  expectTail(join(silence(3000), tone(500), silence(680), tone(500), silence(1000)), 1500 + 500 + 680 + 500 + 1000);
});

test("noise below a tenth of the loudest sample is not speech", () => {
  expectTail(join(tone(3000, 700), tone(500, 8000), tone(1000, 700)), 1500 + 500 + 1000);
});

test("speech near the start of the buffer starts at the buffer's start", () => {
  expectSpan(join(silence(500), tone(500), silence(1000)), 0);
});

test("a shorter last frame is ignored for the level and kept in the span", () => {
  const pcm = join(silence(500), tone(500), silence(1000), Buffer.alloc(100));
  expect(spanOf(pcm).again.equals(pcm)).toBe(true);
});

test("a click is not speech", () => {
  expect(speechSpan(join(silence(1500), tone(40, 30_000), silence(1460)))).toBe("no_speech");
});

test("a click after the speech does not hide it", () => {
  expectTail(join(silence(3000), tone(1000), silence(900), tone(40, 30_000), silence(300)), 1500 + 1000 + 900 + 40 + 300);
});

test("speech that started again is kept for the microphone, and the lost words before it are heard again", () => {
  const pcm = join(silence(3000), tone(2500), silence(1000), tone(300));
  expectSpan(pcm, 1500, 6200);
  expect(spanOf(pcm).later).toHaveLength(600 * 32);
});

test("speech still running with nothing before it gives no second try, and says why", () => {
  expect(speechSpan(join(silence(3000), tone(1000)))).toBe("still_running");
  // a click before it is not an earlier stretch
  expect(speechSpan(join(tone(40, 30_000), silence(3000), tone(1000)))).toBe("still_running");
});

test("speech has ended once 700 ms without any follow it; after 680 ms it has not", () => {
  expectTail(join(silence(3000), tone(500), silence(700)), 1500 + 500 + 700);
  expect(speechSpan(join(silence(3000), tone(500), silence(680)))).toBe("still_running");
});
