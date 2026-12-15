import { beforeEach, expect, test } from "vitest";
import { EchoGuard } from "../src/echo/guard.js";

const clock = { t: 1_000_000 };
beforeEach(() => {
  clock.t = 1_000_000;
});
const guard = () => new EchoGuard({ threshold: 0.72, tailMs: 600, now: () => clock.t });

const T = "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.";

test("recogniser variants of the spoken text are echo while it plays", () => {
  const g = guard();
  g.spoke("u2", "tr", T, 3000);
  g.playback("u2", "started");
  for (const heard of [
    "evet hala kiralık",
    "Aylık yirmi beş bin lira",
    "hâlâ kiralık aylık yirmi beş bin",
    "AYLIK YİRMİ BEŞ BİN LİRA.",
  ])
    expect(g.isEcho("tr", heard), heard).toBe(true);
});

test("a real reply in the same language is not echo", () => {
  const g = guard();
  g.spoke("u2", "tr", T, 3000);
  g.playback("u2", "started");
  expect(g.isEcho("tr", "Peki, depozito ne kadar?")).toBe(false);
  expect(g.isEcho("tr", "Evet")).toBe(false); // under three words never counts as echo
  expect(g.isEcho("ar", "نعم ما زال للإيجار")).toBe(false); // other language
});

test("window: 600 ms tail after playback ended, then closed", () => {
  const g = guard();
  g.spoke("u2", "tr", T, 3000);
  g.playback("u2", "started");
  g.playback("u2", "ended");
  clock.t += 599;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
});

test("without playback reports the window is the audio duration plus the tail", () => {
  const g = guard();
  g.spoke("u2", "tr", T, 3000);
  clock.t += 3599;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
});

test("playback started arriving before spoke still opens the window with no end", () => {
  const g = guard();
  g.playback("u2", "started");
  g.spoke("u2", "tr", T, 3000);
  clock.t += 60_000; // far beyond audioMs + tail, but playback never ended
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(true);
  g.playback("u2", "ended");
  clock.t += 599;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
});

test("playback started and ended before spoke applies both", () => {
  const g = guard();
  g.playback("u2", "started");
  g.playback("u2", "ended");
  g.spoke("u2", "tr", T, 3000);
  clock.t += 599;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
});

test("a playback report for an id that never spoke is never echo", () => {
  const g = guard();
  g.playback("ghost", "started");
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
});

test("two entries: only the one whose window is open matches", () => {
  const g = guard();
  g.spoke("a", "tr", "Aylık yirmi beş bin lira", 1000);
  clock.t += 5000; // a is closed (ends at +1600)
  g.spoke("b", "tr", "Depozito iki aylık kira tutarında", 1000);
  expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
  expect(g.isEcho("tr", "depozito iki aylık kira")).toBe(true);
});

test("word-reordered text is not echo", () => {
  const g = guard();
  g.spoke("u2", "tr", "Aylık yirmi beş bin lira", 3000);
  // Heard is the spoken words reversed. Best window is the whole text; the
  // reversal keeps only the middle word ("beş") aligned, so word edit
  // distance is 4 over max length 5: ratio 1 - 4/5 = 0.2, far below 0.72.
  expect(g.isEcho("tr", "lira bin beş yirmi aylık")).toBe(false);
});

test("one letter off in a word of five letters or more still counts", () => {
  const g = guard();
  g.spoke("u2", "tr", T, 3000);
  // "kiralik" is one edit from "kiralık". Exact matching alone would give
  // 2/3 = 0.67 < 0.72; with the one-edit rule the ratio is 1.0.
  expect(g.isEcho("tr", "kiralik aylık yirmi")).toBe(true);
});

test("short words are not fuzzy-matched", () => {
  const g = guard();
  g.spoke("u2", "tr", "bir iki üç dört", 3000);
  // "bin"/"bir", "iko"/"iki", "uç"... all under five letters: no fuzzy match.
  expect(g.isEcho("tr", "bin iko üz")).toBe(false);
});

test("performance: 80 spoken words against 40 heard words stays fast", () => {
  const word = (i: number) => `kelime${String.fromCharCode(97 + (i % 26))}${i}x`;
  const spoken = Array.from({ length: 80 }, (_, i) => word(i)).join(" ");
  const heard = Array.from({ length: 40 }, (_, i) => word(i + 100)).join(" ");
  const g = guard();
  g.spoke("p", "tr", spoken, 30_000);
  g.isEcho("tr", heard); // warm up
  const t0 = performance.now();
  for (let k = 0; k < 5; k++) expect(g.isEcho("tr", heard)).toBe(false);
  expect((performance.now() - t0) / 5).toBeLessThan(50);
});
