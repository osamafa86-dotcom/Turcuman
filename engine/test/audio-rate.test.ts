import { InboundAudioRate, TokenBucket } from "../src/limits/audio-rate.js";

// R52: the bucket is pure and runs on an injected clock, so every boundary is exact.

const FRAME = 6400; // 200 ms of 16 kHz s16le mono

function bucket(perSecond: number, capacity: number): { b: TokenBucket; clock: { t: number } } {
  const clock = { t: 1_000_000 };
  return { b: new TokenBucket({ perSecond, capacity, now: () => clock.t }), clock };
}

describe("TokenBucket", () => {
  test("starts full: the burst is admitted at once, the next take is refused", () => {
    const { b } = bucket(48_000, 96_000);
    for (let i = 0; i < 15; i++) expect(b.take(FRAME), `frame ${i}`).toBe(true);
    expect(b.take(FRAME)).toBe(false);
  });

  test("refills at its rate, with an exact boundary", () => {
    const { b, clock } = bucket(48_000, 96_000);
    expect(b.take(96_000)).toBe(true);
    clock.t += 99; // 4752 bytes back, one frame of 4800 does not fit
    expect(b.take(4_800)).toBe(false);
    clock.t += 1; // exactly 4800
    expect(b.take(4_800)).toBe(true);
    expect(b.take(2)).toBe(false);
  });

  test("a refused take consumes nothing", () => {
    const { b, clock } = bucket(32_000, 6_400);
    expect(b.take(6_400)).toBe(true);
    clock.t += 100; // 3200 back
    expect(b.take(6_400)).toBe(false);
    expect(b.take(3_200)).toBe(true);
  });

  test("a long silence banks no more than the capacity", () => {
    const { b, clock } = bucket(48_000, 96_000);
    expect(b.take(96_000)).toBe(true);
    clock.t += 3_600_000;
    expect(b.take(96_000)).toBe(true);
    expect(b.take(2)).toBe(false);
  });

  test("a clock that goes back refills nothing and takes nothing away", () => {
    const { b, clock } = bucket(32_000, 6_400);
    expect(b.take(3_200)).toBe(true);
    clock.t -= 10_000;
    expect(b.take(3_200)).toBe(true);
    expect(b.take(2)).toBe(false);
  });
});

describe("InboundAudioRate", () => {
  function gate(rate: number, burstMs: number): { g: InboundAudioRate; clock: { t: number }; reports: { frames: number; bytes: number }[] } {
    const clock = { t: 1_000_000 };
    const reports: { frames: number; bytes: number }[] = [];
    const g = new InboundAudioRate({ rate, burstMs, now: () => clock.t, report: r => reports.push(r) });
    return { g, clock, reports };
  }

  test("capacity is 32000 × rate × burst; refill is 32000 × rate per second", () => {
    const { g, clock } = gate(1.5, 2000); // 96 000 bytes, 48 000 per second
    for (let i = 0; i < 15; i++) expect(g.admit(FRAME)).toBe(true);
    expect(g.admit(FRAME)).toBe(false);
    clock.t += 133; // 6384 back
    expect(g.admit(FRAME)).toBe(false);
    clock.t += 1; // 6432
    expect(g.admit(FRAME)).toBe(true);
  });

  test("real time passes forever; twice real time is cut to the rate after the burst", () => {
    const real = gate(1, 200);
    for (let i = 0; i < 1000; i++) { real.clock.t += 40; expect(real.g.admit(1280)).toBe(true); }
    const fast = gate(1.5, 2000);
    let admitted = 0;
    for (let i = 0; i < 500; i++) { fast.clock.t += 20; if (fast.g.admit(1280)) admitted += 1280; } // 10 s at 2×
    expect(admitted).toBeLessThanOrEqual(96_000 + 48_000 * 10);
    expect(admitted).toBeGreaterThanOrEqual(96_000 + 48_000 * 10 - 2 * 1280); // what is left in the bucket is under two frames
  });

  test("drops are reported at most once per 5 s, with the frames and bytes dropped since the last report", () => {
    const { g, clock, reports } = gate(1, 200); // 6400 bytes
    expect(g.admit(6_400)).toBe(true);
    expect(g.admit(1_280)).toBe(false);
    expect(reports).toEqual([{ frames: 1, bytes: 1_280 }]);
    clock.t += 1_000;
    expect(g.admit(6_400)).toBe(true);
    expect(g.admit(1_280)).toBe(false);
    expect(g.admit(640)).toBe(false);
    clock.t += 3_999;
    expect(g.admit(6_400)).toBe(true);
    expect(g.admit(2)).toBe(false);
    expect(reports).toHaveLength(1); // 4999 ms since the report
    clock.t += 1;
    expect(g.admit(1_280)).toBe(false);
    expect(reports).toEqual([{ frames: 1, bytes: 1_280 }, { frames: 4, bytes: 1_280 + 640 + 2 + 1_280 }]);
  });
});
