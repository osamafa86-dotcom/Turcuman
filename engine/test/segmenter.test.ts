import { describe, expect, test } from "vitest";
import { sentHead, wordsOf } from "../src/segment/early.js";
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

    test("a partial that lost its head keeps its new sentences", () => {
      const s = sentOne();
      const rest = "Daire çok güzel. Kira ne kadar? Tamam peki";
      const out = at(s, 1400, rest);
      expect(out).toEqual([{ kind: "partial", id: "u2", who: "guest", lang: "tr", text: rest }]);
      out.push(...at(s, 1800, rest), ...at(s, 2400, rest));
      expect(out.slice(1)).toMatchObject([
        { kind: "final", id: "u2", text: "Daire çok güzel. Kira ne kadar?", early: true }, { kind: "partial", id: "u3", text: "Tamam peki" }]);
      const last = commit(s, 3000, `${FIRST} ${rest}.`);
      expect(last).toMatchObject([{ kind: "final", id: "u3", text: "Tamam peki." }]);
      expect([...out, ...last].filter(e => e.kind === "final" && e.text.includes("Daire çok güzel."))).toHaveLength(1);
    });

    test("a partial that lost its head and shares a word with what went out keeps its sentences", () => {
      const s = sentOne();
      const rest = "Daire ben güzel. Kira ne kadar? Tamam peki";
      const out = [...at(s, 1400, rest), ...at(s, 1800, rest), ...at(s, 2400, rest)];
      expect(out).toMatchObject([
        { kind: "partial", id: "u2", text: rest },
        { kind: "final", id: "u2", text: "Daire ben güzel. Kira ne kadar?", early: true }, { kind: "partial", id: "u3", text: "Tamam peki" }]);
      expect(commit(s, 3000, `${FIRST} ${rest}.`)).toMatchObject([{ kind: "final", id: "u3", text: "Tamam peki." }]);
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
  });

  describe("sentHead: how much of a message has gone out already", () => {
    const head = (text: string, sent: string[], of: "partial" | "commit" = "partial") => {
      const toks = text.split(" ").map((w, i) => ({ text: i === 0 ? w : ` ${w}` }));
      return toks.slice(0, sentHead(toks, sent, "tr", of)).map(t => t.text).join("");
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
      expect(head("Merhaba, ben", sent)).toBe("Merhaba, ben"); // a partial that begins alike loses it at any distance
    });
    test("a partial that begins with another word is left whole, whatever it has in common", () => {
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
  });
});
