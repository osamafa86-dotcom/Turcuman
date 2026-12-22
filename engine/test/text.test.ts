import { normalizeForCompare, hasLetters, hasSpeech } from "../src/text/normalize.js";
import { SentenceChunker, sentenceSpans } from "../src/text/sentences.js";
import { MarkerStream, wrapFlag } from "../src/text/markers.js";

test("normalize: Arabic diacritics, tatweel, alef forms, punctuation", () => {
  expect(normalizeForCompare("نَعَم، ما زالَ للإيجار.", "ar")).toEqual(["نعم", "ما", "زال", "للايجار"]);
  expect(normalizeForCompare("طبعـــاً", "ar")).toEqual(["طبعا"]);
});
test("normalize: Turkish casing", () => {
  expect(normalizeForCompare("İKİNDİDEN Sonra, IŞIK!", "tr")).toEqual(["ikindiden", "sonra", "ışık"]);
});
test("hasLetters", () => {
  expect(hasLetters(" … ؟ 25 ")).toBe(false);
  expect(hasLetters("هم")).toBe(true);
});
test("hasSpeech: letters or digits in any script", () => {
  expect(hasSpeech("250.")).toBe(true);
  expect(hasSpeech("٢٥٠")).toBe(true);
  expect(hasSpeech("Tamam")).toBe(true);
  expect(hasSpeech("…")).toBe(false);
  expect(hasSpeech("")).toBe(false);
});
test("chunker cuts at sentence ends and merges short pieces", () => {
  const c = new SentenceChunker(12);
  expect(c.push("Evet, hâlâ kira")).toEqual([]);
  expect(c.push("lık. Aylık yirmi beş bin lira.")).toEqual(["Evet, hâlâ kiralık.", "Aylık yirmi beş bin lira."]);
  expect(c.flush()).toEqual([]);
  const d = new SentenceChunker(12);
  expect(d.push("Tabii. Beşte olur mu?")).toEqual(["Tabii. Beşte olur mu?"]);     // "Tabii." is under 12
  const e = new SentenceChunker(12);
  expect(e.push("نعم، ما زال للإيجار؟ خمسة")).toEqual(["نعم، ما زال للإيجار؟"]);
  expect(e.flush()).toEqual(["خمسة"]);
});
test("chunker does not cut inside numbers or abbreviations followed by no space", () => {
  expect(new SentenceChunker(12).push("Fiyat 25.000 lira oldu.")).toEqual(["Fiyat 25.000 lira oldu."]);
});
test("chunker waits on a mark right after a digit at the end of a push", () => {
  const c = new SentenceChunker(12);
  expect(c.push("Fiyat 25.")).toEqual([]);
  expect(c.push("000 lira oldu.")).toEqual(["Fiyat 25.000 lira oldu."]);
  const d = new SentenceChunker(12);
  expect(d.push("Toplam 25.")).toEqual([]);
  expect(d.flush()).toEqual(["Toplam 25."]);
  const e = new SentenceChunker(12);
  expect(e.push("Bir dakika bekleyin…")).toEqual(["Bir dakika bekleyin…"]);
  expect(e.push("")).toEqual([]);
  expect(e.flush()).toEqual([]);
});
test("wrapFlag", () => {
  expect(wrapFlag("ممكن أشوفه اليوم بعد القصر؟", { n: 0, start: 21, end: 26 })).toBe("ممكن أشوفه اليوم بعد ⟦القصر⟧؟");
});
test("wrapFlag rejects an invalid range", () => {
  expect(() => wrapFlag("abc", { n: 0, start: 2, end: 2 })).toThrow(RangeError);
  expect(() => wrapFlag("abc", { n: 0, start: 1, end: 9 })).toThrow(RangeError);
  expect(() => wrapFlag("abc", { n: 0, start: -1, end: 2 })).toThrow(RangeError);
});
test("markers: clean stream and offsets", () => {
  const m = new MarkerStream();
  const out = m.push("Bugün ⟦saray") + m.push("dan⟧ sonra görebilir miyim?");
  expect(out).toBe("Bugün saraydan sonra görebilir miyim?");
  expect(m.finish()).toEqual({ text: out, flags: [{ n: 0, start: 6, end: 14 }] });
});
test("markers: a delta that is only a marker", () => {
  const m = new MarkerStream();
  expect(m.push("⟦")).toBe("");
  expect(m.push("القصر")).toBe("القصر");
  expect(m.push("⟧")).toBe("");
  expect(m.finish()).toEqual({ text: "القصر", flags: [{ n: 0, start: 0, end: 5 }] });
});
test("markers: split marker, unbalanced, absent, nested", () => {
  for (const [parts, text] of [
    [["Bugün ⟦saraydan sonra"], "Bugün saraydan sonra"],
    [["Bugün saraydan⟧ sonra"], "Bugün saraydan sonra"],
    [["Bugün saraydan sonra"], "Bugün saraydan sonra"],
    [["a ⟦b ⟦c⟧ d⟧ e"], "a b c d e"],
  ] as const) {
    const m = new MarkerStream();
    const out = parts.map(p => m.push(p)).join("");
    expect(out).toBe(text);
    expect(out).not.toMatch(/[⟦⟧]/);
    expect(m.finish()).toEqual({ text, flags: [] });
  }
});
test("sentenceSpans gives each sentence's place in the text", () => {
  const t = "Tamam. Yarın saat 10.00'da gel!  Olur mu?";
  expect(sentenceSpans(t).map(s => t.slice(s.start, s.end))).toEqual(["Tamam.", "Yarın saat 10.00'da gel!", "Olur mu?"]);
  expect(sentenceSpans("no end mark")).toEqual([{ start: 0, end: 11 }]);
  expect(sentenceSpans("")).toEqual([]);
});
