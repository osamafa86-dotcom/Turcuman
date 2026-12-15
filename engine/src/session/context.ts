import type { Exchange } from "../translate/types.js";

/**
 * The last `max` successful exchanges, oldest first (task-10 rulings, rule 7, Context). A guest
 * change starts a new epoch: the context empties, and jobs heard in an older epoch no longer add to it.
 */
export class ConversationContext {
  private items: { id: string; ex: Exchange }[] = [];
  private current = 0;

  constructor(private readonly max: number) {}

  get epoch(): number { return this.current; }

  /** Context for utterance `id`, without its own earlier exchange: a re-translation must not see it. */
  for(id: string): Exchange[] {
    return this.items.filter(i => i.id !== id).map(i => ({ ...i.ex }));
  }

  /**
   * A fix replaces the utterance's exchange where it stands; otherwise the exchange is appended.
   * Session's choice: a fixed utterance whose exchange has already aged out is appended as new.
   */
  add(id: string, epoch: number, ex: Exchange): void {
    if (epoch !== this.current) return;
    const i = this.items.findIndex(x => x.id === id);
    if (i >= 0) this.items[i] = { id, ex };
    else this.items.push({ id, ex });
    while (this.items.length > Math.max(0, this.max)) this.items.shift();
  }

  reset(): void {
    this.items = [];
    this.current++;
  }
}
