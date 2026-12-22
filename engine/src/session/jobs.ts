import type { Lang, Who } from "../protocol.js";
import type { Parked } from "./floor.js";
import type { Utt } from "./utterances.js";

/** What every job carries: its abort controllers and its one span of audio to the client. */
export interface JobBase {
  ctl: AbortController;
  /** Speech only: aborted with the job, and by turning speak off. */
  speechCtl: AbortController;
  cancelled: boolean;
  speechStopped: boolean;
  stage: "translate" | "speech" | "done";
  audioId: string;
  audioLang: Lang;
  audioText: string;
  audioOpen: boolean;
  audioBytes: number;
  firstAudioAt?: number;
}
/** Translate an utterance (or re-translate it after a fix), then speak it, or park its audio while someone is talking. */
export interface UttJob extends JobBase {
  kind: "utt"; utt: Utt; source: string; who: Who; finalAt: number;
  /** Queued a second time, only to speak its parked audio. */
  released?: Parked<UttSpeech>;
}
/** What is left of an utterance's job once it is translated. */
export interface UttSpeech { job: UttJob; sentences: string[]; firstTextAt: number }
/** Speak a client-chosen text (`speak`); `audioText` is the text. */
export interface ReplayJob extends JobBase { kind: "replay" }
export type Job = UttJob | ReplayJob;

export function jobBase(audioId: string, audioLang: Lang, audioText = ""): JobBase {
  return {
    ctl: new AbortController(), speechCtl: new AbortController(), cancelled: false, speechStopped: false,
    stage: "translate", audioId, audioLang, audioText, audioOpen: false, audioBytes: 0,
  };
}

/**
 * The session's one serial queue (task-10 rulings, rule 7): a job starts only when the one before it
 * has finished or was cancelled, so translation and audio of two jobs never interleave.
 */
export class JobQueue<J> {
  private waiting: J[] = [];
  private current: J | null = null;
  private closed = false;

  constructor(private readonly o: {
    run: (job: J) => Promise<void>;
    /** Marks the job cancelled and aborts its vendor calls. */
    cancel: (job: J) => void;
    /** After a job that was not cancelled has finished, before the next one starts. Must not throw. */
    finished: (job: J) => void;
    /** A job's run rejected (an unexpected exception). Must not throw. */
    fault: (err: unknown) => void;
    /** Registers the run so the session can wait for it to settle. */
    track: (p: Promise<unknown>) => void;
  }) {}

  get running(): J | null { return this.current; }

  /** The running job first, then the waiting ones in order. */
  get jobs(): J[] { return this.current === null ? [...this.waiting] : [this.current, ...this.waiting]; }

  push(job: J): void {
    this.waiting.push(job);
    this.pump();
  }

  /** Ahead of every waiting job; a running job still finishes first. */
  pushFront(job: J): void {
    this.waiting.unshift(job);
    this.pump();
  }

  /** Right behind the last waiting job that matches, or ahead of every waiting job when none does. */
  pushBehind(job: J, match: (job: J) => boolean): void {
    this.waiting.splice(this.waiting.findLastIndex(match) + 1, 0, job);
    this.pump();
  }

  /** Right ahead of the first waiting job that matches, or last when none does. */
  pushAhead(job: J, match: (job: J) => boolean): void {
    const at = this.waiting.findIndex(match);
    this.waiting.splice(at < 0 ? this.waiting.length : at, 0, job);
    this.pump();
  }

  /**
   * Cancels the matching jobs, running or waiting. A cancelled running job is let go at once rather
   * than awaited; the next job starts at the next push. Returns the cancelled running job, if any.
   */
  cancel(match: (job: J) => boolean): J | null {
    const r = this.current !== null && match(this.current) ? this.current : null;
    if (r !== null) {
      this.current = null;
      this.o.cancel(r);
    }
    this.waiting = this.waiting.filter(j => {
      if (!match(j)) return true;
      this.o.cancel(j);
      return false;
    });
    return r;
  }

  /** Cancels everything and takes no more work. */
  close(): void {
    this.closed = true;
    this.cancel(() => true);
  }

  private pump(): void {
    if (this.closed || this.current !== null) return;
    const job = this.waiting.shift();
    if (job === undefined) return;
    this.current = job;
    let run: Promise<void>;
    try { run = this.o.run(job); } catch (e) { run = Promise.reject(e); }
    this.o.track(run.then(() => undefined, e => this.o.fault(e)).then(() => {
      if (this.current !== job) return; // cancelled meanwhile
      this.current = null;
      this.o.finished(job);
      this.pump();
    }));
  }
}
