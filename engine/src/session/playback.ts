/** An utterance's finished audio: when audio.end went out and how long the audio lasts. */
export interface AudioSpan { endedAt: number; ms: number }

type Timer = ReturnType<typeof setTimeout>;

/**
 * Ids the client reports as playing (for utterances, the phase `speaking`, spec §4). If the `ended`
 * report is lost, playing ends `capMs` after the audio's own duration, counted from its audio.end
 * (task-10 rulings, rule 8).
 */
export class PlaybackTracker {
  private readonly playing = new Map<string, Timer | undefined>();

  constructor(private readonly o: { now: () => number; capMs: number; expired: (id: string) => void }) {}

  /** The most recently started id that is still playing. */
  latest(): string | undefined { return [...this.playing.keys()].at(-1); }

  /** `audio` is the id's finished audio, or undefined while its audio is still being sent. */
  started(id: string, audio: AudioSpan | undefined): void {
    this.ended(id);
    this.playing.set(id, undefined);
    if (audio !== undefined) this.arm(id, audio);
  }

  ended(id: string): void {
    this.disarm(id);
    this.playing.delete(id);
  }

  /** New audio for the id: no cap until its new audio.end. */
  audioStarted(id: string): void { this.disarm(id); }

  audioEnded(id: string, audio: AudioSpan): void {
    if (this.playing.has(id)) this.arm(id, audio);
  }

  /** Forgets everything playing, without `expired`; returns the ids that were playing. */
  clear(): string[] {
    const ids = [...this.playing.keys()];
    for (const t of this.playing.values()) if (t !== undefined) clearTimeout(t);
    this.playing.clear();
    return ids;
  }

  private arm(id: string, audio: AudioSpan): void {
    this.disarm(id);
    const delay = Math.max(0, audio.endedAt + audio.ms + this.o.capMs - this.o.now());
    const timer = setTimeout(() => {
      if (this.playing.get(id) !== timer) return;
      this.playing.delete(id);
      this.o.expired(id);
    }, delay);
    this.playing.set(id, timer);
  }

  private disarm(id: string): void {
    const t = this.playing.get(id);
    if (t === undefined) return;
    clearTimeout(t);
    this.playing.set(id, undefined);
  }
}

/**
 * Replays the client reports as playing. They never change the phase, but a lost `ended` report is
 * capped like an utterance's, so that their echo window closes (`expired` closes it).
 */
export class ReplayPlayback {
  /** Replay ids that sent audio → their last finished audio (undefined while it is being sent). */
  private readonly audio = new Map<string, AudioSpan | undefined>();
  private readonly tracker: PlaybackTracker;

  constructor(o: { now: () => number; capMs: number; expired: (id: string) => void }) {
    this.tracker = new PlaybackTracker(o);
  }

  /** False, and nothing done, for an id that is not a replay with audio. */
  report(id: string, state: "started" | "ended"): boolean {
    if (!this.audio.has(id)) return false;
    if (state === "started") this.tracker.started(id, this.audio.get(id));
    else this.tracker.ended(id);
    return true;
  }

  audioStarted(id: string): void {
    this.audio.set(id, undefined);
    this.tracker.audioStarted(id);
  }

  audioEnded(id: string, audio: AudioSpan): void {
    this.audio.set(id, audio);
    this.tracker.audioEnded(id, audio);
  }

  /** Forgets everything playing, without `expired`; returns the ids that were playing. */
  clear(): string[] { return this.tracker.clear(); }
}
