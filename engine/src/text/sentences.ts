const MARKS = ".?!؟…";
const isDigit = (c: string | undefined): boolean => c !== undefined && /\p{N}/u.test(c);
const isSpace = (c: string | undefined): boolean => c !== undefined && /\s/u.test(c);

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
      const c = b[i]!;
      if (c === "\n") return i;
      if (!MARKS.includes(c)) continue;
      const next = b[i + 1];
      if (next === undefined) {
        if (isDigit(b[i - 1])) return -1; // maybe a decimal point; wait for more text
        return i;
      }
      if (isSpace(next)) return i;
    }
    return -1;
  }
}
