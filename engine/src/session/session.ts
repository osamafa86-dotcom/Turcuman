import { randomUUID } from "node:crypto";
import type { Config } from "../config.js";
import { EchoGuard } from "../echo/guard.js";
import { REPLAY_ID, voiceKind, type ClientMsg, type Flag, type Lang, type ServerMsg, type VoiceKind, type Who } from "../protocol.js";
import { Segmenter, type SegEvent } from "../segment/segmenter.js";
import { SttError, type SttFactory, type SttToken } from "../stt/types.js";
import { MarkerStream, wrapFlag } from "../text/markers.js";
import { hasSpeech } from "../text/normalize.js";
import { SentenceChunker } from "../text/sentences.js";
import { TranslationError, type AlternativesProvider, type Translator } from "../translate/types.js";
import { TtsError, type Tts } from "../tts/types.js";
import { ConversationContext } from "./context.js";
import { errorMsg, type ErrorCode } from "./errors.js";
import { Floor, type Parked } from "./floor.js";
import { JobQueue, jobBase, type Job, type ReplayJob, type UttJob, type UttSpeech } from "./jobs.js";
import { FlagOptions } from "./options.js";
import { PlaybackTracker, ReplayPlayback, type AudioSpan } from "./playback.js";
import { Recogniser } from "./recogniser.js";
import { speakInOrder } from "./speech.js";
import { Utterances, type Utt } from "./utterances.js";

export interface SessionDeps {
  stt: SttFactory; translator: Translator; alternatives: AlternativesProvider; tts: Tts;
  config: Config; now: () => number;
  send: (msg: ServerMsg) => void; sendAudio: (pcm: Buffer) => void;
  log: (event: string, fields: Record<string, string | number | boolean>) => void;
  /** Sent in `ready.session`; defaults to "s-" + a random UUID. */
  sessionId?: string;
  /**
   * Seconds of today's minutes this install had left when the connection opened. Once the
   * session's unpaused time since it was created reaches them, it ends with `limit_reached`
   * (R42, M-f). Undefined: no daily limit.
   */
  dailyRemainingS?: number;
}

type Phase = Extract<ServerMsg, { type: "state" }>["phase"];
type Hello = Extract<ClientMsg, { type: "hello" }>;
type ConfigMsg = Extract<ClientMsg, { type: "config" }>;
/** Why audio that was waiting for a gap will not be spoken. */
type SpeechDrop = "fix" | "speak_off" | "pause" | "end";
type Timing = Extract<ServerMsg, { type: "timing" }>;

const MINE: Lang = "ar";
const GUESTS: readonly Lang[] = ["tr", "en"];
const MAX_BUFFER_BYTES = 96_000; // 3 s of 16 kHz s16le mono
const DROP_WINDOW_MS = 10_000;
const TICK_MS = 1_000;
const LOST_REPORT_MS = 2_000;
/** R42: once a time cap is reached, the session waits this long at most for phase idle or paused. */
const CAP_GRACE_MS = 30_000;
/** An open utterance whose text has not changed for this long no longer keeps the app from speaking. */
const STALE_MS = 1_500;
const AUDIO_HZ = 16_000; // what the phone sends: s16le mono
const ACTIVE_PEAK = 328; // −40 dBFS of 32768
const BYTES_PER_MS = 48; // 24 kHz s16le mono
const MARKERS = /[⟦⟧]/gu;
const HAS_MARKER = /[⟦⟧]/u;
const stripMarkers = (s: string): string => s.replace(MARKERS, "");

const wordCount = (text: string): number => text.split(/\s+/u).filter(w => w !== "").length;

/**
 * One client conversation: recogniser → segmenter → echo check → one serial job queue
 * (translation, then speech; alternatives beside it) → wire messages. It follows spec §4 and the
 * task-10 rulings; a comment marks each choice that was the session's own.
 *
 * Everything that vendors and timers call back goes through `guard`, so nothing thrown here can
 * escape into an emitter: an exception becomes a fatal `internal` error.
 */
export class Session {
  readonly ended: Promise<{ code: number; reason: string }>;
  private resolveEnded!: (v: { code: number; reason: string }) => void;
  private readonly id: string;
  private readonly cfg: Config;
  private readonly echo: EchoGuard;
  private readonly rec: Recogniser;
  private readonly jobs: JobQueue<Job>;
  private readonly playback: PlaybackTracker;
  private readonly replays: ReplayPlayback;
  private readonly context: ConversationContext;
  private seg: Segmenter;
  private readonly utts = new Utterances();
  private open: Utt | null = null;
  /** Audio of finished translations that waits for a gap in the talk. */
  private readonly floor: Floor<UttSpeech>;

  private done = false;
  private greeted = false;
  private paused = false;
  private guest: Lang = "tr";
  private mode: "auto" | "ptt" = "auto";
  private speakOn = true;
  private voice: VoiceKind = "woman-calm";
  private rate = 1;
  private pressed: Who | null = null;
  private forced: Who | null = null;

  private readonly createdAt: number;
  private startedAt = 0;
  private audioS = 0;
  private activeS = 0;
  private peak = 0;
  private lastAudioAt = 0;
  /** M-f: time spent paused, and when the pause in progress began. */
  private pausedTotal = 0;
  private pausedSince: number | undefined;
  /** R42: when a time cap (session length or the daily remainder) was reached. */
  private capSince: number | undefined;
  private lastDropAt: number | undefined;
  private interval: ReturnType<typeof setInterval> | undefined;
  private sttClosed: Promise<void> = Promise.resolve();
  private lastPhase: string | undefined;
  private readonly pending = new Set<Promise<void>>();

  constructor(private readonly deps: SessionDeps) {
    this.cfg = deps.config;
    this.id = deps.sessionId ?? `s-${randomUUID()}`;
    this.ended = new Promise(r => { this.resolveEnded = r; });
    const now = (): number => this.deps.now();
    this.createdAt = now();
    this.echo = new EchoGuard({
      threshold: this.cfg.echoThreshold, tailMs: this.cfg.echoTailMs, now,
      trim: this.cfg.echoTrim === "on", fragments: this.cfg.echoFragments === "on",
    });
    this.context = new ConversationContext(this.cfg.contextExchanges);
    this.seg = this.newSegmenter();
    this.rec = new Recogniser({
      factory: deps.stt, now, keepaliveMs: this.cfg.sttKeepaliveMs, maxBufferBytes: MAX_BUFFER_BYTES,
      onTokens: tokens => this.guard(() => this.onTokens(tokens)),
      onDrop: err => this.guard(() => this.onDrop(err)),
      onNote: (event, fields) => this.log(event, fields),
      fault: err => this.internal(err),
      track: p => this.track(p),
      keepBufferOnFailure: () => this.mode === "auto",
      closeFailed: err => this.log("stt_close_failed", sttFields(err)),
    }, [MINE, this.guest]);
    this.jobs = new JobQueue<Job>({
      run: job => (job.kind === "utt" ? this.runUtt(job) : this.runReplay(job)),
      cancel: job => this.cancelJob(job),
      finished: () => this.guard(() => {
        this.releaseParked(); // before the phase: audio that may be spoken now is work in progress, not idle
        this.phase();
      }),
      fault: err => this.internal(err),
      track: p => this.track(p),
    });
    this.floor = new Floor<UttSpeech>({
      now, staleMs: STALE_MS, maxMs: this.cfg.speakHoldMaxMs, ready: () => this.guard(() => this.releaseParked()),
    });
    this.playback = new PlaybackTracker({
      now, capMs: LOST_REPORT_MS,
      expired: id => this.guard(() => {
        this.echo.playback(id, "ended"); // closes the echo window that `started` left open
        this.phase();
      }),
    });
    this.replays = new ReplayPlayback({
      now, capMs: LOST_REPORT_MS, expired: id => this.guard(() => this.echo.playback(id, "ended")),
    });
  }

  async handle(msg: ClientMsg): Promise<void> {
    this.guard(() => this.dispatch(msg));
  }

  audio(pcm: Buffer): void {
    this.guard(() => this.onAudio(pcm));
  }

  close(): Promise<void> {
    this.finish(1000, "closed");
    return this.sttClosed;
  }

  /** Milliseconds spent paused so far, frozen when the session ends (M-f: the server charges the rest). Never throws. */
  pausedMs(): number {
    try {
      return this.pausedTotal + (this.pausedSince === undefined ? 0 : this.deps.now() - this.pausedSince);
    } catch {
      return this.pausedTotal;
    }
  }

  /**
   * Test support: resolves once the job queue is empty and every pending recogniser open or close,
   * translation, alternatives and speech call has settled. Parked audio is not waited for.
   */
  async whenIdle(): Promise<void> {
    while (this.pending.size > 0) await Promise.all([...this.pending]);
  }

  // ---------------------------------------------------------------- client messages

  private dispatch(msg: ClientMsg): void {
    if (!this.greeted) {
      if (msg.type === "hello") this.hello(msg);
      else this.fatal("bad_message", 4400, "bad hello");
      return;
    }
    switch (msg.type) {
      case "hello": this.emitError("bad_message", false); return;
      case "config": this.onConfig(msg); return;
      case "ptt": this.onPtt(msg.who, msg.down); return;
      case "pause": this.onPause(); return;
      case "resume": this.onResume(); return;
      case "playback": this.onPlayback(msg.id, msg.state); return;
      case "fix": this.onFix(msg.id, msg.flag, msg.replacement); return;
      case "keep": this.onKeep(msg.id, msg.flag); return;
      case "speak": this.onSpeak(msg.id, msg.text, msg.lang); return;
      case "bye": this.finish(1000, "bye"); return;
    }
  }

  private hello(m: Hello): void {
    if (m.mine !== MINE || !GUESTS.includes(m.guest)) { this.fatal("unsupported_pair", 4400, "unsupported pair"); return; }
    this.greeted = true;
    this.guest = m.guest;
    this.mode = m.mode;
    this.speakOn = m.speak;
    this.voice = voiceKind(m.voice);
    this.rate = m.rate;
    this.startedAt = this.deps.now();
    this.lastAudioAt = this.startedAt;
    this.seg = this.newSegmenter();
    this.rec.setLanguages([MINE, this.guest]);
    this.emit({ type: "ready", v: 1, session: this.id, maxSeconds: this.cfg.sessionMaxS });
    this.phase();
    this.interval = setInterval(() => this.guard(() => this.tick()), TICK_MS);
    this.interval.unref?.();
    this.log("hello", { guest: this.guest, mode: this.mode, speak: this.speakOn, voice: this.voice, rate: this.rate });
  }

  private onConfig(m: ConfigMsg): void {
    if (m.guest !== undefined && !GUESTS.includes(m.guest)) {
      this.emitError("unsupported_pair", false); // the whole message is ignored (rule 14)
      return;
    }
    if (m.guest !== undefined && m.guest !== this.guest) this.changeGuest(m.guest);
    if (m.mode !== undefined && m.mode !== this.mode) this.changeMode(m.mode);
    if (m.voice !== undefined) this.voice = voiceKind(m.voice);
    if (m.rate !== undefined) this.rate = m.rate;
    if (m.speak !== undefined && m.speak !== this.speakOn) {
      this.speakOn = m.speak;
      // Speak off stops the utterance speech in progress (rule 14). Session's choice: a replay keeps
      // playing, since the user tapped it — the reason it is honoured with speak off (rule 13).
      if (!m.speak) this.stopSpeech();
    }
    this.phase();
  }

  /** Every utterance past its translation, spoken or waiting to be, ends without (more) audio, for good. */
  private stopSpeech(): void {
    for (const j of this.jobs.jobs) {
      if (j.kind !== "utt" || j.stage !== "speech") continue;
      j.speechStopped = true;
      j.speechCtl.abort();
      this.endAudio(j);
    }
    // Not through the queue: a job that has just parked may still be its running job, and must end there by itself.
    for (const s of this.discardParked(() => true, "speak_off")) this.sendTiming(s);
  }

  /** Rule 14: running and queued jobs finish in their own pair; the new pair starts without context. */
  private changeGuest(guest: Lang): void {
    this.dropOpen();
    void this.rec.close();
    this.guest = guest;
    this.rec.setLanguages([MINE, guest]);
    this.seg = this.newSegmenter();
    this.context.reset();
  }

  /** Rule 9. Session's choice: an utterance open under the old mode is finalised, not left hanging. */
  private changeMode(mode: "auto" | "ptt"): void {
    this.mode = mode;
    this.pressed = null;
    this.forced = null;
    this.seg.forceWho(null);
    if (this.open !== null) this.rec.finalize();
  }

  private onPtt(who: Who, down: boolean): void {
    if (this.mode !== "ptt") { this.log("ptt_ignored", {}); return; } // session's choice: no meaning in auto mode
    if (down) {
      this.pressed = who;
      this.forced = who; // lasts until the next press or a mode change, so a late endpoint keeps its side
      this.seg.forceWho(who);
    } else {
      this.pressed = null;
      this.rec.finalize();
    }
  }

  /** Rule 10, in its order. */
  private onPause(): void {
    if (this.paused) return;
    const running = this.cancelJobs(() => true, "pause");
    if (running !== null) this.endAudio(running);
    // Session's choice: alternatives in flight are work in progress too.
    for (const u of this.utts.all()) u.options?.cancel();
    this.dropOpen();
    void this.rec.close();
    // Session's choice: the client stops playback on pause; nothing counts as playing after resume,
    // so the echo windows its `started` reports left open close now (an `ended` may never come).
    for (const id of [...this.playback.clear(), ...this.replays.clear()]) this.echo.playback(id, "ended");
    this.paused = true;
    this.pausedSince = this.deps.now();
    this.phase();
  }

  private onResume(): void {
    if (!this.paused) return;
    const now = this.deps.now();
    this.paused = false;
    this.pausedTotal += now - (this.pausedSince ?? now);
    this.pausedSince = undefined;
    this.lastAudioAt = now; // R34: the idle clock restarts at resume
    this.phase();
  }

  private onPlayback(id: string, state: "started" | "ended"): void {
    this.echo.playback(id, state);
    const replay = this.replays.report(id, state);
    const utt = this.utts.get(id);
    if (!replay && utt?.audible !== true) return; // ids without audio leave the phase alone
    this.log("playback", { id, state });
    if (replay || utt === undefined) return; // a replay: capped for the echo guard only, no phase
    if (state === "started") this.playback.started(id, utt.lastAudio);
    else this.playback.ended(id);
    this.phase();
  }

  /** Rule 11. */
  private onFix(id: string, flag: number, replacement: string): void {
    const utt = this.utts.flagged(id, flag);
    const f = utt?.flags.find(x => x.n === flag);
    const text = stripMarkers(replacement); // markers must never come back in `revised`
    if (this.paused || utt === undefined || f === undefined || text.trim() === "") { this.emitError("bad_message", false, id); return; }
    utt.text = utt.text.slice(0, f.start) + text + utt.text.slice(f.end);
    utt.flags = [];
    utt.options?.cancel();
    const revisedAt = this.deps.now();
    this.emit({ type: "revised", id, text: utt.text, flags: [] });
    const running = this.cancelJobs(j => j.kind === "utt" && j.utt === utt, "fix");
    if (running !== null) this.endAudio(running);
    // Session's choice: the re-translation's timing counts from `revised`.
    this.jobs.pushFront(this.uttJob(utt, utt.text, revisedAt));
    this.phase();
  }

  /** Rule 12. */
  private onKeep(id: string, flag: number): void {
    const utt = this.utts.flagged(id, flag);
    if (utt === undefined) { this.emitError("bad_message", false, id); return; }
    utt.flags = [];
    utt.options?.cancel();
    this.emit({ type: "unflagged", id });
    this.phase();
  }

  /** Rule 13: queued like any job so it never interleaves; no translation messages, timing or phase. */
  private onSpeak(id: string, text: string, lang: Lang): void {
    const clean = stripMarkers(text);
    // B5: an id of the wrong shape is not echoed back (the protocol schema refuses it before this).
    if (!REPLAY_ID.test(id)) { this.emitError("bad_message", false); return; }
    if (this.paused || !hasSpeech(clean)) { this.emitError("bad_message", false, id); return; }
    // R53: a replay holds its slot while it waits or plays; it frees it when its speech ends, fails or is cancelled.
    const pendingReplays = this.jobs.jobs.filter(j => j.kind === "replay").length;
    if (pendingReplays >= this.cfg.maxPendingReplays) { this.emitError("bad_message", false, id); return; }
    this.jobs.push({ ...jobBase(id, lang, clean), kind: "replay" });
  }

  // ---------------------------------------------------------------- audio, recogniser, segmenter

  private onAudio(pcm: Buffer): void {
    if (!this.greeted) { this.fatal("bad_message", 4400, "bad hello"); return; }
    // Session's choice: frames the protocol forbids are ignored and do not count as received audio.
    if (pcm.length === 0 || pcm.length % 2 !== 0 || pcm.length > this.cfg.maxAudioFrame) {
      this.log("audio_rejected", { bytes: pcm.length });
      return;
    }
    // R34: idle is time without audio while not paused; audio during a pause changes nothing,
    // because resume restarts the clock anyway.
    this.countAudio(pcm);
    this.lastAudioAt = this.deps.now();
    if (this.paused) return;
    if (this.mode === "ptt" && this.pressed === null) return;
    this.rec.audio(pcm);
  }

  /** What the phone sent, whatever the session then does with it: seconds, seconds above -40 dBFS, peak. */
  private countAudio(pcm: Buffer): void {
    let peak = 0;
    for (let i = 0; i + 1 < pcm.length; i += 2) peak = Math.max(peak, Math.abs(pcm.readInt16LE(i)));
    const s = pcm.length / 2 / AUDIO_HZ;
    this.audioS += s;
    if (peak >= ACTIVE_PEAK) this.activeS += s;
    this.peak = Math.max(this.peak, peak);
  }

  private logAudio(): void {
    if (!this.greeted) return;
    const tenth = (x: number): number => Math.round(x * 10) / 10;
    this.log("audio_in", {
      s: tenth(this.audioS), activeS: tenth(this.activeS),
      peakDb: this.peak === 0 ? -96 : Math.round(20 * Math.log10(this.peak / 32768)) || 0, // never -0
    });
  }

  private onTokens(tokens: SttToken[]): void {
    if (this.paused) return;
    // Marker characters belong to the translator; whatever the recogniser hears, they never pass.
    const clean = tokens.map(t => (HAS_MARKER.test(t.text) ? { ...t, text: stripMarkers(t.text) } : t));
    for (const ev of this.seg.push(clean)) {
      if (this.done) return; // an event can end the session (R42); the rest are not handled
      this.onSegEvent(ev);
    }
  }

  /** Rule 4: flush what was heard, reopen silently once, a second drop within 10 s is fatal. */
  private onDrop(err: unknown): void {
    this.log("stt_drop", sttFields(err));
    for (const ev of this.seg.flush()) this.onSegEvent(ev);
    if (this.done) return;
    const now = this.deps.now();
    if (this.lastDropAt !== undefined && now - this.lastDropAt <= DROP_WINDOW_MS) {
      this.fatal("stt_unavailable", 1011, "stt unavailable");
      return;
    }
    this.lastDropAt = now;
    this.phase();
  }

  private onSegEvent(ev: SegEvent): void {
    const id = this.utts.idFor(ev.id);
    if (ev.kind === "dropped") {
      // Session's choice: an utterance whose first event is this drop never opened (it has no speaker).
      const known = this.utts.get(id);
      if (known !== undefined) known.state = "dropped";
      if (this.open?.id === id) this.closeOpen();
      this.releaseParked();
      this.emitDropped(id, "noise", known);
      this.phase();
      return;
    }
    let utt = this.utts.get(id);
    if (utt === undefined) {
      // Opening is an event of its own: state{hearing} precedes the first partial (rule 5), also
      // when the first tokens are already final.
      const openedAt = this.openTime(ev);
      utt = {
        id, who: ev.who, lang: ev.lang, to: this.other(ev.lang), epoch: this.context.epoch, state: "open",
        openedAt, play: this.echo.playing(openedAt), text: "", flags: [], audible: false,
      };
      this.utts.add(utt);
      this.open = utt;
      this.floor.opened();
      // Speech that began over the app's voice may be its echo, and the echo test needs the whole run: the segmenter
      // holds it until the endpoint. A partial is the segmenter's open utterance; one that opens with its final is whole.
      if (utt.play && ev.kind === "partial") this.seg.holdEarly();
      this.phase();
    }
    utt.who = ev.who;
    utt.lang = ev.lang;
    if (ev.kind === "partial") {
      if (this.open === utt) this.floor.heard(ev.text);
      this.emit({ type: "partial", id, who: ev.who, lang: ev.lang, text: ev.text });
      this.phase();
      return;
    }
    if (this.open === utt) this.closeOpen();
    // rule 6: before anything else; R37: by its open time. Echo sentences at the start and end are cut off.
    const kept = this.echo.trim(ev.lang, ev.text, utt.openedAt, { piece: ev.splitFrom !== undefined });
    const text = ev.text.slice(kept.start, kept.end);
    if (!hasSpeech(text)) {
      utt.state = "dropped";
      this.releaseParked();
      this.emitDropped(id, "echo", utt, wordCount(ev.text));
      this.phase();
      return;
    }
    if (text.length !== ev.text.length) {
      this.log("echo_trimmed", { id, head: kept.start, tail: ev.text.length - kept.end });
    }
    utt.state = "final";
    utt.text = text;
    utt.flags = ev.flags
      .filter(f => f.start >= kept.start && f.end <= kept.end)
      .map(f => ({ ...f, start: f.start - kept.start, end: f.end - kept.start }));
    utt.to = this.other(ev.lang);
    utt.epoch = this.context.epoch;
    const finalAt = this.deps.now();
    this.emit({ type: "final", id, who: ev.who, lang: ev.lang, text, flags: utt.flags.map(f => ({ ...f })) });
    this.log("final", {
      id, chars: text.length, flagged: utt.flags.length > 0, lang: ev.lang, who: ev.who,
      words: wordCount(text),
      play: utt.play, split: ev.splitFrom !== undefined, early: ev.early === true, ms: finalAt - utt.openedAt,
    });
    const flag = utt.flags[0];
    if (flag !== undefined) this.startAlternatives(utt, flag);
    // Audio that waited goes behind one whole translation: a final is only a short silence, and by the time that
    // translation is done it shows whether the speaker went on.
    const job = this.uttJob(utt, flag === undefined ? utt.text : wrapFlag(utt.text, flag), finalAt);
    this.jobs.insert(job, this.placeOfFinal());
    this.releaseParked(true);
    this.phase();
  }

  /** A piece cut off an utterance opened when that utterance did; an unknown parent counts as now. */
  private openTime(ev: SegEvent): number {
    if (ev.kind === "dropped" || ev.splitFrom === undefined) return this.deps.now();
    const parent = this.utts.known(ev.splitFrom);
    return (parent === undefined ? undefined : this.utts.get(parent)?.openedAt) ?? this.deps.now();
  }

  /** Session's choice: the segmenter's open utterance is discarded (flushed, events unsent) and reported as noise. */
  private dropOpen(): void {
    this.seg.flush();
    const utt = this.open;
    if (utt === null) return;
    this.closeOpen();
    this.releaseParked();
    utt.state = "dropped";
    this.emitDropped(utt.id, "noise", utt);
  }

  /** The caller releases parked audio: at once after a drop, behind the new job after a final. */
  private closeOpen(): void {
    this.open = null;
    this.floor.closed();
  }

  /**
   * `utt` is undefined for an utterance that never opened: it was not playing over (`play: false`) and open for 0 ms.
   * `words`: how many words the text dropped as echo had; 0 for noise.
   */
  private emitDropped(id: string, reason: "echo" | "noise", utt?: Utt, words = 0): void {
    this.emit({ type: "dropped", id, reason });
    this.log("dropped", {
      id, code: reason, words,
      play: utt?.play ?? false, ms: utt === undefined ? 0 : this.deps.now() - utt.openedAt,
    });
  }

  private newSegmenter(): Segmenter {
    // ElevenLabs only: a recogniser whose final tokens arrive over several pushes would lose a repeated word as already sent.
    const early = this.cfg.earlySentences === "on" && this.cfg.sttVendor === "elevenlabs";
    const s = new Segmenter({
      mine: MINE, guest: this.guest, flagConfidence: this.cfg.flagConfidence,
      maxUtteranceMs: this.cfg.maxUtteranceMs, lookbackMs: this.cfg.forceCutLookbackMs, now: () => this.deps.now(),
      ...(early ? { early: { afterWords: this.cfg.earlyAfterWords, stableMs: this.cfg.earlyStableMs } } : {}),
      onReconciled: counts => this.log("early_reconciled", counts),
    });
    s.forceWho(this.forced);
    this.utts.newSegmenter();
    return s;
  }

  private other(lang: Lang): Lang { return lang === MINE ? this.guest : MINE; }

  private startAlternatives(utt: Utt, flag: Flag): void {
    const req = { lang: utt.lang, sentence: utt.text, word: utt.text.slice(flag.start, flag.end), context: this.context.for(utt.id) };
    utt.options = new FlagOptions({
      flag: flag.n,
      request: signal => this.deps.alternatives.alternatives(req, signal),
      send: (n, options) => this.emit({ type: "options", id: utt.id, flag: n, options }),
      log: (event, fields) => this.log(event, { id: utt.id, ...fields }),
      track: p => this.track(p),
      guard: fn => this.guard(fn),
    });
  }

  // ---------------------------------------------------------------- jobs

  private uttJob(utt: Utt, source: string, finalAt: number): UttJob {
    return { ...jobBase(utt.id, utt.to), kind: "utt", utt, source, who: utt.who, finalAt };
  }

  private cancelJob(job: Job): void {
    job.cancelled = true;
    job.ctl.abort();
    job.speechCtl.abort();
  }

  /** The one way to cancel jobs: the matching ones, and the parked audio of those that ended. Returns the cancelled running job, if any. */
  private cancelJobs(match: (job: Job) => boolean, why: SpeechDrop): Job | null {
    this.discardParked(match, why);
    return this.jobs.cancel(match);
  }

  /** Discards and returns the matching audio that is parked; released audio not yet spoken will not be either, but its job stays in the queue. */
  private discardParked(match: (job: Job) => boolean, why: SpeechDrop): UttSpeech[] {
    for (const j of this.jobs.jobs) {
      if (j.kind !== "utt" || j.released === undefined || !match(j)) continue;
      if (this.floor.forget(j.released)) this.log("speech_dropped", { id: j.utt.id, why });
    }
    const gone = this.floor.discard(s => match(s.job));
    for (const s of gone) {
      this.cancelJob(s.job);
      this.log("speech_dropped", { id: s.job.utt.id, why });
    }
    return gone;
  }

  /** Rule 7, steps 1–6. */
  private async runUtt(job: UttJob): Promise<void> {
    if (job.released !== undefined) return this.speakParked(job, job.released);
    const { utt } = job;
    const markers = new MarkerStream();
    const chunker = new SentenceChunker(this.cfg.ttsMinChunk);
    const sentences: string[] = [];
    let firstTextAt: number | undefined;
    const t0 = this.deps.now();
    try {
      const req = { from: utt.lang, to: utt.to, source: job.source, context: this.context.for(utt.id) };
      for await (const raw of this.deps.translator.translate(req, job.ctl.signal)) {
        if (job.cancelled) return;
        const text = markers.push(raw);
        if (text === "") continue;
        firstTextAt ??= this.deps.now();
        this.emit({ type: "delta", id: utt.id, text });
        sentences.push(...chunker.push(text));
      }
    } catch (e) {
      if (!job.cancelled) this.translationFailed(job, e instanceof TranslationError ? e.code : "translation_failed");
      return;
    }
    if (job.cancelled) return;
    const { text, flags } = markers.finish();
    // Session's choice: an empty translation is a failure, not a silent success.
    if (firstTextAt === undefined || text.trim() === "") { this.translationFailed(job, "translation_failed"); return; }
    // A target flag stands only beside its source flag: unbalanced markers give none (MarkerStream),
    // markers nobody asked for are dropped, and a kept or fixed word has no flag left.
    const own = new Set(utt.flags.map(f => f.n));
    this.emit({ type: "translated", id: utt.id, lang: utt.to, text, flags: flags.filter(f => own.has(f.n)) });
    this.log("translated", { id: utt.id, chars: text.length, ms: this.deps.now() - t0 });
    this.context.add(utt.id, utt.epoch, { who: job.who, source: stripMarkers(job.source), target: text });
    utt.options?.release();

    job.stage = "speech";
    job.audioText = text;
    const speech: UttSpeech = { job, sentences: [...sentences, ...chunker.flush()], firstTextAt };
    // Audio keeps its order: it also waits behind audio that is parked, or released and not spoken yet.
    if (this.speakOn && this.cfg.speakInGaps === "on" && (this.floor.taken || this.floor.items.length > 0 || this.releasing())) {
      this.floor.park(speech); // the job ends here, so the text of the next one does not wait
      return;
    }
    if (this.speakOn) await this.speak(job, speech.sentences);
    if (!job.cancelled) this.sendTiming(speech);
  }

  /** The end of an utterance's job, spoken or not. */
  private sendTiming({ job, firstTextAt }: UttSpeech): void {
    job.stage = "done";
    const rel = (t: number): number => t - this.startedAt;
    const timing: Timing = { type: "timing", id: job.utt.id, endpointMs: rel(job.finalAt), finalMs: rel(job.finalAt), firstTextMs: rel(firstTextAt) };
    if (job.firstAudioAt !== undefined) timing.firstAudioMs = rel(job.firstAudioAt);
    this.emit(timing);
  }

  // ---------------------------------------------------------------- parked audio

  /** Whether parked audio is on its way: its job is queued again, or speaking. */
  private releasing(): boolean { return this.jobs.jobs.some(j => j.kind === "utt" && j.released !== undefined); }

  /** Released audio that still waits for its turn: its place among the waiting jobs, or -1. */
  private releasedAt(): number { return this.jobs.queued.findIndex(j => j.kind === "utt" && j.released !== undefined); }

  /**
   * Where a new final's job goes: last, but ahead of released audio, unless that has waited its longest (or a slow
   * translator would keep it out for as long as people talk) or an earlier sentence still waits behind it.
   */
  private placeOfFinal(): number {
    const queued = this.jobs.queued;
    const at = this.releasedAt();
    const audio = queued[at];
    if (audio?.kind !== "utt" || audio.released?.expired !== false || queued.slice(at).some(toTranslate)) return queued.length;
    return at;
  }

  /**
   * Queues the oldest parked audio if it may be spoken; one at a time, so each is judged by the floor of its moment.
   * It goes right behind the first sentence still to be translated, so that audio and text wait for at most one of the
   * other. `atFinal`: the sentence being translated does not count then, for the audio waits for a whole translation.
   * Released audio that finals have passed moves up to that place once it has waited its longest.
   */
  private releaseParked(atFinal = false): void {
    if (this.done) return;
    const queued = this.jobs.queued;
    const due = !toTranslate(this.jobs.running) && toTranslate(queued[0]) ? 1 : 0;
    const at = this.releasedAt();
    const out = queued[at];
    if (out?.kind === "utt" && out.released?.expired === true && at > due) this.jobs.insert(out, due);
    if (this.releasing()) return;
    const next = this.floor.next();
    if (next === undefined) return;
    const { job } = next.item;
    job.released = next;
    this.jobs.insert(job, atFinal ? queued.findIndex(toTranslate) + 1 : due); // none waits: the final's own job is running
  }

  private async speakParked(job: UttJob, parked: Parked<UttSpeech>): Promise<void> {
    await Promise.resolve(); // what closed an utterance may open the next one, or end the session, in the same call
    if (job.cancelled) return;
    if (!job.speechStopped) {
      const why = this.floor.reason(parked);
      if (why === undefined) { // someone began to talk while this waited for its turn
        delete job.released;
        this.floor.putBack(parked);
        return;
      }
      const ms = this.deps.now() - parked.at;
      if (ms > 0) this.log("speech_held", { id: job.utt.id, ms, why });
    }
    this.floor.forget(parked);
    await this.speak(job, parked.item.sentences); // nothing is spoken once speak was turned off
    if (!job.cancelled) this.sendTiming(parked.item);
  }

  /**
   * Deltas already sent stay with the client; nothing is spoken or kept as context. Session's
   * choice: pending options still follow the error — they are how a misheard word gets fixed.
   */
  private translationFailed(job: UttJob, code: "translation_failed" | "translation_declined"): void {
    job.stage = "done";
    this.emitError(code, false, job.utt.id);
    this.log("translation_failed", { id: job.utt.id, code });
    job.utt.options?.release();
  }

  private async runReplay(job: ReplayJob): Promise<void> {
    const chunker = new SentenceChunker(this.cfg.ttsMinChunk);
    job.stage = "speech";
    await this.speak(job, [...chunker.push(job.audioText), ...chunker.flush()]);
    job.stage = "done";
  }

  /** One audio.start … audio.end around all sentences; a failure ends the audio and skips the rest. */
  private async speak(job: Job, sentences: string[]): Promise<void> {
    const result = await speakInOrder({
      tts: this.deps.tts, sentences, lang: job.audioLang, signal: job.speechCtl.signal,
      settings: () => ({ voice: this.voice, rate: this.rate }),
      stopped: () => job.cancelled || job.speechStopped || this.done,
      onPcm: pcm => this.sendPcm(job, pcm),
    });
    if (result.outcome === "stopped") return;
    this.endAudio(job);
    if (result.outcome === "failed") {
      this.emitError("tts_failed", false, job.audioId);
      // M8: the vendor's status number when there is one, never the text.
      const status = result.error instanceof TtsError ? result.error.status : undefined;
      this.log("tts_failed", status === undefined ? { id: job.audioId } : { id: job.audioId, status });
    }
  }

  /** audio.start goes out with the first chunk that is ready (spec §4). */
  private sendPcm(job: Job, pcm: Buffer): void {
    if (!job.audioOpen) {
      job.audioOpen = true;
      job.audioBytes = 0;
      job.firstAudioAt ??= this.deps.now();
      if (job.kind === "utt") {
        job.utt.audible = true;
        delete job.utt.lastAudio;
        this.playback.audioStarted(job.utt.id);
      } else this.replays.audioStarted(job.audioId);
      this.emit({ type: "audio.start", id: job.audioId, sampleRate: 24000 });
      // R37: the echo window opens with the audio, so an echo heard before audio.end is caught too.
      this.echo.speaking(job.audioId, job.audioLang, job.audioText, job.kind === "utt" ? job.utt.text : undefined);
    }
    job.audioBytes += pcm.length;
    if (this.done) return;
    try { this.deps.sendAudio(pcm); } catch { this.log("send_failed", { bytes: pcm.length }); }
  }

  /** Sends audio.end if the job's audio is open, and tells the echo guard how long the audio lasts. */
  private endAudio(job: Job): void {
    if (!job.audioOpen) return;
    job.audioOpen = false;
    this.emit({ type: "audio.end", id: job.audioId });
    const span: AudioSpan = { endedAt: this.deps.now(), ms: job.audioBytes / BYTES_PER_MS };
    this.echo.spoke(job.audioId, span.ms);
    this.log("audio", { id: job.audioId, bytes: job.audioBytes, ms: Math.round(span.ms) });
    if (job.kind === "utt") {
      job.utt.lastAudio = span;
      this.playback.audioEnded(job.utt.id, span);
    } else this.replays.audioEnded(job.audioId, span);
  }

  // ---------------------------------------------------------------- phase

  /** Spec §4 Phase; `state` only when phase or who changes. */
  private phase(): void {
    if (this.done || !this.greeted) return;
    const { phase, who } = this.currentPhase();
    const key = `${phase}|${who ?? ""}`;
    if (key !== this.lastPhase) {
      this.lastPhase = key;
      this.emit(who === undefined ? { type: "state", phase } : { type: "state", phase, who });
    }
    // R42: a time cap that has been reached ends the session as soon as it is quiet.
    if (this.capSince !== undefined && (phase === "idle" || phase === "paused")) this.timeUp();
  }

  private currentPhase(): { phase: Phase; who?: Who } {
    if (this.paused) return { phase: "paused" };
    if (this.open !== null) return { phase: "hearing", who: this.open.who };
    const job = this.jobs.jobs.find((j): j is UttJob => j.kind === "utt" && !j.cancelled);
    if (job !== undefined) return { phase: "translating", who: job.who };
    const playing = this.playback.latest();
    const utt = playing === undefined ? undefined : this.utts.get(playing);
    if (utt !== undefined) return { phase: "speaking", who: utt.who };
    return { phase: "idle" };
  }

  // ---------------------------------------------------------------- limits, ending, plumbing

  /**
   * R42: IDLE_S without audio while not paused (R34) ends the session at once. A time cap —
   * SESSION_MAX_S from hello (paused or not), or the daily remainder in unpaused time — does not
   * cut a sentence: the session waits for phase idle or paused, at most CAP_GRACE_MS more.
   */
  private tick(): void {
    const now = this.deps.now();
    if (!this.paused && now - this.lastAudioAt >= this.cfg.idleS * 1000) {
      this.log("limit", { code: "idle" });
      this.timeUp();
      return;
    }
    if (this.capSince === undefined) {
      const cap = this.dailyReached(now) ? "daily" : now - this.startedAt >= this.cfg.sessionMaxS * 1000 ? "session_max" : undefined;
      if (cap !== undefined) {
        this.capSince = now;
        this.log("limit", { code: cap });
      }
    }
    if (this.capSince !== undefined) {
      const { phase } = this.currentPhase();
      if (phase === "idle" || phase === "paused" || now - this.capSince >= CAP_GRACE_MS) { this.timeUp(); return; }
    }
    this.rec.tick(now);
  }

  /**
   * R42: the daily limit ends with `error{limit_reached}` and 4429 (the client stays offline);
   * anything else that is time (session length, idle) ends with 4408 and no error (it reconnects).
   */
  private timeUp(): void {
    if (this.dailyReached(this.deps.now())) this.fatal("limit_reached", 4429, "limit reached");
    else this.finish(4408, "session over");
  }

  private dailyReached(now: number): boolean {
    const left = this.deps.dailyRemainingS;
    return left !== undefined && now - this.createdAt - this.pausedMs() >= left * 1000;
  }

  /** The fatal error goes out first, then the session ends (rule 3). */
  private fatal(code: ErrorCode, closeCode: number, reason: string): void {
    this.emitError(code, true);
    this.finish(closeCode, reason);
  }

  /** Aborts everything, closes the recogniser, clears the timers, then resolves `ended`. Sends nothing. */
  private finish(code: number, reason: string): void {
    if (this.done) return;
    this.done = true;
    for (const step of [
      (): void => { this.cancelJobs(() => true, "end"); },
      (): void => this.jobs.close(),
      (): void => { for (const u of this.utts.all()) u.options?.cancel(); },
      (): void => { this.playback.clear(); this.replays.clear(); },
      (): void => clearInterval(this.interval),
      (): void => { // M-f: a pause still running ends with the session
        if (this.pausedSince === undefined) return;
        this.pausedTotal += this.deps.now() - this.pausedSince;
        this.pausedSince = undefined;
      },
      (): void => { this.sttClosed = this.rec.close(); },
      (): void => this.logAudio(),
      (): void => this.log("end", { code }),
    ]) {
      try { step(); } catch { /* keep ending */ }
    }
    this.resolveEnded({ code, reason });
  }

  /** An unexpected exception: fatal `internal`. Never throws. */
  private internal(err: unknown): void {
    try {
      this.log("internal", { code: err instanceof Error ? err.name : "unknown" });
      this.fatal("internal", 1011, "internal error");
    } catch {
      this.finish(1011, "internal error");
    }
  }

  private guard(fn: () => void): void {
    if (this.done) return;
    try { fn(); } catch (e) { this.internal(e); }
  }

  private track(p: Promise<unknown>): void {
    const t: Promise<void> = p.then(() => undefined, () => undefined).then(() => { this.pending.delete(t); });
    this.pending.add(t);
  }

  private emit(msg: ServerMsg): void {
    if (this.done) return;
    try { this.deps.send(msg); } catch { this.log("send_failed", { code: msg.type }); }
  }

  private emitError(code: ErrorCode, fatal: boolean, id?: string): void {
    this.emit(errorMsg(code, fatal, id));
  }

  /** Logs carry ids, sizes, durations and codes only — never text or audio. */
  private log(event: string, fields: Record<string, string | number | boolean>): void {
    try { this.deps.log(event, { session: this.id, ...fields }); } catch { /* logging never breaks a session */ }
  }
}

/** An utterance's job that has no translation yet. */
const toTranslate = (j: Job | null | undefined): boolean => j?.kind === "utt" && j.stage === "translate";

/** A recogniser failure for the log: its code, and the vendor's HTTP status or close code when known (M8). Never text. */
function sttFields(err: unknown): Record<string, string | number> {
  if (!(err instanceof SttError)) return { code: "stt_error" };
  const fields: Record<string, string | number> = { code: err.code ?? (err.status !== undefined ? `http_${err.status}` : "stt_error") };
  if (err.status !== undefined) fields.status = err.status;
  if (err.closeCode !== undefined) fields.closeCode = err.closeCode;
  return fields;
}
