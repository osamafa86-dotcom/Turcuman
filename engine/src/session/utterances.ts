import type { Flag, Lang, Who } from "../protocol.js";
import type { FlagOptions } from "./options.js";
import type { AudioSpan } from "./playback.js";

export interface Utt {
  id: string;
  who: Who;
  lang: Lang;
  /** The pair's other language when it became final. */
  to: Lang;
  /** Context epoch it was heard in (a guest change starts a new one). */
  epoch: number;
  state: "open" | "final" | "dropped";
  /** When it opened: its first heard token arrived and `state{hearing}` went out. The echo check tests this time (R37). */
  openedAt: number;
  /** Whether the app's own speech was playing when it opened (decided once, then logged). */
  play: boolean;
  text: string;
  flags: Flag[];
  options?: FlagOptions;
  /** audio.start went out for it at least once. */
  audible: boolean;
  /** Its last finished audio; undefined while audio is being sent. */
  lastAudio?: AudioSpan;
}

/**
 * The session's utterances by id. Ids come from the segmenter in open order, dropped ones included
 * (task-10 rulings, rule 5); they are renumbered so that a rebuilt segmenter, which starts again at
 * u1, continues the session's numbering.
 */
export class Utterances {
  private readonly byId = new Map<string, Utt>();
  private segIds = new Map<string, string>();
  private count = 0;

  /** The session id for a segmenter id; the next free one the first time it is seen. */
  idFor(segId: string): string {
    let id = this.segIds.get(segId);
    if (id === undefined) {
      id = `u${++this.count}`;
      this.segIds.set(segId, id);
    }
    return id;
  }

  /** The session id already given to a segmenter id, or undefined. Never allocates. */
  known(segId: string): string | undefined { return this.segIds.get(segId); }

  /** A new segmenter numbers from u1 again. */
  newSegmenter(): void { this.segIds = new Map(); }

  get(id: string): Utt | undefined { return this.byId.get(id); }
  add(utt: Utt): void { this.byId.set(utt.id, utt); }
  all(): IterableIterator<Utt> { return this.byId.values(); }

  /** A final, not dropped utterance with a flag numbered `flag`: what fix and keep accept (rules 11, 12). */
  flagged(id: string, flag: number): Utt | undefined {
    const utt = this.byId.get(id);
    return utt?.state === "final" && utt.flags.some(f => f.n === flag) ? utt : undefined;
  }
}
