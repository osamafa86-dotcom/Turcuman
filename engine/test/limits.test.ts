import { UsageLimiter } from "../src/session/limits.js";

const DAY = 86_400_000;
const A = "0b7c8a3e-5d2f-4c1a-9e6b-2f4d8c1a7e30";
const B = "6f1e2d3c-4b5a-4987-a6b5-c4d3e2f1a0b9";

function limiter(dailyMinutes = 120, start = Date.UTC(2026, 11, 15, 12, 0, 0)) {
  const clock = { t: start };
  return { clock, l: new UsageLimiter({ dailyMinutes, now: () => clock.t }) };
}

describe("UsageLimiter", () => {
  test("one open session per install id; free again after close", () => {
    const { l } = limiter();
    expect(l.tryOpen(A)).toBe("ok");
    expect(l.tryOpen(A)).toBe("busy");
    expect(l.tryOpen(B)).toBe("ok"); // ids are independent
    l.close(A, 10);
    expect(l.tryOpen(A)).toBe("ok");
  });

  test("exhausted once the seconds used today reach dailyMinutes × 60", () => {
    const { l } = limiter(120);
    expect(l.tryOpen(A)).toBe("ok");
    l.close(A, 7199);
    expect(l.tryOpen(A)).toBe("ok");
    l.close(A, 1);
    expect(l.tryOpen(A)).toBe("exhausted");
    expect(l.tryOpen(B)).toBe("ok");
  });

  test("remainingSeconds counts down from dailyMinutes × 60 and never goes below 0", () => {
    const { l } = limiter(120);
    expect(l.remainingSeconds(A)).toBe(7200);
    l.tryOpen(A); l.close(A, 600);
    expect(l.remainingSeconds(A)).toBe(6600);
    expect(l.remainingSeconds(B)).toBe(7200);
    l.tryOpen(A); l.close(A, 9000);
    expect(l.remainingSeconds(A)).toBe(0);
  });

  test("minutes reset at UTC midnight", () => {
    const { l, clock } = limiter(120, Date.UTC(2026, 11, 15, 23, 0, 0));
    l.tryOpen(A); l.close(A, 7200);
    expect(l.tryOpen(A)).toBe("exhausted");
    clock.t = Date.UTC(2026, 11, 15, 23, 59, 59, 999);
    expect(l.tryOpen(A)).toBe("exhausted");
    clock.t = Date.UTC(2026, 11, 16, 0, 0, 0);
    expect(l.remainingSeconds(A)).toBe(7200);
    expect(l.tryOpen(A)).toBe("ok");
  });

  test("a session's seconds count to the day it opened", () => {
    const { l, clock } = limiter(120, Date.UTC(2026, 11, 15, 23, 50, 0));
    expect(l.tryOpen(A)).toBe("ok");
    clock.t = Date.UTC(2026, 11, 16, 0, 20, 0);
    l.close(A, 1800); // opened yesterday: today's minutes stay untouched
    expect(l.remainingSeconds(A)).toBe(7200);

    expect(l.tryOpen(A)).toBe("ok");
    clock.t += DAY; // opened today, closed tomorrow: counts to today, which is over by then
    l.close(A, 600);
    expect(l.remainingSeconds(A)).toBe(7200);
  });

  test("an id that is not open is not busy after a stray close, and the stray seconds are not counted", () => {
    const { l } = limiter(120);
    l.close(A, 600);
    expect(l.remainingSeconds(A)).toBe(7200);
    expect(l.tryOpen(A)).toBe("ok");
  });

  test("entries from earlier days are pruned when the day rolls over; open sessions are kept", () => {
    const { l, clock } = limiter(120);
    for (let i = 0; i < 50; i++) {
      const id = `id-${i}`;
      l.tryOpen(id);
      l.close(id, 60);
    }
    l.tryOpen(A); // still open over midnight
    expect(l.size).toBe(51);
    clock.t += DAY;
    expect(l.tryOpen(B)).toBe("ok");
    expect(l.size).toBe(2); // A (open) and B (open); yesterday's usage is gone
    expect(l.tryOpen(A)).toBe("busy");
    l.close(A, 60); // counts to yesterday, so it is not kept either
    expect(l.size).toBe(1);
  });
});
