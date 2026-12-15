const DAY_MS = 86_400_000;

interface Entry {
  /** UTC day (days since the epoch) the open session started on; undefined while none is open. */
  open: number | undefined;
  /** The UTC day `seconds` belong to. */
  day: number;
  seconds: number;
}

/**
 * Per-install usage limits, held in memory only (the engine stores nothing): one open session per
 * install id, and `dailyMinutes` of session time per id per UTC calendar day (spec §4 Limits).
 *
 * Accounting is deliberately simple: a session's seconds count in full to the UTC day it opened
 * on, even when it runs past midnight. Entries from earlier days are pruned when the day rolls
 * over, so memory holds only today's users and the sessions open now.
 */
export class UsageLimiter {
  private readonly limitSeconds: number;
  private readonly now: () => number;
  private readonly entries = new Map<string, Entry>();
  private day: number;

  constructor(o: { dailyMinutes: number; now: () => number }) {
    this.limitSeconds = o.dailyMinutes * 60;
    this.now = o.now;
    this.day = this.currentDay();
  }

  /** Install ids held in memory: those with a session open or seconds used today. */
  get size(): number {
    this.today();
    return this.entries.size;
  }

  /** "busy" while the id has a session open, "exhausted" once today's minutes are used up. */
  tryOpen(installId: string): "ok" | "busy" | "exhausted" {
    const today = this.today();
    const e = this.entries.get(installId);
    if (e?.open !== undefined) return "busy";
    if (usedOn(e, today) >= this.limitSeconds) return "exhausted";
    if (e === undefined) this.entries.set(installId, { open: today, day: today, seconds: 0 });
    else e.open = today;
    return "ok";
  }

  /** Seconds this id may still use today, never below 0. */
  remainingSeconds(installId: string): number {
    const today = this.today();
    return Math.max(0, this.limitSeconds - usedOn(this.entries.get(installId), today));
  }

  /**
   * Ends the id's open session and adds its seconds to the day it opened on. A close without an
   * open session (never opened, or closed twice) is ignored: there is no day to count it to.
   */
  close(installId: string, usedSeconds: number): void {
    const today = this.today();
    const e = this.entries.get(installId);
    if (e?.open === undefined) return;
    const day = e.open;
    e.open = undefined;
    if (e.day === day) e.seconds += usedSeconds;
    else if (e.day < day) { e.day = day; e.seconds = usedSeconds; }
    if (e.day < today) this.entries.delete(installId); // opened on an earlier day: nothing left to count today
  }

  private currentDay(): number { return Math.floor(this.now() / DAY_MS); }

  /** Today's UTC day; on a change of day, drops every entry that has neither an open session nor today's seconds. */
  private today(): number {
    const d = this.currentDay();
    if (d !== this.day) {
      this.day = d;
      for (const [id, e] of this.entries) if (e.open === undefined && e.day < d) this.entries.delete(id);
    }
    return d;
  }
}

function usedOn(e: Entry | undefined, day: number): number {
  return e !== undefined && e.day === day ? e.seconds : 0;
}
