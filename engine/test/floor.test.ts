import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { Floor } from "../src/session/floor.js";

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

function floor(): { f: Floor<string>; ready: ReturnType<typeof vi.fn> } {
  const ready = vi.fn();
  return { f: new Floor<string>({ now: () => Date.now(), staleMs: 1500, maxMs: 6000, ready: () => { ready(); } }), ready };
}

test("the floor is taken from the opening until the close, or 1500 ms after the last change of the text", () => {
  const { f } = floor();
  expect(f.taken).toBe(false);
  f.opened();
  f.heard("a");
  vi.advanceTimersByTime(1000);
  f.heard("a"); // no change
  vi.advanceTimersByTime(499);
  expect(f.taken).toBe(true);
  vi.advanceTimersByTime(1);
  expect(f.taken).toBe(false);
  f.heard("a b");
  expect(f.taken).toBe(true);
  f.closed();
  expect(f.taken).toBe(false);
});

test("next gives the oldest entry once it may go, and says when to ask again", () => {
  const { f, ready } = floor();
  f.opened();
  f.park("x"); f.park("y");
  expect(f.next()).toBeUndefined();
  vi.advanceTimersByTime(1500);
  expect(ready).toHaveBeenCalledTimes(1);
  const x = f.next()!;
  expect(x.item).toBe("x");
  expect(f.reason(x)).toBe("stale");
  f.putBack(x);
  expect(f.items).toEqual(["x", "y"]);
});

test("an entry put back keeps its longest wait; a forgotten or discarded one leaves no timer", () => {
  const { f, ready } = floor();
  f.park("x"); f.park("y");
  const x = f.next()!;
  expect(f.reason(x)).toBe("free");
  f.opened();
  f.putBack(x);
  expect(f.next()).toBeUndefined();
  for (let i = 0; i < 6; i++) { vi.advanceTimersByTime(1000); f.heard(`${i}`); }
  expect(ready).toHaveBeenCalled();
  const again = f.next()!;
  expect(again).toBe(x);
  expect(f.reason(again)).toBe("max");
  f.forget(again);
  expect(f.next()?.item).toBe("y"); // as old as x
  f.opened();
  f.park("z");
  expect(f.next()).toBeUndefined();
  expect(f.discard(i => i === "z")).toEqual(["z"]);
  expect(vi.getTimerCount()).toBe(0);
});
