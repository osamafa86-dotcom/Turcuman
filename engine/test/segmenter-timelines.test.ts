import { readFileSync, readdirSync } from "node:fs";
import { expect, test } from "vitest";
import { Segmenter, type SegEvent } from "../src/segment/segmenter.js";
import { parseCommit, textTokens } from "../src/stt/elevenlabs.js";
import { normalizeForCompare } from "../src/text/normalize.js";

// Recordings of the live recogniser with synthetic sentences: docs/reports/2026-12-22-early-sentences-and-withdrawals.md
interface Message { t: number; type: string; text?: string; [key: string]: unknown }
interface Timeline { name: string; group: string; messages: Message[] }
type Final = Extract<SegEvent, { kind: "final" }> & { t: number };

const dir = new URL("./fixtures/stt-timelines/", import.meta.url);
const timelines = readdirSync(dir).filter(f => f.endsWith(".json")).sort()
  .map(f => JSON.parse(readFileSync(new URL(f, dir), "utf8")) as Timeline);

const COMMIT = "committed_transcript_with_timestamps";
const EARLY = { afterWords: 2, stableMs: 900 };

function replay(messages: Message[], early?: typeof EARLY): Final[] {
  let t = 0;
  const s = new Segmenter({ mine: "ar", guest: "tr", flagConfidence: 0.6, maxUtteranceMs: 12000, lookbackMs: 6000, now: () => t, ...(early ? { early } : {}) });
  const out: Final[] = [];
  for (const m of messages) {
    t = m.t;
    const tokens = m.type === "partial_transcript" ? textTokens(m.text, false, ["ar", "tr"])
      : m.type === COMMIT ? parseCommit(m, ["ar", "tr"]).tokens : null;
    if (tokens) for (const e of s.push(tokens)) if (e.kind === "final") out.push({ ...e, t });
  }
  return out;
}

const commits = (tl: Timeline): Message[] => tl.messages.filter(m => m.type === COMMIT);
const keys = (texts: (string | undefined)[]): string[] => texts.flatMap(x => normalizeForCompare(x ?? "", "tr"));
const median = (xs: number[]): number => {
  const s = [...xs].sort((a, b) => a - b), mid = s.length >> 1;
  return s.length % 2 === 1 ? s[mid]! : (s[mid - 1]! + s[mid]!) / 2;
};

function editDistance(a: string[], b: string[]): number {
  let row = b.map((_, j) => j + 1);
  row.unshift(0);
  for (const [i, x] of a.entries()) {
    const next = [i + 1];
    for (const [j, y] of b.entries()) next.push(Math.min(row[j]! + (x === y ? 0 : 1), row[j + 1]! + 1, next[j]! + 1));
    row = next;
  }
  return row[b.length]!;
}

test("there are 32 timelines", () => { expect(timelines).toHaveLength(32); });

test("every recorded commit comes out whole: nothing twice, at most the measured differences", () => {
  const distances = timelines.map(tl => ({
    name: tl.name,
    distance: editDistance(keys(replay(tl.messages, EARLY).map(f => f.text)), keys(commits(tl).map(m => m.text))),
  }));
  expect(distances.filter(d => d.distance > 2)).toEqual([]);
  expect(distances.filter(d => d.distance === 0).length).toBeGreaterThanOrEqual(24);
});

test("sentences come out long before the commit", () => {
  const runs = timelines.map(tl => ({ tl, finals: replay(tl.messages, EARLY) }));
  const long = runs.filter(r => r.tl.group === "P1" || r.tl.group === "P2");
  expect(long).toHaveLength(16);
  const afterStart = long.map(({ tl, finals }) => finals[0]!.t - tl.messages.find(m => m.type === "partial_transcript")!.t);
  // against the commit that would have carried that first final
  const beforeCommit = long.map(({ tl, finals }) => commits(tl).find(m => m.t >= finals[0]!.t)!.t - finals[0]!.t);
  expect(median(afterStart)).toBeLessThanOrEqual(4000);
  expect(median(beforeCommit)).toBeGreaterThanOrEqual(5000);
  expect(runs.flatMap(r => r.finals).filter(f => f.early === true).length).toBeGreaterThanOrEqual(100);
});

test("with `early` absent every file gives exactly what the commit gives", () => {
  for (const tl of timelines) expect(replay(tl.messages), tl.name).toEqual(replay(commits(tl)));
});
