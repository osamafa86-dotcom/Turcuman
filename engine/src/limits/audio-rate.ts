/** One second of inbound speech: PCM s16le mono at 16 000 Hz. */
const BYTES_PER_S = 32_000;
/** R52: drops are logged at most this often per connection. */
const REPORT_EVERY_MS = 5_000;

/**
 * R52: bytes the inbound bucket holds when full: `burstMs` of audio at `rate` × real time.
 * R68: config refuses a MAX_AUDIO_FRAME larger than this, since such a frame could never be paid for.
 */
export function inboundAudioCapacity(rate: number, burstMs: number): number {
  return (BYTES_PER_S * rate * burstMs) / 1000;
}

/** A token bucket over bytes: refills at `perSecond`, holds at most `capacity`, starts full. */
export class TokenBucket {
  private tokens: number;
  private at: number;

  constructor(private readonly o: { perSecond: number; capacity: number; now: () => number }) {
    this.tokens = o.capacity;
    this.at = o.now();
  }

  /** Takes `n` tokens if all of them are there; otherwise takes none. */
  take(n: number): boolean {
    const now = this.o.now();
    // A clock that goes back refills nothing.
    this.tokens = Math.min(this.o.capacity, this.tokens + (Math.max(0, now - this.at) * this.o.perSecond) / 1000);
    this.at = now;
    if (n > this.tokens) return false;
    this.tokens -= n;
    return true;
  }
}

/**
 * R52: inbound audio of one connection at most `rate` × real time, with a burst of `burstMs` of
 * audio at that rate. A frame the bucket cannot pay for in full is refused whole and costs
 * nothing. Refusals are reported at most once per 5 s, with the frames and bytes refused since
 * the last report; refusals after the last report of a connection are not reported.
 */
export class InboundAudioRate {
  private readonly bucket: TokenBucket;
  private dropped = { frames: 0, bytes: 0 };
  private reportedAt: number | undefined;

  constructor(private readonly o: {
    rate: number;
    burstMs: number;
    now: () => number;
    report: (dropped: { frames: number; bytes: number }) => void;
  }) {
    this.bucket = new TokenBucket({ perSecond: BYTES_PER_S * o.rate, capacity: inboundAudioCapacity(o.rate, o.burstMs), now: o.now });
  }

  /** Whether a frame of `bytes` may go on to the session. */
  admit(bytes: number): boolean {
    if (this.bucket.take(bytes)) return true;
    this.dropped.frames++;
    this.dropped.bytes += bytes;
    const now = this.o.now();
    if (this.reportedAt === undefined || now - this.reportedAt >= REPORT_EVERY_MS) {
      this.reportedAt = now;
      const report = this.dropped;
      this.dropped = { frames: 0, bytes: 0 };
      this.o.report(report);
    }
    return false;
  }
}
