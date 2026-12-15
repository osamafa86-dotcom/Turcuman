import type { Flag } from "../protocol.js";

const OPEN = "⟦";
const CLOSE = "⟧";

/** Inserts marker characters around [start, end) of text. */
export function wrapFlag(text: string, flag: Flag): string {
  if (!(flag.start >= 0 && flag.start < flag.end && flag.end <= text.length)) {
    throw new RangeError(`invalid flag range ${flag.start}-${flag.end} for text of length ${text.length}`);
  }
  return text.slice(0, flag.start) + OPEN + text.slice(flag.start, flag.end) + CLOSE + text.slice(flag.end);
}

/** Removes marker characters from streamed text and records the flagged ranges. */
export class MarkerStream {
  private text = "";
  private open = -1;
  private valid = true;
  private flags: Flag[] = [];

  push(delta: string): string {
    let out = "";
    for (const ch of delta) {
      if (ch === OPEN) {
        if (this.open !== -1) this.valid = false;
        else this.open = this.text.length + out.length;
      } else if (ch === CLOSE) {
        const pos = this.text.length + out.length;
        if (this.open === -1 || this.open === pos) this.valid = false;
        else this.flags.push({ n: this.flags.length, start: this.open, end: pos });
        this.open = -1;
      } else {
        out += ch;
      }
    }
    this.text += out;
    return out;
  }

  finish(): { text: string; flags: Flag[] } {
    const ok = this.valid && this.open === -1;
    return { text: this.text, flags: ok ? this.flags.map(f => ({ ...f })) : [] };
  }
}
