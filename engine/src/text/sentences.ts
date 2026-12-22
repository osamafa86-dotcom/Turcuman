const MARKS = ".?!؟…";
const isDigit = (c: string | undefined): boolean => c !== undefined && /\p{N}/u.test(c);
const isSpace = (c: string | undefined): boolean => c !== undefined && /\s/u.test(c);

/**
 * How the sentence ends at `b[i]`: "end" (a mark followed by whitespace, or a line break), "wait"
 * (a mark at the end of the text after a digit: maybe a decimal point), or "no". A mark between
 * digits is not an end.
 */
function endAt(b: string, i: number): "end" | "wait" | "no" {
  const c = b[i]!;
  if (c === "\n") return "end";
  if (!MARKS.includes(c)) return "no";
  const next = b[i + 1];
  if (next === undefined) return isDigit(b[i - 1]) ? "wait" : "end";
  return isSpace(next) ? "end" : "no";
}

/** Each sentence of `text` as `[start, end)` in UTF-16 units, without the whitespace between sentences. A sentence ends at `. ? ! ؟ …` followed by whitespace or the end of the text. */
export function sentenceSpans(text: string): { start: number; end: number }[] {
  const spans: { start: number; end: number }[] = [];
  let start = -1;
  for (let i = 0; i < text.length; i++) {
    if (start < 0) {
      if (isSpace(text[i])) continue;
      start = i;
    }
    if (endAt(text, i) !== "no") {
      spans.push({ start, end: i + 1 });
      start = -1;
    }
  }
  if (start >= 0) {
    let end = text.length;
    while (isSpace(text[end - 1])) end--;
    spans.push({ start, end });
  }
  return spans;
}

/** Cuts streamed text into sentences for speech; pieces under minChars join the next one. */
export class SentenceChunker {
  private buf = "";
  private short = "";

  constructor(private readonly minChars = 12) {}

  push(delta: string): string[] {
    this.buf += delta;
    const out: string[] = [];
    for (;;) {
      const end = this.findEnd();
      if (end < 0) break;
      const piece = this.buf.slice(0, end + 1).trim();
      this.buf = this.buf.slice(end + 1);
      if (piece === "") continue;
      const joined = this.short ? `${this.short} ${piece}` : piece;
      if (joined.length < this.minChars) this.short = joined;
      else { out.push(joined); this.short = ""; }
    }
    return out;
  }

  flush(): string[] {
    const rest = [this.short, this.buf.trim()].filter(s => s !== "").join(" ");
    this.buf = "";
    this.short = "";
    return rest === "" ? [] : [rest];
  }

  /** Index of the next sentence-ending character in the buffer, or -1. */
  private findEnd(): number {
    const b = this.buf;
    for (let i = 0; i < b.length; i++) {
      const e = endAt(b, i);
      if (e === "wait") return -1;
      if (e === "end") return i;
    }
    return -1;
  }
}
