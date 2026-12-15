import type { Lang, Who } from "../src/protocol.js";
import { ConversationContext } from "../src/session/context.js";
import { MarkerStream } from "../src/text/markers.js";
import { SentenceChunker } from "../src/text/sentences.js";
import { stripMarkers } from "../src/translate/prompt.js";
import { TranslationError, type AlternativesProvider, type Translator } from "../src/translate/types.js";
import { TtsError, type Tts } from "../src/tts/types.js";
import type { Candidate } from "./args.js";
import {
  errorsCheck, markerKept, markersCheck, pcmPlausible, speechChecks, streamingCheck, words,
  type Check, type ErrorRecord, type PcmVerdict,
} from "./checks.js";
import { isBudgetExceeded, type CostGuard } from "./cost.js";
import type { Row, StageResult } from "./report.js";
import { flaggedWord, type BenchSentence } from "./sentences.js";

export interface TextStageDeps {
  sentences: readonly BenchSentence[];
  candidates: readonly Candidate[];
  ttsModels: readonly string[];
  /** Built once per candidate / speech model. */
  translator(c: Candidate): Translator;
  alternatives(c: Candidate): AlternativesProvider;
  tts(model: string): Tts;
  guard: CostGuard;
  contextExchanges: number;
  ttsMinChunk: number;
  voice?: "calm" | "clear";
  /** Milliseconds; defaults to performance.now. */
  now?: () => number;
  /** One line per finished row, as the run goes. */
  progress?: (line: string) => void;
}

const LANGS: readonly Lang[] = ["ar", "tr", "en"];
const who = (from: Lang): Who => (from === "ar" ? "me" : "guest");
const round = (n: number | undefined): string => (n === undefined ? "–" : String(Math.round(n)));

/** Why a vendor call failed, as a short code with no text in it. */
function errorCode(e: unknown): string {
  if (e instanceof TranslationError) return e.code;
  if (e instanceof TtsError) return e.status !== undefined ? `http ${e.status}` : e.message;
  if (e instanceof Error) return e.message;
  return "unknown";
}

interface Translated { raw: string; clean: string; deltas: number; firstText?: number; fullText?: number }
interface Options { ms: number; options?: string[]; error?: unknown }

/**
 * Stage "text" (12a): every sentence through every candidate's real translator (and alternatives
 * for a flagged word, beside the translation as the session runs it), then the first sentence of
 * the first successful translation through every speech model. Sentences run in order and the
 * candidates are interleaved per sentence, so a cost-cap stop leaves every candidate measured on
 * the same sentences. Context is kept per candidate and language pair, as the session keeps it.
 * Vendor errors are recorded in their rows, never thrown.
 */
export async function runTextStage(d: TextStageDeps): Promise<StageResult> {
  const now = d.now ?? (() => performance.now());
  const voice = d.voice ?? "calm";
  const rows: Row[] = [];
  const errors: ErrorRecord[] = [];
  const streamed = new Map<string, { id: string; sourceWords: number; deltas: number }[]>();
  const kept = new Map<string, { id: string; kept: boolean }[]>();
  const speech: { model: string; lang: Lang; id: string; verdict: PcmVerdict }[] = [];
  const contexts = new Map<string, ConversationContext>();
  const stages = new Map(d.candidates.map(c => [c.label, { translator: d.translator(c), alternatives: d.alternatives(c) }]));
  const voices = new Map(d.ttsModels.map(m => [m, d.tts(m)]));
  const push = <T>(m: Map<string, T[]>, key: string, v: T): void => { m.set(key, [...(m.get(key) ?? []), v]); };

  run: for (const s of d.sentences) {
    const pair = `${s.from}→${s.to}`;
    const word = flaggedWord(s.text);
    let spoken: { label: string; clean: string } | undefined;

    for (const c of d.candidates) {
      if (d.guard.stopped !== undefined) break run;
      const stage = stages.get(c.label)!;
      const key = `${c.label} ${[s.from, s.to].sort().join("-")}`;
      const ctx = contexts.get(key) ?? new ConversationContext(d.contextExchanges);
      contexts.set(key, ctx);
      const context = ctx.for(s.id);
      const signal = new AbortController().signal;

      let options: Promise<Options> | undefined;
      if (word !== undefined) {
        const tAlt = now();
        try {
          options = stage.alternatives.alternatives({ lang: s.from, sentence: stripMarkers(s.text), word, context }, signal)
            .then(o => ({ ms: now() - tAlt, options: o }), (e: unknown) => ({ ms: now() - tAlt, error: e }));
        } catch (e) {
          options = Promise.resolve({ ms: now() - tAlt, error: e });
        }
      }

      const t: Translated = { raw: "", clean: "", deltas: 0 };
      const markers = new MarkerStream();
      const t0 = now();
      let thrown: unknown;
      try {
        for await (const delta of stage.translator.translate({ from: s.from, to: s.to, source: s.text, context }, signal)) {
          if (delta === "") continue;
          t.deltas++;
          t.raw += delta;
          if (markers.push(delta) !== "") t.firstText ??= now() - t0;
        }
        t.fullText = now() - t0;
        t.clean = markers.finish().text;
      } catch (e) {
        thrown = e;
      }
      const o = options === undefined ? undefined : await options;
      // Refused by the cost guard: nothing was sent, so there is nothing to report.
      if (thrown !== undefined && isBudgetExceeded(thrown)) break run;
      // As in the session, an empty translation is a failure.
      const failure = thrown !== undefined
        ? { code: errorCode(thrown), typed: thrown instanceof TranslationError }
        : t.clean.trim() === "" ? { code: "empty translation", typed: true } : undefined;

      const note: string[] = [];
      if (failure === undefined) {
        note.push(`${t.deltas} deltas`);
        push(streamed, c.label, { id: s.id, sourceWords: words(s.text), deltas: t.deltas });
        ctx.add(s.id, ctx.epoch, { who: who(s.from), source: stripMarkers(s.text), target: t.clean });
        spoken ??= { label: c.label, clean: t.clean };
      } else {
        note.push(`translation: ${failure.code}`);
        errors.push({ id: `${c.label} ${s.id}`, stage: "translation", ...failure });
      }
      if (word !== undefined) {
        const m = failure === undefined ? markerKept(t.raw, s.expect, s.to) : { kept: false, reason: "not translated" };
        push(kept, c.label, { id: s.id, kept: m.kept });
        note.push(m.kept ? `kept «${m.marked ?? ""}»` : `markers: ${m.reason ?? "not kept"}`);
      }
      if (o !== undefined) {
        if (o.error === undefined) note.push(`options: ${(o.options ?? []).join(" / ")}`);
        else if (isBudgetExceeded(o.error)) note.push("options: not sent (cost cap)");
        else {
          note.push(`options: ${errorCode(o.error)}`);
          errors.push({ id: `${c.label} ${s.id}`, stage: "options", code: errorCode(o.error), typed: o.error instanceof Error });
        }
      }

      const ms: Row["ms"] = {};
      if (failure === undefined) {
        if (t.firstText !== undefined) ms.firstText = t.firstText;
        if (t.fullText !== undefined) ms.fullText = t.fullText;
      }
      if (o !== undefined && o.error === undefined) ms.options = o.ms;
      rows.push({ candidate: c.label, id: s.id, pair, ms, source: s.text, output: t.raw, note: note.join("; ") });
      d.progress?.(`${s.id} ${c.label}: first text ${round(ms.firstText)} ms, full ${round(ms.fullText)} ms${failure === undefined ? "" : ` (${note[0]})`}`);
    }

    if (spoken === undefined) {
      d.progress?.(`${s.id}: no translation to speak`);
      continue;
    }
    const chunker = new SentenceChunker(d.ttsMinChunk);
    const first = [...chunker.push(spoken.clean), ...chunker.flush()][0] ?? spoken.clean;
    for (const model of d.ttsModels) {
      if (d.guard.stopped !== undefined) break run;
      const chunks: Buffer[] = [];
      let firstAudio: number | undefined;
      let error: unknown;
      const t0 = now();
      try {
        for await (const chunk of voices.get(model)!.synthesize({ text: first, lang: s.to, voice, rate: 1 }, new AbortController().signal)) {
          firstAudio ??= now() - t0;
          chunks.push(chunk);
        }
      } catch (e) {
        error = e;
      }
      if (error !== undefined && isBudgetExceeded(error)) break run;
      const pcm = Buffer.concat(chunks);
      const note = [`from ${spoken.label}`];
      const ms: Row["ms"] = {};
      if (error === undefined) {
        const verdict = pcmPlausible(pcm, first);
        speech.push({ model, lang: s.to, id: s.id, verdict });
        if (firstAudio !== undefined) ms.firstAudio = firstAudio;
        note.push(`${verdict.seconds.toFixed(2)} s audio`, verdict.ok ? "plausible" : `implausible: ${verdict.reason ?? ""}`);
      } else {
        const code = errorCode(error);
        note.push(`speech: ${code}`);
        errors.push({ id: `${model} ${s.id}`, stage: "speech", code, typed: error instanceof TtsError });
      }
      rows.push({ candidate: model, id: s.id, pair, ms, source: s.text, output: first, note: note.join("; ") });
      d.progress?.(`${s.id} ${model}: first audio ${round(ms.firstAudio)} ms${error === undefined ? "" : ` (${note[1]})`}`);
    }
  }

  const checks: Check[] = [];
  for (const c of d.candidates) {
    checks.push(streamingCheck(c.label, streamed.get(c.label) ?? []));
    checks.push(markersCheck(c.label, kept.get(c.label) ?? []));
  }
  checks.push(...speechChecks(d.ttsModels, LANGS, speech));
  checks.push(errorsCheck(errors));
  return { rows, checks };
}
