type Timer = ReturnType<typeof setTimeout>;

/** What ended a wait: nobody is talking, the open utterance stopped changing, or the wait was long enough. */
export type FloorReason = "free" | "stale" | "max";

/** Something parked: since when, and whether it has waited the longest time. */
export interface Parked<T> { readonly item: T; readonly at: number; expired: boolean; timer?: Timer; gone?: boolean }

/**
 * Who has the floor, and what waits for it, oldest first. Someone is talking while an utterance is open and its
 * text changed less than `staleMs` ago. The longest wait is a timer per entry, so it holds whatever the clock does.
 * `ready` is called when the oldest entry may have become free to go: ask `next()` then.
 */
export class Floor<T> {
  private entries: Parked<T>[] = [];
  private open = false;
  private text = "";
  private changedAt = 0;
  private stale: Timer | undefined;

  constructor(private readonly o: { now: () => number; staleMs: number; maxMs: number; ready: () => void }) {}

  opened(): void {
    this.open = true;
    this.text = "";
    this.changedAt = this.o.now();
  }

  /** The open utterance's text; the same text again is not a change. */
  heard(text: string): void {
    if (text === this.text) return;
    this.text = text;
    this.changedAt = this.o.now();
  }

  closed(): void { this.open = false; }

  get taken(): boolean { return this.open && this.staleIn() > 0; }
  get items(): T[] { return this.entries.map(e => e.item); }

  /** Why this entry may go now; undefined while it has to wait. */
  reason(e: Parked<T>): FloorReason | undefined {
    if (!this.open) return "free";
    if (this.staleIn() <= 0) return "stale";
    return e.expired ? "max" : undefined;
  }

  park(item: T): void {
    const e: Parked<T> = { item, at: this.o.now(), expired: false };
    e.timer = setTimeout(() => { e.expired = true; this.o.ready(); }, this.o.maxMs);
    this.entries.push(e);
  }

  /** Takes the oldest entry out if it may go now; otherwise `ready` will be called when the open utterance can be stale. */
  next(): Parked<T> | undefined {
    clearTimeout(this.stale);
    const e = this.entries[0];
    if (e === undefined) return undefined;
    if (this.reason(e) !== undefined) return this.entries.shift();
    this.stale = setTimeout(() => this.o.ready(), this.staleIn());
    return undefined;
  }

  /** An entry that `next` gave and that has to wait after all: the oldest again, its time still running. */
  putBack(e: Parked<T>): void { this.entries.unshift(e); }

  /** An entry that `next` gave stops waiting for good: it is about to be spoken, or never will be. False when it had already. */
  forget(e: Parked<T>): boolean {
    if (e.gone === true) return false;
    e.gone = true;
    clearTimeout(e.timer);
    return true;
  }

  /** Takes the matching entries out for good and returns them. */
  discard(match: (item: T) => boolean): T[] {
    const gone = this.entries.filter(e => match(e.item));
    this.entries = this.entries.filter(e => !gone.includes(e));
    for (const e of gone) this.forget(e);
    if (this.entries.length === 0) clearTimeout(this.stale);
    return gone.map(e => e.item);
  }

  private staleIn(): number { return this.o.staleMs - (this.o.now() - this.changedAt); }
}
