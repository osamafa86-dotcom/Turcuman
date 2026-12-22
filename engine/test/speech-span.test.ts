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
/** The span is the end of `pcm`, `ms` long. */
function expectTail(pcm: Buffer, ms: number): void {
  const span = speechSpan(pcm);
  expect(span?.length).toBe(ms * 32);
  expect(span!.equals(pcm.subarray(pcm.length - ms * 32))).toBe(true);
}

test("silence has no speech", () => {
  expect(speechSpan(silence(3000))).toBeNull();
  expect(speechSpan(tone(3000, 100))).toBeNull();
  expect(speechSpan(Buffer.alloc(0))).toBeNull();
});

test("the span starts 1.5 s before the speech and runs to the end", () => {
  const pcm = join(silence(4000), tone(1000), silence(1000));
  expect(speechSpan(pcm)).toHaveLength(112_000);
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
  const pcm = join(silence(500), tone(500), silence(1000));
  expect(speechSpan(pcm)!.equals(pcm)).toBe(true);
});

test("a shorter last frame is ignored for the level and kept in the span", () => {
  const pcm = join(silence(500), tone(500), silence(1000), Buffer.alloc(100));
  expect(speechSpan(pcm)!.equals(pcm)).toBe(true);
});

test("a click is not speech", () => {
  expect(speechSpan(join(silence(1500), tone(40, 30_000), silence(1460)))).toBeNull();
});
