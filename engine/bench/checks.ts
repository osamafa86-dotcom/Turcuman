import type { Lang } from "../src/protocol.js";
import type { SttToken } from "../src/stt/types.js";
import { MarkerStream } from "../src/text/markers.js";
import { normalizeForCompare } from "../src/text/normalize.js";

/** One contract assertion. `skip` (nothing to judge, e.g. after --limit) does not fail the run. */
export interface Check { status: "ok" | "FAIL" | "skip"; name: string; detail: string }

export const ok = (name: string, detail: string): Check => ({ status: "ok", name, detail });
export const fail = (name: string, detail: string): Check => ({ status: "FAIL", name, detail });
export const skip = (name: string, detail: string): Check => ({ status: "skip", name, detail });

export const words = (text: string): number => text.replace(/[⟦⟧]/gu, "").trim().split(/\s+/u).filter(w => w !== "").length;

// ---------------------------------------------------------------------------------------------
// Claude
// ---------------------------------------------------------------------------------------------

/** A source of at least this many words should stream its translation in more than one delta. */
export const LONG_SENTENCE_WORDS = 12;

/** Streaming: at least half of the long sentences' translations (and at least one) arrived in more than one text delta. */
export function streamingCheck(label: string, results: readonly { id: string; sourceWords: number; deltas: number }[]): Check {
  const name = `${label} streams`;
  const long = results.filter(r => r.sourceWords >= LONG_SENTENCE_WORDS);
  if (long.length === 0) return skip(name, `no translated sentence of ${LONG_SENTENCE_WORDS}+ words`);
  const streamed = long.filter(r => r.deltas > 1).length;
  const detail = `${streamed} of ${long.length} long sentences arrived in more than one text delta`;
  return streamed >= 1 && streamed * 2 >= long.length ? ok(name, detail) : fail(name, detail);
}

export interface MarkerResult { kept: boolean; marked?: string; reason?: string }

/**
 * Was the flagged word's marker pair kept around its counterpart? The raw translation must carry
 * exactly one balanced ⟦…⟧ pair (as MarkerStream reads it), and its text, normalised, must contain
 * one of the expected stems (normalised the same way), when the sentence lists any.
 */
export function markerKept(rawTranslation: string, expect: readonly string[] | undefined, lang: Lang): MarkerResult {
  const ms = new MarkerStream();
  ms.push(rawTranslation);
  const { text, flags } = ms.finish();
  const [flag] = flags;
  if (flags.length === 0 || flag === undefined) {
    return { kept: false, reason: /[⟦⟧]/u.test(rawTranslation) ? "markers unbalanced or empty" : "no markers" };
  }
  const marked = text.slice(flag.start, flag.end);
  if (flags.length > 1) return { kept: false, marked, reason: `${flags.length} marked spans` };
  const key = (s: string): string => normalizeForCompare(s, lang).join(" ");
  if (expect !== undefined && expect.length > 0 && !expect.some(e => key(e) !== "" && key(marked).includes(key(e)))) {
    return { kept: false, marked, reason: `marked «${marked}», expected one of ${expect.join(" / ")}` };
  }
  return { kept: true, marked };
}

/** Markers: kept in at least 9 of 10 flagged sentences (90%, rounded up, of those translated). */
export function markersCheck(label: string, results: readonly { id: string; kept: boolean }[]): Check {
  const name = `${label} markers`;
  if (results.length === 0) return skip(name, "no flagged sentence was translated");
  const kept = results.filter(r => r.kept).length;
  const need = Math.ceil(0.9 * results.length);
  const missed = results.filter(r => !r.kept).map(r => r.id);
  const detail = `kept in ${kept} of ${results.length} flagged sentences (need ${need})${missed.length > 0 ? `; missed ${missed.join(", ")}` : ""}`;
  return kept >= need ? ok(name, detail) : fail(name, detail);
}

// ---------------------------------------------------------------------------------------------
// ElevenLabs
// ---------------------------------------------------------------------------------------------

export const PCM_BYTES_PER_SECOND = 48000; // 24 kHz s16le mono
/** Spoken words per second assumed for the duration estimate. */
export const WORDS_PER_SECOND = 2.5;

export interface PcmVerdict { ok: boolean; seconds: number; expectedSeconds: number; reason?: string }

/**
 * Is this plausibly 24 kHz s16le mono speech for `text`? Byte length even and above zero, not all
 * silence, and the duration (bytes ÷ 48000) within 0.3–3× of words ÷ 2.5 seconds.
 */
export function pcmPlausible(pcm: Buffer, text: string): PcmVerdict {
  const seconds = pcm.length / PCM_BYTES_PER_SECOND;
  const expectedSeconds = Math.max(1, words(text)) / WORDS_PER_SECOND;
  const v = (reason?: string): PcmVerdict => (reason === undefined ? { ok: true, seconds, expectedSeconds } : { ok: false, seconds, expectedSeconds, reason });
  if (pcm.length === 0) return v("no audio");
  if (pcm.length % 2 !== 0) return v(`odd byte length ${pcm.length}`);
  let loud = false;
  for (let i = 0; i + 1 < pcm.length && !loud; i += 2) loud = Math.abs(pcm.readInt16LE(i)) > 64;
  if (!loud) return v("only silence");
  const ratio = seconds / expectedSeconds;
  if (ratio < 0.3 || ratio > 3) return v(`${seconds.toFixed(2)} s of audio for an estimate of ${expectedSeconds.toFixed(2)} s`);
  return v();
}

/** One check per speech model and language: every clip plausible; a language with no clip is skipped. */
export function speechChecks(
  models: readonly string[],
  langs: readonly Lang[],
  results: readonly { model: string; lang: Lang; id: string; verdict: PcmVerdict }[],
): Check[] {
  const checks: Check[] = [];
  for (const model of models) {
    for (const lang of langs) {
      const name = `${model} ${lang} pcm`;
      const mine = results.filter(r => r.model === model && r.lang === lang);
      if (mine.length === 0) { checks.push(skip(name, "no clip synthesised")); continue; }
      const bad = mine.filter(r => !r.verdict.ok);
      const total = mine.reduce((s, r) => s + r.verdict.seconds, 0);
      if (bad.length > 0) {
        checks.push(fail(name, bad.map(r => `${r.id}: ${r.verdict.reason ?? "implausible"}`).join("; ")));
      } else {
        checks.push(ok(name, `${mine.length} clips plausibly 24 kHz s16le mono (${total.toFixed(1)} s)`));
      }
    }
  }
  return checks;
}

// ---------------------------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------------------------

export interface ErrorRecord { id: string; stage: "translation" | "options" | "speech" | "recogniser"; code: string; typed: boolean }

/** A refusal or error is reported in its row, not thrown, and in the adapter's documented error type. */
export function errorsCheck(errors: readonly ErrorRecord[]): Check {
  const name = "errors reported";
  const untyped = errors.filter(e => !e.typed);
  if (untyped.length > 0) {
    return fail(name, `not the adapter's error type: ${untyped.map(e => `${e.id} ${e.stage} ${e.code}`).join("; ")}`);
  }
  if (errors.length === 0) return ok(name, "no vendor error in this run");
  const counts = new Map<string, number>();
  for (const e of errors) counts.set(`${e.stage} ${e.code}`, (counts.get(`${e.stage} ${e.code}`) ?? 0) + 1);
  return ok(name, `${[...counts].map(([k, n]) => `${n}× ${k}`).join(", ")}; each reported in its row, none thrown`);
}

// ---------------------------------------------------------------------------------------------
// Soniox (12b): the plan's Step 1 assertions, as functions over what one contract run collected.
// ---------------------------------------------------------------------------------------------

const spoken = (tokens: readonly SttToken[]): SttToken[] => tokens.filter(t => t.isFinal && !t.endpoint && t.text.trim() !== "");

/** The stream accepted the Task 9 config: it opened and raised no error. */
export function sonioxAcceptsConfig(clip: string, run: { openError?: Error; streamError?: Error }): Check {
  const name = `soniox ${clip} accepts config`;
  if (run.openError !== undefined) return fail(name, `open failed: ${run.openError.message}`);
  if (run.streamError !== undefined) return fail(name, `stream error: ${run.streamError.message}`);
  return ok(name, "opened, no error");
}

/** Every final word token carries `language`, and at least 90% of them carry `lang`. */
export function sonioxLanguages(clip: string, tokens: readonly SttToken[], lang: Lang): Check {
  const name = `soniox ${clip} language`;
  const ws = spoken(tokens);
  if (ws.length === 0) return fail(name, "no final word token");
  const missing = ws.filter(t => t.language === undefined).length;
  if (missing > 0) return fail(name, `${missing} of ${ws.length} final tokens carry no language`);
  const same = ws.filter(t => t.language === lang).length;
  const detail = `${same} of ${ws.length} final tokens carry ${lang}`;
  return same >= 0.9 * ws.length ? ok(name, detail) : fail(name, detail);
}

/** Every final word token carries a numeric `confidence` between 0 and 1. */
export function sonioxConfidence(clip: string, tokens: readonly SttToken[]): Check {
  const name = `soniox ${clip} confidence`;
  const ws = spoken(tokens);
  if (ws.length === 0) return fail(name, "no final word token");
  const bad = ws.filter(t => t.confidence === undefined || !(t.confidence >= 0 && t.confidence <= 1)).length;
  return bad === 0 ? ok(name, `all ${ws.length} final tokens carry a confidence in 0–1`) : fail(name, `${bad} of ${ws.length} final tokens carry no confidence in 0–1`);
}

/** `{"type":"finalize"}` produced an endpoint token (the adapter maps `<fin>` / `<end>` to `endpoint: true`). */
export function sonioxFinalizeEndpoint(clip: string, afterFinalize: readonly SttToken[]): Check {
  const name = `soniox ${clip} finalize`;
  return afterFinalize.some(t => t.endpoint === true)
    ? ok(name, "an endpoint token followed finalize")
    : fail(name, "no endpoint token after finalize");
}

/**
 * The configured model is the newest real-time model in `listed` (ids as on Soniox's models page,
 * e.g. stt-rt-v5), compared by their version number. An empty list is a skip: someone checks by hand.
 */
export function sonioxNewestModel(configured: string, listed: readonly string[]): Check {
  const name = "soniox model";
  const rt = listed.filter(id => /^stt-rt-/.test(id));
  if (rt.length === 0) return skip(name, `check by hand that ${configured} is the newest real-time model on Soniox's models page`);
  const version = (id: string): number => Number(/-v(\d+(?:\.\d+)?)/.exec(id)?.[1] ?? "-1");
  const newest = [...rt].sort((a, b) => version(b) - version(a))[0]!;
  return version(configured) >= version(newest)
    ? ok(name, `${configured} is the newest real-time model listed`)
    : fail(name, `${configured} is older than ${newest}`);
}
