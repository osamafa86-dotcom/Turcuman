import { describe, expect, test } from "vitest";
import { Segmenter, type SegEvent } from "../src/segment/segmenter.js";
import type { SttToken } from "../src/stt/types.js";

const clock = { t: 0 };
// An explicitly passed `undefined` confidence means "no confidence"; omitting it means 0.95.
const tok = (text: string, language: string | undefined, isFinal = true, ...conf: [confidence?: number]): SttToken =>
  ({ text, language, isFinal, confidence: conf.length > 0 ? conf[0] : 0.95 });
const end = (): SttToken => ({ text: "", isFinal: true, endpoint: true });
const seg = () => {
  clock.t = 0;
  return new Segmenter({ mine: "ar", guest: "tr", flagConfidence: 0.6, maxUtteranceMs: 12000, lookbackMs: 6000, now: () => clock.t });
};

describe("Segmenter", () => {
  test("partial then final, attributed by language", () => {
    const s = seg();
    expect(s.push([tok("مرحبا،", "ar", false)])).toEqual([{ kind: "partial", id: "u1", who: "me", lang: "ar", text: "مرحبا،" }]);
    expect(s.push([tok("مرحبا،", "ar"), tok(" البيت", "ar"), end()]))
      .toEqual([{ kind: "final", id: "u1", who: "me", lang: "ar", text: "مرحبا، البيت", flags: [] }]);
    expect(s.push([tok("Evet", "tr"), end()])[0]).toMatchObject({ id: "u2", who: "guest", lang: "tr" });
  });

  test("flags the single lowest-confidence word under 0.60", () => {
    const ev = seg().push([tok("ممكن", "ar"), tok(" أشوفه", "ar", true, 0.55), tok(" اليوم", "ar"), tok(" بعد", "ar"),
      tok(" الق", "ar", true, 0.31), tok("صر", "ar", true, 0.9), tok("؟", "ar"), end()]);
    expect(ev).toEqual([{ kind: "final", id: "u1", who: "me", lang: "ar",
      text: "ممكن أشوفه اليوم بعد القصر؟", flags: [{ n: 0, start: 21, end: 26 }] }]);
  });

  test("ties flag the first word", () => {
    const ev = seg().push([tok("ممكن", "ar", true, 0.4), tok(" أشوفه", "ar", true, 0.4), end()]);
    expect(ev[0]).toMatchObject({ flags: [{ n: 0, start: 0, end: 4 }] });
  });

  test("no flag for one-letter words or when confidence is missing", () => {
    expect(seg().push([tok("و", "ar", true, 0.1), tok(" نعم", "ar", true, undefined), end()])[0]).toMatchObject({ flags: [] });
  });

  test("a word with one token lacking confidence is not flaggable", () => {
    const ev = seg().push([tok("ممكن", "ar", true, 0.1), tok("ه", "ar", true, undefined), tok(" بيت", "ar", true, 0.5), end()]);
    expect(ev[0]).toMatchObject({ flags: [{ n: 0, start: 6, end: 9 }] });
  });

  test("majority language wins; unknown and third languages follow their neighbour", () => {
    expect(seg().push([tok("أرسل", "ar"), tok(" email", "en"), tok(" اليوم", "ar"), end()])[0]).toMatchObject({ who: "me", lang: "ar" });
    expect(seg().push([tok("Tamam", undefined), end()])[0]).toMatchObject({ who: "me" });
    const s = seg(); s.push([tok("Evet", "tr"), end()]);
    expect(s.push([tok("OK", "de"), end()])[0]).toMatchObject({ who: "guest", lang: "tr" });
  });

  test("a language switch of two final tokens closes the utterance without an endpoint", () => {
    const ev = seg().push([tok("شكرا", "ar"), tok(" Rica", "tr"), tok(" ederim", "tr")]);
    expect(ev.map(e => [e.kind, e.id])).toEqual([["final", "u1"], ["partial", "u2"]]);
    expect(ev[0]).toMatchObject({ text: "شكرا" });
    expect(ev[1]).toMatchObject({ text: "Rica ederim", who: "guest" });
  });

  test("force-cut after 12 s at the last sentence end, nothing lost", () => {
    const s = seg(); const out: SegEvent[] = [];
    for (let i = 0; i < 30; i++) { clock.t = i * 1000; out.push(...s.push([tok(` كلمة${i}${i % 5 === 4 ? "." : ""}`, "ar")])); }
    out.push(...s.flush());
    const finals = out.filter(e => e.kind === "final");
    expect(finals.length).toBeGreaterThanOrEqual(2);
    expect(finals.slice(0, -1).every(f => f.text.endsWith("."))).toBe(true);
    expect(finals.map(f => f.text).join(" ").split(/\s+/).filter(Boolean)).toHaveLength(30);
  });

  test("noise is dropped", () => {
    const s = seg();
    expect(s.push([tok("…", "ar", false)])[0]).toMatchObject({ kind: "partial", id: "u1" });
    expect(s.push([tok("…", "ar"), end()])).toEqual([{ kind: "dropped", id: "u1", reason: "noise" }]);
  });

  test("push-to-talk forces the speaker and the pair's language", () => {
    const s = seg(); s.forceWho("guest");
    expect(s.push([tok("OK", "en"), end()])[0]).toMatchObject({ who: "guest", lang: "tr" });
  });

  test("a language switch inside push-to-talk is ignored", () => {
    const s = seg(); s.forceWho("me");
    const ev = s.push([tok("شكرا", "ar"), tok(" Rica", "tr"), tok(" ederim", "tr")]);
    expect(ev.map(e => e.kind)).toEqual(["partial"]);
    expect(s.push([end()])[0]).toMatchObject({ kind: "final", id: "u1", who: "me", lang: "ar", text: "شكرا Rica ederim" });
  });

  test("flush closes a non-final-only utterance using its non-final text; nothing open gives []", () => {
    const s = seg();
    expect(s.flush()).toEqual([]);
    s.push([tok("Merhaba", "tr", false)]);
    expect(s.flush()).toEqual([{ kind: "final", id: "u1", who: "guest", lang: "tr", text: "Merhaba", flags: [] }]);
    expect(s.flush()).toEqual([]);
  });

  test("an endpoint with nothing open emits nothing", () => {
    expect(seg().push([end()])).toEqual([]);
  });

  test("partial is re-emitted only when the text changed", () => {
    const s = seg();
    expect(s.push([tok("Ev", "tr", false)])).toHaveLength(1);
    expect(s.push([tok("Ev", "tr", false)])).toEqual([]);
  });
});
