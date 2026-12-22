import { describe, expect, test } from "vitest";
import { compare, sentHead, wordsOf } from "../src/segment/early.js";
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
    const words = (a: number, b: number) => Array.from({ length: b - a + 1 }, (_, k) => `كلمة${a + k}${(a + k) % 5 === 4 ? "." : ""}`).join(" ");
    expect(finals[0]).toMatchObject({ text: words(0, 9) });
    expect(finals[1]).toMatchObject({ text: words(10, 19) });
    expect(finals.map(f => f.text).join(" ").split(/\s+/).filter(Boolean)).toHaveLength(30);
  });

  test("noise is dropped", () => {
    const s = seg();
    expect(s.push([tok("…", "ar", false)])[0]).toMatchObject({ kind: "partial", id: "u1" });
    expect(s.push([tok("…", "ar"), end()])).toEqual([{ kind: "dropped", id: "u1", reason: "noise" }]);
  });

  test("a number alone keeps the previous speaker", () => {
    const number = (s: Segmenter, language: string) => s.push([tok("250.", language), end()]);
    const a = seg(); a.push([tok("قديش", "ar"), tok(" الإيجار؟", "ar"), end()]);
    // the recogniser's language tag on a number does not decide
    expect(number(a, "tr")).toEqual([{ kind: "final", id: "u2", who: "me", lang: "ar", text: "250.", flags: [] }]);
    expect(number(a, "tr")[0]).toMatchObject({ who: "me", lang: "ar" }); // a number after a number: the same rule
    const b = seg(); b.push([tok("Kira", "tr"), tok(" ne", "tr"), tok(" kadar?", "tr"), end()]);
    expect(number(b, "ar")).toEqual([{ kind: "final", id: "u2", who: "guest", lang: "tr", text: "250.", flags: [] }]);
    expect(number(b, "ar")[0]).toMatchObject({ who: "guest", lang: "tr" });
    expect(number(seg(), "tr")).toEqual([{ kind: "final", id: "u1", who: "me", lang: "ar", text: "250.", flags: [] }]);
  });

  test("punctuation alone is still noise", () => {
    expect(seg().push([tok("…", "ar"), end()])).toEqual([{ kind: "dropped", id: "u1", reason: "noise" }]);
  });

  test("push-to-talk gives a number to the pressed side", () => {
    const s = seg(); s.forceWho("guest");
    expect(s.push([tok("250.", "ar"), end()])[0]).toMatchObject({ kind: "final", who: "guest", lang: "tr", text: "250." });
    s.forceWho("me"); // the guest spoke last: the automatic rule would say `guest`
    expect(s.push([tok("300.", "tr"), end()])[0]).toMatchObject({ who: "me", lang: "ar" });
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

  test("flush closes with the finals only and decides the language over them", () => {
    const s = seg();
    s.push([tok("Merhaba", "tr"), tok(" nasıl", "tr", false)]);
    expect(s.flush()).toEqual([{ kind: "final", id: "u1", who: "guest", lang: "tr", text: "Merhaba", flags: [] }]);
    const r = s.push([tok(" nasılsın", "tr"), end()]);
    expect(r).toMatchObject([{ kind: "final", id: "u2", text: "nasılsın" }]);
    const t = seg();
    t.push([tok("شكرا", "ar"), tok(" Rica ederim efendim", "tr", false)]);
    expect(t.flush()[0]).toMatchObject({ who: "me", lang: "ar", text: "شكرا" });
  });

  test("a foreign name does not split the utterance", () => {
    const s = seg(); s.push([tok("Evet", "tr"), end()]);
    const a = s.push([tok("Ben", "tr"), tok(" محم", "ar"), tok("د", "ar"), tok(" ile", "tr"), tok(" konuştum", "tr"), end()]);
    expect(a).toMatchObject([{ kind: "final", text: "Ben محمد ile konuştum", who: "guest" }]);
    const b = seg().push([tok("أنا", "ar"), tok(" Ah", "tr"), tok("met", "tr"), tok(" شفت", "ar"), tok(" اليوم", "ar"), end()]);
    expect(b).toMatchObject([{ kind: "final", text: "أنا Ahmet شفت اليوم", who: "me" }]);
  });

  test("a two-word switch across two pushes", () => {
    const s = seg();
    expect(s.push([tok("شكرا", "ar"), tok(" Rica", "tr")]).map(e => e.kind)).toEqual(["partial"]);
    const ev = s.push([tok(" ederim", "tr")]);
    expect(ev.map(e => [e.kind, e.id])).toEqual([["final", "u1"], ["partial", "u2"]]);
  });

  test("endpoint closes with finals, else with this message's non-finals, else drops; no stale tail", () => {
    const a = seg();
    expect(a.push([tok("Merhaba", "tr", false), end()])).toMatchObject([{ kind: "final", id: "u1", text: "Merhaba" }]);
    const b = seg();
    b.push([tok("Merhaba", "tr", false)]);
    expect(b.push([end()])).toEqual([{ kind: "dropped", id: "u1", reason: "noise" }]);
    const c = seg();
    c.push([tok("Merhaba", "tr", false)]);
    expect(c.push([tok("Merhaba", "tr")])).toEqual([]); // the same text, now final: no new partial
    expect(c.push([end()])).toMatchObject([{ kind: "final", id: "u1", text: "Merhaba" }]);
  });

  test("R39: a withdrawn hypothesis (no finals, then an empty list) closes the utterance as noise", () => {
    const s = seg();
    expect(s.push([tok("hmm", "tr", false)])).toEqual([{ kind: "partial", id: "u1", who: "guest", lang: "tr", text: "hmm" }]);
    expect(s.push([])).toEqual([{ kind: "dropped", id: "u1", reason: "noise" }]);
    expect(s.push([end()])).toEqual([]); // nothing left open
    expect(s.push([tok("Evet", "tr", false)])).toMatchObject([{ kind: "partial", id: "u2" }]);
    expect(s.push([tok(" ", "tr", false)])).toEqual([{ kind: "dropped", id: "u2", reason: "noise" }]); // blank text is empty too
  });

  test("R39: an empty list leaves an utterance that already has final tokens open", () => {
    const s = seg();
    expect(s.push([tok("Merhaba", "tr"), tok(" arkadaşım", "tr")])).toMatchObject([{ kind: "partial", id: "u1", text: "Merhaba arkadaşım" }]);
    expect(s.push([])).toEqual([]);
    expect(s.push([end()])).toMatchObject([{ kind: "final", id: "u1", text: "Merhaba arkadaşım" }]);
  });

  test("a force-cut remainder keeps its parent's forced speaker", () => {
    const s = seg(); s.forceWho("guest");
    clock.t = 0; s.push([tok(" كلمة", "ar")]);
    clock.t = 8000; s.push([tok(" ثانية.", "ar")]);
    s.forceWho(null);
    clock.t = 12000;
    const ev = s.push([tok(" ثالثة", "ar")]);
    expect(ev[0]).toMatchObject({ kind: "final", id: "u1", who: "guest", lang: "tr" });
    expect(s.flush()[0]).toMatchObject({ kind: "final", id: "u2", who: "guest", lang: "tr", text: "ثالثة" });
  });

  test("force-cut without a sentence end never cuts inside a word", () => {
    const s = seg(); const out: SegEvent[] = [];
    for (let i = 0; i < 30; i++) { clock.t = i * 1000; out.push(...s.push([tok(i % 2 === 0 ? " Ah" : "met", "tr")])); }
    out.push(...s.flush());
    const finals = out.filter(e => e.kind === "final");
    expect(finals.length).toBeGreaterThanOrEqual(2);
    expect(finals.some(f => f.text.endsWith("Ah"))).toBe(false);
    expect(finals.map(f => f.text).join(" ").split(/\s+/).filter(Boolean)).toHaveLength(15);
  });
  describe("turns inside one commit", () => {
    const sentence = (text: string): SttToken[] =>
      text.split(" ").map((w, i) => tok(i === 0 ? w : ` ${w}`, /\p{Script=Arabic}/u.test(w) ? "ar" : /\p{L}/u.test(w) ? "tr" : undefined));
    const finals = (s: Segmenter, text: string) => s.push([...sentence(text), end()]).filter(e => e.kind === "final");

    test("one commit with turns of both languages becomes one utterance per turn", () => {
      const out = finals(seg(), "Merhaba, ben ev sahibiyim. Yarın sabah daireye bakmaya gelebilir miyim? تمام. Tamam. شكرًا. Teşekkürler. نعم. Evet.");
      expect(out.map(e => [e.id, (e as { who: string }).who, (e as { lang: string }).lang, (e as { text: string }).text])).toEqual([
        ["u1", "guest", "tr", "Merhaba, ben ev sahibiyim. Yarın sabah daireye bakmaya gelebilir miyim?"],
        ["u2", "me", "ar", "تمام."], ["u3", "guest", "tr", "Tamam."], ["u4", "me", "ar", "شكرًا."],
        ["u5", "guest", "tr", "Teşekkürler."], ["u6", "me", "ar", "نعم."], ["u7", "guest", "tr", "Evet."],
      ]);
      expect("splitFrom" in out[0]!).toBe(false);
      for (const e of out.slice(1)) expect((e as { splitFrom?: string }).splitFrom).toBe("u1");
    });

    test("sentences of one language stay one utterance, exactly as before", () => {
      const out = finals(seg(), "Kirayı her ayın beşinde ödemeniz lazım. Geç kalırsanız lütfen önceden haber verin.");
      expect(out).toEqual([{ kind: "final", id: "u1", who: "guest", lang: "tr",
        text: "Kirayı her ayın beşinde ödemeniz lazım. Geç kalırsanız lütfen önceden haber verin.", flags: [] }]);
      expect("splitFrom" in out[0]!).toBe(false);
    });

    test("a sentence that is only «Alo» takes its neighbours' language", () => {
      expect(finals(seg(), "السلام عليكم. Alo. ما فهمت عليك منيح.")).toEqual([
        { kind: "final", id: "u1", who: "me", lang: "ar", text: "السلام عليكم. Alo. ما فهمت عليك منيح.", flags: [] }]);
      expect(finals(seg(), "ألو. Merhaba, ben geldim.")).toEqual([
        { kind: "final", id: "u1", who: "guest", lang: "tr", text: "ألو. Merhaba, ben geldim.", flags: [] }]);
    });

    test("an utterance that is only «Alo» is decided by script, as before", () => {
      expect(finals(seg(), "Alo.")).toEqual([{ kind: "final", id: "u1", who: "guest", lang: "tr", text: "Alo.", flags: [] }]);
    });

    test("a sentence with no letters joins the one before it", () => {
      const out = finals(seg(), "Fiyatı şu. 250. تمام.");
      expect(out).toEqual([
        { kind: "final", id: "u1", who: "guest", lang: "tr", text: "Fiyatı şu. 250.", flags: [] },
        { kind: "final", id: "u2", who: "me", lang: "ar", text: "تمام.", flags: [], splitFrom: "u1" }]);
    });

    test("one long foreign word does not take a sentence from its speaker", () => {
      const tag = (text: string): SttToken[] => text.split(" ").map((w, i) => tok(i === 0 ? w : ` ${w}`, /\p{Script=Arabic}/u.test(w) ? "ar" : "tr"));
      const one = (text: string) => seg().push([...tag(text), end()]).filter(e => e.kind === "final");
      expect(one("رقمي على WhatsApp. ابعتلي رسالة لما توصل.")).toEqual([
        { kind: "final", id: "u1", who: "me", lang: "ar", text: "رقمي على WhatsApp. ابعتلي رسالة لما توصل.", flags: [] }]);
      expect(one("بدي أجدد الإقامة. عندي randevu. بكرا الصبح بروح.")).toEqual([
        { kind: "final", id: "u1", who: "me", lang: "ar", text: "بدي أجدد الإقامة. عندي randevu. بكرا الصبح بروح.", flags: [] }]);
    });

    test("a group's speaker is its own language", () => {
      expect(finals(seg(), "نعم. Alo. Alo.")).toEqual([
        { kind: "final", id: "u1", who: "me", lang: "ar", text: "نعم. Alo. Alo.", flags: [] }]);
    });

    test("push-to-talk never splits", () => {
      const s = seg(); s.forceWho("me");
      expect(finals(s, "تمام. Tamam. Evet.")).toEqual([{ kind: "final", id: "u1", who: "me", lang: "ar", text: "تمام. Tamam. Evet.", flags: [] }]);
    });

    test("flags after a split are positions in the piece's own text", () => {
      const s = seg();
      const ev = s.push([tok("Merhaba.", "tr"), tok(" ممكن", "ar"), tok(" أشوفه", "ar", true, 0.3), tok(" اليوم؟", "ar"), end()]);
      expect(ev[1]).toMatchObject({ kind: "final", id: "u2", who: "me", lang: "ar", text: "ممكن أشوفه اليوم؟", flags: [{ n: 0, start: 5, end: 10 }] });
    });

    test("the previous speaker is the last piece's", () => {
      const s = seg();
      finals(s, "تمام. Evet.");
      expect(s.push([tok("Hmm.", undefined), end()])[0]).toMatchObject({ kind: "final", who: "guest", lang: "tr" });
    });

    test("the remainder of a word-switch split names the utterance it came from", () => {
      const s = seg();
      const ev = s.push(sentence("مرحبا كيف حالك Merhaba nasılsın"));
      expect(ev[0]).toMatchObject({ kind: "final", id: "u1", who: "me", lang: "ar", text: "مرحبا كيف حالك" });
      expect(ev[1]).toMatchObject({ kind: "partial", id: "u2", splitFrom: "u1" });
      expect(s.push([end()])[0]).toMatchObject({ kind: "final", id: "u2", splitFrom: "u1" });
    });
  });

  describe("a finished sentence goes out before the commit", () => {
    const early = () => {
      clock.t = 0;
      return new Segmenter({ mine: "ar", guest: "tr", flagConfidence: 0.6, maxUtteranceMs: 12000, lookbackMs: 6000, now: () => clock.t,
        early: { afterWords: 2, stableMs: 900 } });
    };
    const words = (text: string, isFinal: boolean): SttToken[] =>
      text.split(" ").filter(w => w !== "").map((w, i) => tok(i === 0 ? w : ` ${w}`, /\p{Script=Arabic}/u.test(w) ? "ar" : /\p{L}/u.test(w) ? "tr" : undefined, isFinal));
    const at = (s: Segmenter, t: number, text: string): SegEvent[] => { clock.t = t; return s.push(words(text, false)); };
    const commit = (s: Segmenter, t: number, text: string): SegEvent[] => { clock.t = t; return s.push([...words(text, true), end()]); };
    const FIRST = "Merhaba, ben ev sahibiyim.";
    /** One sentence out as u1, u2 open with «Yarın sabah daireye bakmaya». */
    const sentOne = () => {
      const s = early();
      at(s, 0, FIRST);
      at(s, 400, `${FIRST} Yarın sabah`);
      const events = at(s, 1000, `${FIRST} Yarın sabah daireye bakmaya`);
      expect(events.map(e => [e.kind, e.id])).toEqual([["final", "u1"], ["partial", "u2"]]);
      return s;
    };

    test("a sentence goes out once two words follow it and it has not changed for 900 ms", () => {
      const s = early();
      expect(at(s, 0, FIRST)).toEqual([{ kind: "partial", id: "u1", who: "guest", lang: "tr", text: FIRST }]);
      expect(at(s, 400, `${FIRST} Yarın sabah`)).toEqual([{ kind: "partial", id: "u1", who: "guest", lang: "tr", text: `${FIRST} Yarın sabah` }]);
      expect(at(s, 800, `${FIRST} Yarın sabah daireye`)).toEqual([{ kind: "partial", id: "u1", who: "guest", lang: "tr", text: `${FIRST} Yarın sabah daireye` }]);
      expect(at(s, 1000, `${FIRST} Yarın sabah daireye bakmaya`)).toEqual([
        { kind: "final", id: "u1", who: "guest", lang: "tr", text: FIRST, flags: [], early: true },
        { kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Yarın sabah daireye bakmaya" },
      ]);
    });

    test("one word after the sentence is not enough, nor is punctuation standing alone", () => {
      const s = early();
      at(s, 0, `${FIRST} Yarın`);
      expect(at(s, 2000, `${FIRST} Yarın - …`).map(e => e.kind)).toEqual(["partial"]);
      expect(at(s, 2400, `${FIRST} Yarın sabah`).map(e => e.kind)).toEqual(["final", "partial"]);
    });

    test("a full stop at the end of the partial is not a sentence end yet", () => {
      const s = early();
      const out: SegEvent[] = [];
      for (let t = 0; t <= 3000; t += 400) out.push(...at(s, t, "Tamam."));
      expect(out.map(e => e.kind)).toEqual(["partial"]);
    });

    test("a sentence that changes starts its 900 ms again", () => {
      const s = early();
      at(s, 0, "Kirayı ödeyin. Geç kal");
      for (const t of [600, 1000, 1400]) {
        expect(at(s, t, "Kirayı ödemeniz lazım. Geç kalırsanız").filter(e => e.kind !== "partial")).toEqual([]);
      }
      expect(at(s, 1500, "Kirayı ödemeniz lazım. Geç kalırsanız")).toMatchObject([
        { kind: "final", id: "u1", text: "Kirayı ödemeniz lazım.", early: true }, { kind: "partial", id: "u2", text: "Geç kalırsanız" }]);
    });

    test("a sentence keeps the time it was first seen when the one before it goes out", () => {
      const s = early();
      at(s, 0, `${FIRST} Yarın sabah`);
      at(s, 600, `${FIRST} Yarın gelirim. Saat`);
      expect(at(s, 1000, `${FIRST} Yarın gelirim. Saat onda`)).toMatchObject([{ kind: "final", id: "u1", text: FIRST }, { kind: "partial", id: "u2" }]);
      expect(at(s, 1500, `${FIRST} Yarın gelirim. Saat onda`)).toMatchObject([
        { kind: "final", id: "u2", text: "Yarın gelirim.", early: true }, { kind: "partial", id: "u3", text: "Saat onda" }]);
      expect(commit(s, 2000, `${FIRST} Yarın gelirim. Saat onda.`)).toMatchObject([{ kind: "final", id: "u3", text: "Saat onda." }]);
    });

    test("the commit loses the words that went out", () => {
      expect(commit(sentOne(), 2000, `${FIRST} Yarın sabah daireye bakmaya gelebilir miyim?`)).toEqual([
        { kind: "final", id: "u2", who: "guest", lang: "tr", text: "Yarın sabah daireye bakmaya gelebilir miyim?", flags: [] }]);
    });

    test.each([
      ["changed", "Merhaba, ben ev sahibi."],
      ["dropped", "Merhaba, ev sahibiyim."],
      ["added", "Merhaba, ben bu ev sahibiyim."],
      ["put in the other script", "مرحبًا، ben ev sahibiyim."],
    ])("a commit that %s a word in the part that went out still loses exactly that part", (_, head) => {
      expect(commit(sentOne(), 2000, `${head} Yarın gelirim.`)).toMatchObject([{ kind: "final", id: "u2", text: "Yarın gelirim." }]);
    });

    test("a commit that replaced the last word that went out still loses the whole sentence", () => {
      expect(commit(sentOne(), 2000, "Merhaba, ben ev bakıcısıyım. Yarın sabah gelirim.")).toMatchObject([{ kind: "final", id: "u2", text: "Yarın sabah gelirim." }]);
    });

    test("a commit that no longer holds what went out is kept whole", () => {
      const s = early();
      at(s, 0, "Tamam. Yarın sabah");
      expect(at(s, 900, "Tamam. Yarın sabah")).toMatchObject([{ kind: "final", id: "u1", text: "Tamam.", early: true }, { kind: "partial", id: "u2" }]);
      expect(commit(s, 2000, "Yarın tamam mı gelirim?")).toMatchObject([{ kind: "final", id: "u2", text: "Yarın tamam mı gelirim?" }]);
    });

    test("punctuation standing alone leaves the commit with the word before it", () => {
      expect(commit(sentOne(), 2000, "Merhaba, ben ev sahibiyim . Yarın gelirim.")).toMatchObject([{ kind: "final", id: "u2", text: "Yarın gelirim." }]);
    });

    test("sentences of two speakers go out as two utterances", () => {
      const s = early();
      const text = "مرحبا، أنا جاي بخصوص الشقة. Merhaba, ben ev sahibiyim. تمام يعني";
      at(s, 0, text);
      expect(at(s, 900, text)).toEqual([
        { kind: "final", id: "u1", who: "me", lang: "ar", text: "مرحبا، أنا جاي بخصوص الشقة.", flags: [], early: true },
        { kind: "final", id: "u2", who: "guest", lang: "tr", text: FIRST, flags: [], early: true, splitFrom: "u1" },
        { kind: "partial", id: "u3", who: "me", lang: "ar", text: "تمام يعني" },
      ]);
    });

    test("a partial that shrinks after a sentence went out drops nothing", () => {
      const s = sentOne();
      expect(at(s, 1400, FIRST)).toEqual([]);
      expect(at(s, 1600, "Merhaba, ben")).toEqual([]);
      expect(at(s, 1700, "")).toEqual([]);
      expect(at(s, 1800, `${FIRST} Yarın sabah daireye`)).toEqual([{ kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Yarın sabah daireye" }]);
      expect(commit(s, 2500, `${FIRST} Yarın sabah daireye gelirim.`)).toMatchObject([{ kind: "final", id: "u2", text: "Yarın sabah daireye gelirim." }]);
    });

    test("a partial that shrinks to less than half of what went out shows nothing of it again", () => {
      const s = sentOne();
      expect(at(s, 1400, "Merhaba.")).toEqual([]);
      expect(at(s, 1800, `${FIRST} Yarın sabah daireye`)).toEqual([{ kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Yarın sabah daireye" }]);
    });

    test("a short partial that stays does not send a sentence out twice", () => {
      const s = early();
      at(s, 0, "Tamam. Peki. Yarın sabah");
      expect(at(s, 900, "Tamam. Peki. Yarın sabah")).toMatchObject([
        { kind: "final", id: "u1", text: "Tamam. Peki.", early: true }, { kind: "partial", id: "u2", text: "Yarın sabah" }]);
      // the open utterance shows «Yarın sabah» already, so nothing new comes
      for (let t = 1300; t <= 3300; t += 400) expect(at(s, t, "Tamam. Yarın sabah")).toEqual([]);
      expect(at(s, 3700, "Tamam. Yarın sabah gel")).toEqual([{ kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Yarın sabah gel" }]);
    });

    test("a short partial far from what went out does not send a sentence out twice", () => {
      const s = early();
      const long = `${FIRST} Yarın sabah daireye bakmaya gelebilir miyim? Saat kaçta`;
      at(s, 0, long);
      expect(at(s, 900, long).map(e => [e.kind, e.id])).toEqual([["final", "u1"], ["partial", "u2"]]);
      const out: SegEvent[] = [];
      for (let t = 1300; t <= 3300; t += 400) out.push(...at(s, t, "Merhaba. Ben ev"));
      expect(out).toEqual([]);
    });

    /** After «Merhaba, ben ev sahibiyim.» went out, a partial without it stays as long as it likes; then the commit holds both. */
    const lostHead = (rest: string): SegEvent[] => {
      const s = sentOne();
      const out = at(s, 1400, rest);
      for (let t = 1800; t <= 5000; t += 400) out.push(...at(s, t, rest));
      return [...out, ...commit(s, 5400, `${FIRST} ${rest}.`)];
    };

    test("a partial that lost its head keeps its new sentences", () => {
      const rest = "Daire çok güzel. Kira ne kadar? Tamam peki";
      // shown whole; nothing goes out early however long it stays; the commit gives the three sentences in one final
      expect(lostHead(rest)).toEqual([
        { kind: "partial", id: "u2", who: "guest", lang: "tr", text: rest },
        { kind: "final", id: "u2", who: "guest", lang: "tr", text: `${rest}.`, flags: [] }]);
    });

    test("a partial that lost its head and shares a word with what went out keeps its sentences", () => {
      const rest = "Daire ben güzel. Kira ne kadar? Tamam peki";
      expect(lostHead(rest)).toEqual([
        { kind: "partial", id: "u2", who: "guest", lang: "tr", text: rest },
        { kind: "final", id: "u2", who: "guest", lang: "tr", text: `${rest}.`, flags: [] }]);
    });

    describe("a sentence that did not go out early is in exactly one final", () => {
      const sentencesOf = (text: string): string[] => (text.match(/[^.?!؟…]+[.?!؟…]/gu) ?? []).map(x => x.trim());
      /** Every sentence of the commit, but for those that went out early, is in exactly one of the finals. */
      const expectEachOnce = (events: SegEvent[], committed: string, wentOut: string[]): void => {
        const finals = events.filter(e => e.kind === "final").map(e => sentencesOf(e.text));
        const rest = sentencesOf(committed).filter(x => !wentOut.includes(x));
        expect(rest.length).toBeGreaterThan(0);
        for (const sentence of rest) expect(finals.filter(f => f.includes(sentence)), sentence).toHaveLength(1);
      };
      /** `first` goes out early as u1, with `next` after it; then the partial `running` stays for 1 s; then the commit. All events after u1. */
      const run = (first: string, next: string, running: string, committed: string): SegEvent[] => {
        const s = early();
        at(s, 0, `${first} ${next}`);
        expect(at(s, 900, `${first} ${next}`)).toMatchObject([{ kind: "final", id: "u1", text: first, early: true }, { kind: "partial", id: "u2", text: next }]);
        const out = [...at(s, 1300, running), ...at(s, 1800, running), ...at(s, 2300, running)];
        expect(out.filter(e => e.kind !== "partial")).toEqual([]);
        out.push(...commit(s, 3000, committed));
        expectEachOnce(out, committed, [first]);
        return out;
      };

      test("a partial that lost the first word and misheard the next sentence as the one that went out", () => {
        const committed = `${FIRST} Ben ev satmıyorum. Yarın sabah gelin.`;
        // it does not begin with the first word that went out, so it is shown whole and nothing of it is sent
        expect(run(FIRST, "Ben ev", "Ben ev sahibiyim. Yarın sabah", committed)).toEqual([
          { kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Ben ev sahibiyim. Yarın sabah" },
          { kind: "final", id: "u2", who: "guest", lang: "tr", text: "Ben ev satmıyorum. Yarın sabah gelin.", flags: [] }]);
      });

      test("the same partial with one more finished sentence sends that sentence no sooner", () => {
        const running = "Ben ev sahibiyim. Yarın sabah gelin. Tamam peki";
        const committed = `${FIRST} Ben ev satmıyorum. Yarın sabah gelin. Tamam peki.`;
        expect(run(FIRST, "Ben ev", running, committed)).toEqual([
          { kind: "partial", id: "u2", who: "guest", lang: "tr", text: running },
          { kind: "final", id: "u2", who: "guest", lang: "tr", text: "Ben ev satmıyorum. Yarın sabah gelin. Tamam peki.", flags: [] }]);
      });

      test("a new sentence that begins with the first word that went out", () => {
        const rest = "Ben de geldim. Kira ne kadar acaba? Tamam peki";
        // it begins alike, so its first sentence is not shown before the commit; nothing of it is sent before the commit
        expect(run("Ben ev sahibiyim.", "Ben de", rest, `Ben ev sahibiyim. ${rest}.`)).toEqual([
          { kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Kira ne kadar acaba? Tamam peki" },
          { kind: "final", id: "u2", who: "guest", lang: "tr", text: `${rest}.`, flags: [] }]);
      });

      test("a new sentence whose first word begins like the first word that went out", () => {
        const rest = "المطبخ صغير. الحمام قديم جدا. تمام يعني";
        expect(run("المبلغ كبير.", "المطبخ صغير", rest, `المبلغ كبير. ${rest}.`)).toEqual([
          { kind: "partial", id: "u2", who: "me", lang: "ar", text: "الحمام قديم جدا. تمام يعني" },
          { kind: "final", id: "u2", who: "me", lang: "ar", text: `${rest}.`, flags: [] }]);
      });

      test("a sentence of the commit that no partial showed, between two that went out", () => {
        const s = early();
        at(s, 0, `${FIRST} Yarın sabah`);
        const out = at(s, 900, `${FIRST} Yarın sabah`);
        out.push(...at(s, 1300, `${FIRST} Yarın sabah gelin. Tamam peki`), ...at(s, 2300, `${FIRST} Yarın sabah gelin. Tamam peki`));
        expect(out.filter(e => e.kind === "final")).toMatchObject([
          { id: "u1", text: FIRST, early: true }, { id: "u2", text: "Yarın sabah gelin.", early: true }]);
        const committed = `${FIRST} Daire güzel. Yarın sabah gelin. Tamam peki.`;
        const last = commit(s, 3000, committed);
        expect(last).toEqual([{ kind: "final", id: "u3", who: "guest", lang: "tr", text: "Daire güzel. Tamam peki.", flags: [] }]);
        expectEachOnce([...out, ...last], committed, [FIRST, "Yarın sabah gelin."]);
      });
    });

    test("after the running text stops agreeing, nothing more goes out before the endpoint, and the next utterance sends early again", () => {
      const s = sentOne();
      const out = at(s, 1400, "Daire çok güzel. Kira ne");
      // it agrees again, and two finished sentences follow what went out for 2 s
      const again = `${FIRST} Yarın sabah gelirim. Saat onda olur. Tamam peki`;
      for (let t = 1800; t <= 3800; t += 400) out.push(...at(s, t, again));
      expect(out).toEqual([
        { kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Daire çok güzel. Kira ne" },
        { kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Yarın sabah gelirim. Saat onda olur. Tamam peki" }]);
      expect(commit(s, 4000, `${again}.`)).toEqual([
        { kind: "final", id: "u2", who: "guest", lang: "tr", text: "Yarın sabah gelirim. Saat onda olur. Tamam peki.", flags: [] }]);
      at(s, 5000, `${FIRST} Yarın sabah`);
      expect(at(s, 5900, `${FIRST} Yarın sabah`)).toMatchObject([
        { kind: "final", id: "u3", text: FIRST, early: true }, { kind: "partial", id: "u4", text: "Yarın sabah" }]);
    });

    test("a flush ends it too: the next utterance sends early again", () => {
      const s = sentOne();
      at(s, 1400, "Daire çok güzel. Kira ne");
      expect(s.flush()).toMatchObject([{ kind: "final", id: "u2", text: "Daire çok güzel. Kira ne" }]);
      at(s, 2000, `${FIRST} Yarın sabah`);
      expect(at(s, 2900, `${FIRST} Yarın sabah`)).toMatchObject([
        { kind: "final", id: "u3", text: FIRST, early: true }, { kind: "partial", id: "u4", text: "Yarın sabah" }]);
    });

    test("a commit that keeps only half of what went out is kept whole", () => {
      expect(commit(sentOne(), 2000, "Merhaba, ben yarın gelirim.")).toMatchObject([{ kind: "final", id: "u2", text: "Merhaba, ben yarın gelirim." }]);
    });

    test("a commit that revised the only word that went out still loses it", () => {
      const s = early();
      at(s, 0, "Sahibiyim. Yarın sabah");
      expect(at(s, 900, "Sahibiyim. Yarın sabah")).toMatchObject([{ kind: "final", id: "u1", text: "Sahibiyim." }, { kind: "partial", id: "u2" }]);
      expect(commit(s, 2000, "Sahibi. Yarın sabah gelirim.")).toMatchObject([{ kind: "final", id: "u2", text: "Yarın sabah gelirim." }]);
    });

    test("a commit with nothing left drops the open rest", () => {
      expect(commit(sentOne(), 2000, FIRST)).toEqual([{ kind: "dropped", id: "u2", reason: "noise" }]);
    });

    test("the next utterance after an endpoint starts clean", () => {
      const s = sentOne();
      commit(s, 2000, `${FIRST} Yarın gelirim.`);
      // neither the words that went out nor the times they were first seen live on
      expect(at(s, 2400, `${FIRST} Yarın sabah`)).toEqual([{ kind: "partial", id: "u3", who: "guest", lang: "tr", text: `${FIRST} Yarın sabah` }]);
      expect(at(s, 3200, `${FIRST} Yarın sabah`)).toEqual([]);
      expect(at(s, 3300, `${FIRST} Yarın sabah`).map(e => [e.kind, e.id])).toEqual([["final", "u3"], ["partial", "u4"]]);
    });

    test("a flush gives the open rest and starts clean", () => {
      const s = sentOne();
      expect(s.flush()).toMatchObject([{ kind: "final", id: "u2", text: "Yarın sabah daireye bakmaya" }]);
      expect(at(s, 2000, FIRST)).toMatchObject([{ kind: "partial", id: "u3", text: FIRST }]);
    });

    test("push-to-talk and a segmenter without `early` send nothing early", () => {
      const forced = early();
      forced.forceWho("guest");
      for (const s of [forced, seg()]) {
        const out: SegEvent[] = [];
        for (let t = 0; t <= 4000; t += 400) out.push(...at(s, t, `${FIRST} Yarın sabah`));
        expect(out.map(e => e.kind)).toEqual(["partial"]);
        expect(commit(s, 4400, `${FIRST} Yarın gelirim.`)).toEqual([
          { kind: "final", id: "u1", who: "guest", lang: "tr", text: `${FIRST} Yarın gelirim.`, flags: [] }]);
      }
    });

    test("an utterance begun under push-to-talk sends nothing early after the release", () => {
      const s = early();
      s.forceWho("guest");
      at(s, 0, `${FIRST} Yarın sabah`);
      s.forceWho(null);
      expect(at(s, 2000, `${FIRST} Yarın sabah`)).toEqual([]);
    });

    describe("holdEarly: the open utterance began while the app was speaking", () => {
      const NEXT = `${FIRST} Yarın sabah`;
      /** The next utterance sends its first sentence early, as `id`. */
      const sendsEarly = (s: Segmenter, t: number, id: string): void => {
        at(s, t, NEXT);
        expect(at(s, t + 900, NEXT)).toMatchObject([{ kind: "final", id, text: FIRST, early: true }, { kind: "partial", text: "Yarın sabah" }]);
      };

      test("nothing of it goes out before the endpoint; the utterance after the endpoint sends early again", () => {
        const s = early();
        const out = at(s, 0, FIRST);
        s.holdEarly();
        const long = `${FIRST} Yarın sabah daireye bakmaya gelirim. Saat onda`;
        for (let t = 400; t <= 4000; t += 400) out.push(...at(s, t, long));
        expect(out.map(e => [e.kind, e.id])).toEqual([["partial", "u1"], ["partial", "u1"]]);
        expect(commit(s, 4400, `${long} olur.`)).toEqual([{ kind: "final", id: "u1", who: "guest", lang: "tr", text: `${long} olur.`, flags: [] }]);
        sendsEarly(s, 5000, "u2");
      });

      test("after a sentence went out it changes nothing", () => {
        const s = sentOne();
        s.holdEarly();
        const more = `${FIRST} Yarın sabah daireye bakmaya gelirim. Saat onda`;
        at(s, 1400, more);
        expect(at(s, 2300, more)).toMatchObject([
          { kind: "final", id: "u2", text: "Yarın sabah daireye bakmaya gelirim.", early: true }, { kind: "partial", id: "u3", text: "Saat onda" }]);
      });

      test("a flush ends it, and so does the withdrawal of the held utterance", () => {
        const flushed = early();
        at(flushed, 0, FIRST);
        flushed.holdEarly();
        expect(flushed.flush()).toMatchObject([{ kind: "final", id: "u1", text: FIRST }]);
        sendsEarly(flushed, 1000, "u2");

        const withdrawn = early();
        at(withdrawn, 0, "Mer");
        withdrawn.holdEarly();
        expect(at(withdrawn, 200, "")).toEqual([{ kind: "dropped", id: "u1", reason: "noise" }]);
        sendsEarly(withdrawn, 1000, "u2");
      });

      test("with nothing open there is nothing to hold", () => {
        const s = early();
        s.holdEarly();
        expect(commit(s, 0, "Tamam.")).toMatchObject([{ kind: "final", id: "u1", text: "Tamam." }]);
        s.holdEarly(); // an utterance that was whole when it first appeared
        sendsEarly(s, 1000, "u2");
      });
    });

    test("a number with a full stop is not a sentence end for early sending", () => {
      const s = early();
      at(s, 0, "Daire 3. katta oturuyoruz");
      // «Daire 3.» has two words after it and has stood for 2 s
      expect(at(s, 2000, "Daire 3. katta oturuyoruz")).toEqual([]);
      at(s, 2400, "Daire 3. katta. Kira 250. Yarın gelin");
      expect(at(s, 3300, "Daire 3. katta. Kira 250. Yarın gelin")).toEqual([
        { kind: "final", id: "u1", who: "guest", lang: "tr", text: "Daire 3. katta.", flags: [], early: true },
        { kind: "partial", id: "u2", who: "guest", lang: "tr", text: "Kira 250. Yarın gelin" }]);
      // the commit's own grouping is as it was: the number's sentence is a sentence of the final
      expect(commit(s, 4000, "Daire 3. katta. Kira 250. Yarın gelin.")).toEqual([
        { kind: "final", id: "u2", who: "guest", lang: "tr", text: "Kira 250. Yarın gelin.", flags: [] }]);
    });

    describe("what the endpoint did with the words that went out, for the log", () => {
      type Counts = { sent: number; removed: number; whole: boolean; frozen: boolean };
      const counting = () => {
        clock.t = 0;
        const counts: Counts[] = [];
        const s = new Segmenter({ mine: "ar", guest: "tr", flagConfidence: 0.6, maxUtteranceMs: 12000, lookbackMs: 6000, now: () => clock.t,
          early: { afterWords: 2, stableMs: 900 }, onReconciled: c => counts.push(c) });
        return { s, counts };
      };
      /** `FIRST` went out (four words); «Yarın sabah daireye bakmaya» is open. */
      const one = () => {
        const { s, counts } = counting();
        at(s, 0, FIRST);
        at(s, 400, `${FIRST} Yarın sabah`);
        at(s, 1000, `${FIRST} Yarın sabah daireye bakmaya`);
        expect(counts).toEqual([]);
        return { s, counts };
      };

      test("once per endpoint at which words had gone out: how many, and how many left the commit", () => {
        const { s, counts } = one();
        commit(s, 2000, `${FIRST} Yarın gelirim.`);
        expect(counts).toEqual([{ sent: 4, removed: 4, whole: false, frozen: false }]);
        // nothing went out before the next endpoint: nothing is told
        commit(s, 3000, "Tamam.");
        expect(counts).toHaveLength(1);
      });

      test("a commit kept whole, and one that came after early sending had stopped", () => {
        const kept = one();
        commit(kept.s, 2000, "Merhaba, ben yarın gelirim.");
        expect(kept.counts).toEqual([{ sent: 4, removed: 0, whole: true, frozen: false }]);

        const frozen = one();
        at(frozen.s, 1400, "Daire çok güzel. Kira ne");
        commit(frozen.s, 2000, `${FIRST} Daire çok güzel.`);
        expect(frozen.counts).toEqual([{ sent: 4, removed: 4, whole: false, frozen: true }]);
      });

      test("a sentence of the head that is kept is not counted as removed; an endpoint alone is a commit kept whole", () => {
        const { s, counts } = one();
        commit(s, 2000, `Alo. ${FIRST} Yarın gelirim.`);
        expect(counts).toEqual([{ sent: 4, removed: 4, whole: false, frozen: false }]);

        const alone = one();
        alone.s.push([end()]);
        expect(alone.counts).toEqual([{ sent: 4, removed: 0, whole: true, frozen: false }]);
      });

      test("a flush tells nothing, and neither does a segmenter that sends nothing early", () => {
        const { s, counts } = one();
        s.flush();
        expect(counts).toEqual([]);
        const off: Counts[] = [];
        clock.t = 0;
        const plain = new Segmenter({ mine: "ar", guest: "tr", flagConfidence: 0.6, maxUtteranceMs: 12000, lookbackMs: 6000, now: () => clock.t,
          onReconciled: c => off.push(c) });
        at(plain, 0, `${FIRST} Yarın sabah`);
        at(plain, 2000, `${FIRST} Yarın sabah`);
        commit(plain, 3000, `${FIRST} Yarın sabah gelirim.`);
        expect(off).toEqual([]);
      });
    });
  });

  describe("sentHead: how much of a message has gone out already", () => {
    const head = (text: string, sent: string[], of: "partial" | "commit" = "partial") => {
      const toks = text.split(" ").map((w, i) => ({ text: i === 0 ? w : ` ${w}` }));
      return toks.slice(0, sentHead(toks, sent, "tr", of).head).map(t => t.text).join("");
    };
    test("a word's key joins its pieces; punctuation standing alone belongs to the word before it", () => {
      expect(wordsOf([{ text: "Ev" }, { text: "'DE," }, { text: " …" }, { text: " شكرًا." }], "tr").map(w => [w.key, w.end])).toEqual([["evde", 3], ["شكرا", 4]]);
    });
    test("nothing in common: nothing is taken", () => {
      expect(head("Saat kaçta geleyim", ["merhaba", "ben"])).toBe("");
    });
    test("a revised word counts half, so it is taken rather than left", () => {
      expect(head("انا جاية بكرا", ["انا", "جاي"])).toBe("انا جاية");
    });
    test("a tie goes first to the prefix that ends in the last word sent", () => {
      // «Ben geldim.», «Ben geldim. Hayır» and «Ben geldim. Hayır evet» all cost 1
      expect(head("Ben geldim. Hayır evet dedim", ["ben", "geldim", "evet"])).toBe("Ben geldim. Hayır evet");
    });
    test("a tie goes next to the prefix that ends a sentence", () => {
      // «Merhaba, ben ev» and «Merhaba, ben ev bakıcısıyım.» both cost 1
      expect(head("Merhaba, ben ev bakıcısıyım. Yarın", ["merhaba", "ben", "ev", "sahibiyim"])).toBe("Merhaba, ben ev bakıcısıyım.");
      expect(head("Merhaba, ben ev bakıcısıyım . Yarın", ["merhaba", "ben", "ev", "sahibiyim"])).toBe("Merhaba, ben ev bakıcısıyım .");
    });
    test("a tie goes last to the shortest prefix", () => {
      expect(head("Merhaba, ben geliyorum yarın", ["merhaba", "ben", "ev"])).toBe("Merhaba, ben");
    });
    test("a commit loses the best prefix only when it is less than half of the words sent, or less than one word, away", () => {
      const sent = ["merhaba", "ben", "ev", "sahibiyim"];
      expect(head("Yarın tamam mı", ["tamam"], "commit")).toBe("");
      expect(head("Sahibi. Yarın", ["sahibiyim"], "commit")).toBe("Sahibi.");
      expect(head("Merhaba, ben ev", sent, "commit")).toBe("Merhaba, ben ev");
      expect(head("Merhaba, ben", sent, "commit")).toBe(""); // exactly half
      expect(head("Merhaba, ben", sent)).toBe("Merhaba, ben"); // a partial that is the beginning of what went out loses all of itself
    });
    test("a partial that does not agree and begins with another word is left whole, whatever it has in common", () => {
      expect(head("Daire ben güzel. Kira ne", ["merhaba", "ben", "ev", "sahibiyim"])).toBe("");
      expect(head("Yarın tamam mı", ["tamam"])).toBe("");
    });
    test("no word in common: nothing is taken, though a sentence end is as near as nothing at all", () => {
      expect(head("Daire çok güzel. Kira ne", ["merhaba", "ben", "ev", "sahibiyim"])).toBe("");
    });
    test("a revised word is a word in common", () => {
      expect(head("Sahibi. Yarın", ["sahibiyim"])).toBe("Sahibi.");
    });
    test("a partial that begins with the first word sent, revised, still begins alike", () => {
      expect(head("Sahibi benim. Yarın", ["sahibiyim", "ben"])).toBe("Sahibi benim.");
    });
    test("the same headless text is left whole as a partial and judged by its distance as a commit", () => {
      expect(head("Ben ev sahibiyim. Yarın", ["merhaba", "ben", "ev", "sahibiyim"], "partial")).toBe("");
      expect(head("Ben ev sahibiyim. Yarın", ["merhaba", "ben", "ev", "sahibiyim"], "commit")).toBe("Ben ev sahibiyim.");
    });
    test("a partial says whether it agrees with what went out, whatever leaves it", () => {
      const agrees = (text: string, sent: string[]) => sentHead(text.split(" ").map((w, i) => ({ text: i === 0 ? w : ` ${w}` })), sent, "tr", "partial").agrees;
      expect(agrees("Merhaba, ben ev sahibiyim. Yarın", ["merhaba", "ben", "ev", "sahibiyim"])).toBe(true);
      expect(agrees("Merhaba, ben", ["merhaba", "ben", "ev", "sahibiyim"])).toBe(true);
      expect(agrees("Sahibi. Yarın", ["sahibiyim"])).toBe(false); // begins alike: «Sahibi.» leaves it
      expect(agrees("Daire ben güzel. Kira ne", ["merhaba", "ben", "ev", "sahibiyim"])).toBe(false); // nothing leaves it
    });
    test("a commit keeps a whole sentence of its head that holds none of the words sent", () => {
      const tokens = (text: string) => text.split(" ").map((w, i) => ({ text: i === 0 ? w : ` ${w}` }));
      const left = (text: string, sent: string[]) => {
        const toks = tokens(text);
        const { head, kept } = sentHead(toks, sent, "tr", "commit");
        return [...kept.flatMap(([from, to]) => toks.slice(from, to)), ...toks.slice(head)].map(t => t.text).join("").trim();
      };
      const sent = ["merhaba", "ben", "ev", "sahibiyim", "yarın", "sabah", "gelin"];
      expect(left("Merhaba, ben ev sahibiyim. Daire güzel. Yarın sabah gelin. Tamam peki.", sent)).toBe("Daire güzel. Tamam peki.");
      // one before what went out and one inside it: both are kept, in order
      expect(left("Alo. Merhaba, ben ev sahibiyim. Peki. Yarın sabah gelin. Tamam peki.", sent)).toBe("Alo. Peki. Tamam peki.");
      // a word added to a sentence that went out, or changed in it, leaves with the sentence
      expect(left("Merhaba, ben bu ev sahibiyim. Yarın sabah gelin. Tamam peki.", sent)).toBe("Tamam peki.");
      expect(left("Merhaba, ben ev sahibiyim efendim. Yarın sabah gelin. Tamam peki.", sent)).toBe("Tamam peki.");
      expect(left("Merhaba, ben ev sahibiyim. Yarın akşam gelin. Tamam peki.", sent)).toBe("Tamam peki.");
      // so does a sentence that came back with its only word changed: «Peki» stands for «Tamam», it is not added
      expect(left("Peki. Yarın sabah gelin. Evet efendim.", ["tamam", "yarın", "sabah", "gelin"])).toBe("Evet efendim.");
      // among equally cheap alignments the one with most words matched: «sabah» is gone, and «Daire güzel.» is still none of them
      expect(left("Merhaba, ben ev sahibiyim. Daire güzel. Yarın gelin. Tamam peki.", sent)).toBe("Daire güzel. Tamam peki.");
      // a sentence said twice that went out once: the first is the one that went out, the second is kept whole
      const twice = "Tamam peki. Tamam peki. Yarın sabah gelin. Evet efendim.";
      expect(left(twice, ["tamam", "peki", "yarın", "sabah", "gelin"])).toBe("Tamam peki. Evet efendim.");
      expect(sentHead(tokens(twice), ["tamam", "peki", "yarın", "sabah", "gelin"], "tr", "commit")).toMatchObject({ head: 7, kept: [[2, 4]] });
      // a commit too far from what went out loses nothing, so it keeps nothing apart
      expect(sentHead(tokens("Merhaba, ben. Daire güzel."), sent, "tr", "commit")).toMatchObject({ head: 0, kept: [] });
      // a partial keeps nothing of its head
      expect(sentHead([{ text: "Merhaba." }, { text: " Daire." }, { text: " Ben" }], ["merhaba", "ben"], "tr", "partial").kept).toEqual([]);
    });

    describe("a commit that begins in the middle of what went out (a second try heard only the last seconds)", () => {
      const SENT = ["merhaba", "ben", "ev", "sahibiyim", "yarın", "sabah", "daireye", "bakmaya", "gelirim"];
      const tokens = (text: string) => text.split(" ").map((w, i) => ({ text: i === 0 ? w : ` ${w}` }));
      /** What is left of a commit. */
      const left = (text: string, sent: string[] = SENT) => {
        const toks = tokens(text);
        const { head, kept } = sentHead(toks, sent, "tr", "commit");
        return [...kept.flatMap(([from, to]) => toks.slice(from, to)), ...toks.slice(head)].map(t => t.text).join("").trim();
      };

      test("it loses its beginning that is the end of what went out", () => {
        expect(head("Daireye bakmaya gelirim. Saat onda olur.", SENT, "commit")).toBe("Daireye bakmaya gelirim.");
        expect(head("Yarın sabah daireye bakmaya gelirim. Saat onda olur.", SENT, "commit")).toBe("Yarın sabah daireye bakmaya gelirim.");
        // all of it went out: nothing is left
        expect(left("Sabah daireye bakmaya gelirim.")).toBe("");
        // a revised word is the same word, in the middle and at the end
        expect(head("Daireye bakmayı gelirim. Saat onda", SENT, "commit")).toBe("Daireye bakmayı gelirim.");
        expect(head("Daireye bakmaya geliriz. Saat onda", SENT, "commit")).toBe("Daireye bakmaya geliriz.");
        // the longest end it matches: words that went out twice leave twice
        const twice = [...SENT.slice(0, 8), "tamam", "peki", "olur", "tamam", "peki", "olur"];
        expect(head("Tamam peki olur. Tamam peki olur. Yarın", twice, "commit")).toBe("Tamam peki olur. Tamam peki olur.");
      });

      test("an overlap of two words is not enough", () => {
        expect(head("Bakmaya gelirim. Saat onda olur.", SENT, "commit")).toBe("");
        expect(head("Gelirim. Saat onda olur.", SENT, "commit")).toBe("");
      });

      test("more than a quarter of the words differing is not enough", () => {
        // one of three
        expect(head("Daireye çıkmaya gelirim. Saat onda", SENT, "commit")).toBe("");
        expect(head("Daireye gelirim. Saat onda", SENT, "commit")).toBe("");
        // one of four is a quarter, be it changed, missing (wherever it was) or added; two of four is not
        expect(head("Sabah daireye çıkmaya gelirim. Saat onda", SENT, "commit")).toBe("Sabah daireye çıkmaya gelirim.");
        expect(head("Sabah daireye gelirim. Saat onda", SENT, "commit")).toBe("Sabah daireye gelirim.");
        expect(head("Sabah bakmaya gelirim. Saat onda", SENT, "commit")).toBe("Sabah bakmaya gelirim.");
        expect(head("Sabah daireye de bakmaya gelirim. Saat onda", SENT, "commit")).toBe("Sabah daireye de bakmaya gelirim.");
        expect(head("Akşam daireye çıkmaya gelirim. Saat onda", SENT, "commit")).toBe("");
        expect(head("Sabah gelirim. Saat onda", SENT, "commit")).toBe("");
      });

      test("a beginning that does not end in the last word that went out stays", () => {
        // five of the words that went out, in order, but not the last one
        expect(head("Yarın sabah daireye bakmaya. Saat onda olur.", SENT, "commit")).toBe("");
        expect(head("Ben ev sahibiyim. Saat onda olur.", SENT, "commit")).toBe("");
      });

      test("only a commit, and only when the head is not found", () => {
        expect(head("Daireye bakmaya gelirim. Saat onda", SENT, "partial")).toBe("");
        // the head is there: it leaves as ever, and the same words said again after it stay
        expect(left("Tamam peki olur. Tamam peki olur. Yarın gelin.", ["tamam", "peki", "olur"])).toBe("Tamam peki olur. Yarın gelin.");
      });

      test("a whole sentence inside that beginning that never went out is kept", () => {
        expect(left("Sabah daireye bakmaya gelirim. Saat onda olur.")).toBe("Saat onda olur.");
        expect(left("Yarın sabah daireye. Peki. Bakmaya gelirim. Saat onda olur.")).toBe("Peki. Saat onda olur.");
      });
    });
  });

  describe("compare: a message next to what went out", () => {
    const SENT = ["merhaba", "ben", "ev", "sahibiyim"];
    const against = (text: string, sent: string[] = SENT) => {
      const toks = text.split(" ").filter(w => w !== "").map((w, i) => ({ text: i === 0 ? w : ` ${w}` }));
      const is = compare(toks, sent, "tr");
      return { ...is, head: toks.slice(0, is.head).map(t => t.text).join("") };
    };
    test("a message that holds all that went out agrees; its head is what went out", () => {
      expect(against("Merhaba, ben ev sahibiyim. Yarın sabah")).toEqual({ head: "Merhaba, ben ev sahibiyim.", distance: 0, inside: false, agrees: true, anchored: true });
      // as many words as went out and none of them missing: it holds all, it is not inside
      expect(against("Merhaba, ben ev sahibiyim.")).toEqual({ head: "Merhaba, ben ev sahibiyim.", distance: 0, inside: false, agrees: true, anchored: true });
    });
    test("a message that is a beginning of what went out is inside it, and agrees", () => {
      // «Merhaba, ben» is 2 away from all four words, and nothing away from the first two
      expect(against("Merhaba, ben")).toEqual({ head: "Merhaba, ben", distance: 2, inside: true, agrees: true, anchored: true });
      expect(against("Merhaba.")).toMatchObject({ distance: 3, inside: true, agrees: true });
      expect(against("")).toMatchObject({ head: "", distance: 4, inside: true, agrees: true, anchored: false });
      expect(against("…")).toMatchObject({ inside: true, agrees: true });
    });
    test("a message with more words than went out is never inside", () => {
      expect(against("Merhaba. Daire güzel.", ["merhaba", "ben"])).toMatchObject({ head: "Merhaba.", distance: 1, inside: false, agrees: false });
      // with no more words it can be, when a beginning of what went out is nearer than all of it
      expect(against("Merhaba. Daire", ["merhaba", "ben", "ev"])).toMatchObject({ head: "Merhaba.", distance: 2, inside: true, agrees: false });
    });
    test("a quarter of the words away agrees; just over a quarter does not", () => {
      // holds all: 1 of 4 words, then 1.5 of 4
      expect(against("Merhaba, ben ev bakıcısıyım. Yarın")).toMatchObject({ head: "Merhaba, ben ev bakıcısıyım.", distance: 1, inside: false, agrees: true });
      expect(against("Merhaba, bence ev bakıcısıyım. Yarın")).toMatchObject({ head: "Merhaba, bence ev bakıcısıyım.", distance: 1.5, inside: false, agrees: false });
      // is inside: half a word of the first 2, then half a word of the first 1
      expect(against("Merhaba, bence")).toMatchObject({ inside: true, agrees: true });
      expect(against("Merhabalar")).toMatchObject({ inside: true, agrees: false });
      // one revised word of 2 agrees; the only word, revised, does not
      expect(against("انا جاية بكرا", ["انا", "جاي"])).toMatchObject({ distance: 0.5, agrees: true });
      expect(against("Sahibi. Yarın", ["sahibiyim"])).toMatchObject({ distance: 0.5, agrees: false });
    });
    test("anchored: its first word is the first word that went out, as it was or revised", () => {
      expect(against("Merhaba. Daire çok güzel. Kira")).toMatchObject({ agrees: false, anchored: true });
      expect(against("Merhabalar. Daire çok güzel. Kira")).toMatchObject({ agrees: false, anchored: true });
      expect(against("Daire ben güzel. Kira ne")).toMatchObject({ agrees: false, anchored: false });
      // without the first word it does not agree, though only 1 of 4 words differs
      expect(against("Ben ev sahibiyim. Yarın")).toMatchObject({ distance: 1, inside: false, agrees: false, anchored: false });
      // inside what went out it need not begin alike
      expect(against("Ben ev sahibiyim.", ["merhaba", "ben", "ev", "sahibiyim", "yarın", "sabah", "gelin", "tamam"])).toMatchObject({ inside: true, agrees: true, anchored: false });
      // two letters are not a beginning alike
      expect(against("Evet. Yarın", ["ev", "sahibiyim"])).toMatchObject({ anchored: false });
    });
  });
});
