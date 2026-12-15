/** R55: the table never holds more keys than this; past it the oldest window is evicted. */
const MAX_KEYS = 10_000;

/**
 * R55: a fixed-window request counter per key (a client address), held in memory. Every request
 * counts, refused ones too. Windows are kept in the order they started, so expired ones are pruned
 * from the front on each request and the oldest is the first evicted.
 */
export class ConnectLimiter {
  private readonly windows = new Map<string, { start: number; count: number }>();

  constructor(private readonly o: { limit: number; windowMs: number; now: () => number }) {}

  /** Keys held in memory. */
  get size(): number { return this.windows.size; }

  /** Counts one request from `key`; `ok` is false once the key is past its limit in this window. */
  hit(key: string): { ok: boolean; count: number } {
    const now = this.o.now();
    for (const [k, w] of this.windows) {
      if (now - w.start < this.o.windowMs) break;
      this.windows.delete(k);
    }
    let w = this.windows.get(key);
    if (w === undefined) {
      const oldest = this.windows.keys().next();
      if (this.windows.size >= MAX_KEYS && oldest.done !== true) this.windows.delete(oldest.value);
      w = { start: now, count: 0 };
      this.windows.set(key, w);
    }
    w.count++;
    return { ok: w.count <= this.o.limit, count: w.count };
  }
}
