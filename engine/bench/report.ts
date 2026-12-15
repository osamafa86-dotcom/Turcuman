import type { Check } from "./checks.js";
import type { CostGuard } from "./cost.js";

export type Metric = "firstText" | "fullText" | "options" | "firstAudio";
export const METRICS: readonly Metric[] = ["firstText", "fullText", "options", "firstAudio"];
export type Labels = Record<Metric, string>;

/** Column names of the text stage (12a). */
export const TEXT_LABELS: Labels = {
  firstText: "send→first text ms",
  fullText: "send→full translation ms",
  options: "send→options ms",
  firstAudio: "text→first audio ms",
};

/** Column names of the full stage (12b): times from the end of speech as the session's timing reports it. */
export const FULL_LABELS: Labels = {
  firstText: "endpoint→first text ms",
  fullText: "endpoint→translated ms",
  options: "endpoint→options ms",
  firstAudio: "endpoint→first audio ms",
};

/** One measured unit: a sentence (or an utterance) under one candidate. */
export interface Row {
  candidate: string;
  id: string;
  /** e.g. "ar→tr". */
  pair: string;
  ms: Partial<Record<Metric, number>>;
  /** What was sent: the source sentence, or the heard text. */
  source: string;
  /** What came back: the raw translation (markers as the model wrote them), or the text spoken. */
  output: string;
  note?: string;
}

export function median(xs: readonly number[]): number | undefined {
  if (xs.length === 0) return undefined;
  const s = [...xs].sort((a, b) => a - b);
  const mid = Math.floor(s.length / 2);
  return s.length % 2 === 1 ? s[mid]! : (s[mid - 1]! + s[mid]!) / 2;
}

/** 90th percentile by nearest rank: the smallest value with at least 90% of values at or below it. */
export function p90(xs: readonly number[]): number | undefined {
  if (xs.length === 0) return undefined;
  const s = [...xs].sort((a, b) => a - b);
  return s[Math.max(0, Math.ceil(0.9 * s.length) - 1)]!;
}

const cell = (s: string): string => s.replace(/\r?\n/gu, " ").replace(/\|/gu, "\\|").trim();
const msCell = (n: number | undefined): string => (n === undefined ? "–" : String(Math.round(n)));
const table = (head: string[], body: string[][]): string =>
  [`| ${head.join(" | ")} |`, `|${head.map(() => "---").join("|")}|`, ...body.map(r => `| ${r.join(" | ")} |`)].join("\n");

/** The per-sentence rows as a markdown table. */
export function rowsTable(rows: readonly Row[], labels: Labels): string {
  const head = ["candidate", "id", "pair", ...METRICS.map(m => labels[m]), "source", "translation", "note"];
  return table(head, rows.map(r => [
    cell(r.candidate), cell(r.id), cell(r.pair), ...METRICS.map(m => msCell(r.ms[m])), cell(r.source), cell(r.output), cell(r.note ?? ""),
  ]));
}

/** Rows grouped by candidate, in the order candidates first appear. */
function byCandidate(rows: readonly Row[]): Map<string, Row[]> {
  const out = new Map<string, Row[]>();
  for (const r of rows) out.set(r.candidate, [...(out.get(r.candidate) ?? []), r]);
  return out;
}

/** Median and p90 of every metric that has values, per candidate (n: values / rows). */
export function summaryTable(rows: readonly Row[], labels: Labels): string {
  const groups = byCandidate(rows);
  const used = METRICS.filter(m => rows.some(r => r.ms[m] !== undefined));
  const head = ["candidate", "rows", ...used.flatMap(m => [`${labels[m]} median`, "p90", "n"])];
  const body = [...groups].map(([cand, rs]) => [
    cell(cand),
    String(rs.length),
    ...used.flatMap(m => {
      const xs = rs.flatMap(r => (r.ms[m] === undefined ? [] : [r.ms[m]]));
      return [msCell(median(xs)), msCell(p90(xs)), String(xs.length)];
    }),
  ]);
  return table(head, body);
}

export function checkLines(checks: readonly Check[]): string[] {
  return checks.map(c => `${c.status} ${c.name}: ${c.detail}`);
}

export function costLines(guard: CostGuard): string[] {
  const lines = [`cost estimate: $${guard.spentUsd.toFixed(4)} of the $${guard.maxUsd.toFixed(2)} cap (prices checked ${guard.prices.checked})`];
  for (const [label, s] of guard.spend) {
    const parts = [`${s.requests} requests`];
    if (s.inTokens > 0 || s.outTokens > 0) parts.push(`${s.inTokens} in / ${s.outTokens} out tokens`);
    if (s.chars > 0) parts.push(`${s.chars} characters`);
    if (s.audioS > 0) parts.push(`${s.audioS.toFixed(1)} s of audio`);
    lines.push(`  ${label}: ${parts.join(", ")}, $${s.usd.toFixed(4)}`);
  }
  for (const w of guard.warnings) lines.push(`warning: ${w}`);
  if (guard.stopped !== undefined) lines.push(`stopped: ${guard.stopped}`);
  return lines;
}

export interface StageResult { rows: Row[]; checks: Check[] }

/** Exit code: 2 when the cost cap stopped the run (it is incomplete), else 1 on any FAIL, else 0. */
export function exitCode(result: StageResult, guard: CostGuard): number {
  if (guard.stopped !== undefined) return 2;
  return result.checks.some(c => c.status === "FAIL") ? 1 : 0;
}

/** The whole report as markdown: rows, summary, contract lines, cost. Printed and, with --out, written. */
export function renderReport(o: { title: string; settings: string[]; result: StageResult; labels: Labels; guard: CostGuard }): string {
  return [
    `# ${o.title}`,
    "",
    ...o.settings.map(s => `- ${s}`),
    "",
    "## Rows",
    "",
    o.result.rows.length > 0 ? rowsTable(o.result.rows, o.labels) : "(no rows)",
    "",
    "## Median and p90",
    "",
    o.result.rows.length > 0 ? summaryTable(o.result.rows, o.labels) : "(no rows)",
    "",
    "## Contract",
    "",
    "```",
    ...(o.result.checks.length > 0 ? checkLines(o.result.checks) : ["(no checks ran)"]),
    "```",
    "",
    "## Cost",
    "",
    "```",
    ...costLines(o.guard),
    "```",
    "",
  ].join("\n");
}
