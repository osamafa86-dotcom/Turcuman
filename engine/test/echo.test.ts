import { beforeEach, describe, expect, test } from "vitest";
import { EchoGuard } from "../src/echo/guard.js";
import type { Lang } from "../src/protocol.js";

const clock = { t: 1_000_000 };
beforeEach(() => {
  clock.t = 1_000_000;
});
const guard = () => new EchoGuard({ threshold: 0.72, tailMs: 600, now: () => clock.t });
/** audio.start and audio.end of `text` at the current time, with `audioMs` of audio. */
const said = (g: EchoGuard, id: string, text: string, audioMs: number, lang: Lang = "tr"): void => {
  g.speaking(id, lang, text);
  g.spoke(id, audioMs);
};
/** The utterance is heard as opening now. */
const heardNow = (g: EchoGuard, text: string, lang: Lang = "tr"): boolean => g.isEcho(lang, text, clock.t);

const T = "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.";

test("recogniser variants of the spoken text are echo while it plays", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  g.playback("u2", "started");
  for (const heard of [
    "evet hala kiralık",
    "Aylık yirmi beş bin lira",
    "hâlâ kiralık aylık yirmi beş bin",
    "AYLIK YİRMİ BEŞ BİN LİRA.",
  ])
    expect(heardNow(g, heard), heard).toBe(true);
});

test("a real reply in the same language is not echo", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  g.playback("u2", "started");
  expect(heardNow(g, "Peki, depozito ne kadar?")).toBe(false);
  clock.t += 2500; // past the time in which a first word alone is taken for the app's own
  expect(heardNow(g, "Evet")).toBe(false); // one word that is only part of a longer translation
  expect(heardNow(g, "نعم ما زال للإيجار", "ar")).toBe(false); // other language
});

test("window: 600 ms tail after playback ended, then closed", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  g.playback("u2", "started");
  g.playback("u2", "ended");
  clock.t += 599;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
});

test("without playback reports the window is the audio duration plus the tail", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  clock.t += 3599;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
});

test("without reports the window runs from audio.start; audio sent slower than it plays keeps it open until audio.end", () => {
  const g = guard();
  g.speaking("u2", "tr", T);
  const start = clock.t;
  clock.t += 5000; // audio.end comes 5 s after audio.start, for 3 s of audio
  g.spoke("u2", 3000);
  expect(g.isEcho("tr", "aylık yirmi beş bin lira", start - 1)).toBe(false); // opened before the audio started
  expect(g.isEcho("tr", "aylık yirmi beş bin lira", start)).toBe(true);
  clock.t += 599;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 1;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
});

test("the window is open from audio.start, before audio.end has come", () => {
  const g = guard();
  g.speaking("u2", "tr", T);
  clock.t += 60_000; // still sending audio
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
});

test("R37: the time the utterance opened is tested, not the time it is checked", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  g.playback("u2", "started");
  clock.t += 1000;
  const opened = clock.t; // the echo begins while u2 plays
  clock.t += 1000;
  g.playback("u2", "ended");
  clock.t += 1500; // its final comes after endpointing silence and the network
  expect(g.isEcho("tr", "aylık yirmi beş bin lira", opened)).toBe(true);
  // an utterance that opened after the window closed is not echo, though the window is still remembered
  expect(g.isEcho("tr", "aylık yirmi beş bin lira", clock.t)).toBe(false);
});

test("R37: closed windows are kept 45 s past their end, then forgotten", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  g.playback("u2", "started");
  const opened = clock.t;
  g.playback("u2", "ended");
  clock.t += 600 + 44_999;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira", opened)).toBe(true);
  clock.t += 1;
  expect(g.isEcho("tr", "aylık yirmi beş bin lira", opened)).toBe(false);
});

test("a late playback started for a remembered window opens it again until ended", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  clock.t += 3600 + 2000; // closed 2 s ago, still remembered
  g.playback("u2", "started"); // the client played it late
  clock.t += 30_000;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
  g.playback("u2", "ended");
  clock.t += 600;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
});

test("playback started before audio.end keeps the window open with no end", () => {
  const g = guard();
  g.speaking("u2", "tr", T);
  g.playback("u2", "started");
  g.spoke("u2", 3000);
  clock.t += 60_000; // far beyond audioMs + tail, but playback never ended
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
  g.playback("u2", "ended");
  clock.t += 599;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
});

test("playback started and ended before audio.end apply both", () => {
  const g = guard();
  g.speaking("u2", "tr", T);
  g.playback("u2", "started");
  g.playback("u2", "ended");
  g.spoke("u2", 3000);
  clock.t += 599;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
});

test("a playback report for an id that never spoke is never echo", () => {
  const g = guard();
  g.playback("ghost", "started");
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
  g.speaking("ghost", "tr", "başka bir şey söyledim burada");
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
});

test("speaking the same id again replaces its text and forgets its old reports", () => {
  const g = guard();
  said(g, "u1", "Bugün saraydan sonra görebilir miyim?", 2000);
  g.playback("u1", "started");
  g.playback("u1", "ended");
  clock.t += 1000; // after a fix, u1 is spoken again
  said(g, "u1", "Bugün ikindiden sonra görebilir miyim?", 2000);
  expect(heardNow(g, "ikindiden sonra görebilir miyim")).toBe(true);
  clock.t += 2599;
  expect(heardNow(g, "ikindiden sonra görebilir miyim")).toBe(true); // its own no-report window, not the old ended + tail
});

test("two entries: only the one whose window is open matches", () => {
  const g = guard();
  said(g, "a", "Aylık yirmi beş bin lira", 1000);
  clock.t += 5000; // a is closed (ends at +1600)
  said(g, "b", "Depozito iki aylık kira tutarında", 1000);
  expect(heardNow(g, "aylık yirmi beş bin lira")).toBe(false);
  expect(heardNow(g, "depozito iki aylık kira")).toBe(true);
});

test("R38: fewer than three heard words are echo only when they match the whole translation or its last sentence", () => {
  // Without the first-and-last-words rule, which would take several of these (see "fragments of a spoken text").
  const guard = () => new EchoGuard({ threshold: 0.72, tailMs: 600, now: () => clock.t, fragments: false });
  const g = guard();
  said(g, "u1", "Evet, tamam.", 1000);
  expect(heardNow(g, "evet tamam")).toBe(true); // two words equal to the whole translation
  expect(heardNow(g, "tamam")).toBe(false); // one word that is only part of it

  const n = guard();
  said(n, "u2", "نعم", 500, "ar");
  expect(heardNow(n, "نعم", "ar")).toBe(true); // a one-word translation heard back

  const s = guard();
  said(s, "u3", "Anladım, teşekkürler. Evet.", 2000);
  expect(heardNow(s, "Evet")).toBe(true); // one word equal to the last sentence
  expect(heardNow(s, "anladım")).toBe(false); // the first sentence is longer than the one word heard
  expect(heardNow(s, "teşekkürler evet")).toBe(false); // a run that is neither the whole nor the last sentence

  const l = guard();
  said(l, "u4", "Evet tamam olur", 1000);
  expect(heardNow(l, "evet tamam")).toBe(false); // 2 of 3 words: 0.67 over the whole text
});

test("word-reordered text is not echo", () => {
  const g = guard();
  said(g, "u2", "Aylık yirmi beş bin lira", 3000);
  // Heard is the spoken words reversed. Best window is the whole text; the
  // reversal keeps only the middle word ("beş") aligned, so word edit
  // distance is 4 over max length 5: ratio 1 - 4/5 = 0.2, far below 0.72.
  expect(heardNow(g, "lira bin beş yirmi aylık")).toBe(false);
});

test("one letter off in a word of five letters or more still counts", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  // "kiralik" is one edit from "kiralık". Exact matching alone would give
  // 2/3 = 0.67 < 0.72; with the one-edit rule the ratio is 1.0.
  expect(heardNow(g, "kiralik aylık yirmi")).toBe(true);
});

test("short words are not fuzzy-matched", () => {
  const g = guard();
  said(g, "u2", "bir iki üç dört", 3000);
  // "bin"/"bir", "iko"/"iki", "uç"... all under five letters: no fuzzy match.
  expect(heardNow(g, "bin iko üz")).toBe(false);
});

test("performance: 80 spoken words against 40 heard words stays fast", () => {
  const word = (i: number) => `kelime${String.fromCharCode(97 + (i % 26))}${i}x`;
  const spoken = Array.from({ length: 80 }, (_, i) => word(i)).join(" ");
  const heard = Array.from({ length: 40 }, (_, i) => word(i + 100)).join(" ");
  const g = guard();
  said(g, "p", spoken, 30_000);
  heardNow(g, heard); // warm up
  const t0 = performance.now();
  for (let k = 0; k < 5; k++) expect(heardNow(g, heard)).toBe(false);
  expect((performance.now() - t0) / 5).toBeLessThan(50);
});

const TIME = "Tamam, yarın saat onda sendeyim inşallah.";
const slice = (g: EchoGuard, text: string, lang: Lang = "tr"): string => {
  const r = g.trim(lang, text, clock.t);
  return text.slice(r.start, r.end);
};

test("a time written in digits is still echo", () => {
  const g = guard();
  said(g, "u2", TIME, 3000);
  g.playback("u2", "started");
  expect(heardNow(g, "Tamam, yarın saat 10.00'da sendeyim inşallah.")).toBe(true);
});

test("digits do not make a different sentence echo", () => {
  const g = guard();
  said(g, "u2", TIME, 3000);
  g.playback("u2", "started");
  expect(heardNow(g, "Yarın saat 10.00'da toplantım var, gelemem.")).toBe(false);
});

test("echo at the start is cut off and the reply stays", () => {
  const g = guard();
  said(g, "u2", TIME, 3000);
  g.playback("u2", "started");
  expect(slice(g, `${TIME} Faturayı bu hafta ödemeniz gerekiyor.`)).toBe("Faturayı bu hafta ödemeniz gerekiyor.");
});

test("echo at the end is cut off", () => {
  const g = guard();
  said(g, "u2", TIME, 3000);
  g.playback("u2", "started");
  expect(slice(g, `Faturayı bu hafta ödemeniz gerekiyor. ${TIME}`)).toBe("Faturayı bu hafta ödemeniz gerekiyor.");
});

test("only the end of the spoken text came back, then the reply", () => {
  const g = guard();
  said(g, "u2", "حسناً، سأكون عندك غداً الساعة العاشرة إن شاء الله.", 3000, "ar");
  g.playback("u2", "started");
  expect(slice(g, "عندك غداً الساعة العاشرة إن شاء الله. طيب، بستناك.", "ar")).toBe("طيب، بستناك.");
});

test("a short sentence at the edge is cut only when it is the whole spoken text or its last sentence", () => {
  const a = guard();
  said(a, "u2", "Tamam.", 1000);
  a.playback("u2", "started");
  expect(slice(a, "Tamam. Peki, yarın görüşürüz.")).toBe("Peki, yarın görüşürüz.");
  const b = guard();
  said(b, "u2", "Tamam, yarın saat onda sendeyim.", 2000);
  b.playback("u2", "started");
  clock.t += 2500; // later than this the first word of a spoken text is not taken for its echo
  const t = "Tamam. Peki, yarın görüşürüz.";
  expect(slice(b, t)).toBe(t);
});

test("a text with no echo, and a text outside the window, are kept whole", () => {
  const g = guard();
  const t = `${TIME} Faturayı bu hafta ödemeniz gerekiyor.`;
  expect(g.trim("tr", t, clock.t)).toEqual({ start: 0, end: t.length }); // nothing spoken
  said(g, "u2", TIME, 3000);
  g.playback("u2", "started");
  const u = "Faturayı bu hafta ödemeniz gerekiyor. Peki, ne zaman ödeyelim?";
  expect(g.trim("tr", u, clock.t)).toEqual({ start: 0, end: u.length });
  expect(g.trim("tr", t, clock.t - 10_000)).toEqual({ start: 0, end: t.length }); // opened before the window
});

test("all echo gives an empty range, and isEcho agrees", () => {
  const g = guard();
  said(g, "u2", T, 3000);
  g.playback("u2", "started");
  const r = g.trim("tr", "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", clock.t);
  expect(r.start).toBe(r.end);
  expect(heardNow(g, "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.")).toBe(true);
});

test("playing is true inside any window, whatever the language", () => {
  const g = guard();
  expect(g.playing(clock.t)).toBe(false);
  g.speaking("u1", "tr", T);
  expect(g.playing(clock.t)).toBe(true); // audio is still being sent
  g.spoke("u1", 3000);
  expect(g.playing(clock.t + 2000)).toBe(true);
  expect(g.playing(clock.t - 1)).toBe(false); // before the window opened
  expect(g.playing(clock.t + 3000 + 600)).toBe(false); // the tail is over
  const a = guard();
  said(a, "u2", "نعم، ما زال للإيجار", 1000, "ar");
  expect(a.playing(clock.t + 500)).toBe(true);
});

const playing = (text: string, lang: Lang = "tr", ms = 3000): EchoGuard => {
  const g = guard();
  said(g, "u2", text, ms, lang);
  g.playback("u2", "started");
  return g;
};

test("a turn that ends long after the window closed is still trimmed", () => {
  const g = playing(TIME);
  const opened = clock.t;
  g.playback("u2", "ended");
  clock.t += 20_000 + 600;
  const t = `${TIME} Faturayı bu hafta ödemeniz gerekiyor.`;
  const r = g.trim("tr", t, opened);
  expect(t.slice(r.start, r.end)).toBe("Faturayı bu hafta ödemeniz gerekiyor.");
});

test("a number is never the echo of a word", () => {
  const a = playing("Kaç?", "tr", 500);
  const t = "250. Aylık.";
  expect(a.trim("tr", t, clock.t)).toEqual({ start: 0, end: t.length });
  const b = playing("Tamam.", "tr", 500);
  expect(heardNow(b, "250.")).toBe(false);
});

const translated = (text: string, source: string, trim = true): EchoGuard => {
  const g = new EchoGuard({ threshold: 0.72, tailMs: 600, now: () => clock.t, trim });
  g.speaking("u1", "tr", text, source);
  g.spoke("u1", 3000);
  return g;
};

test("a number the app is saying is echo, another number is not", () => {
  for (const trim of [true, false]) {
    const a = translated("250.", "250.", trim);
    expect(heardNow(a, "250.", "ar")).toBe(true);
    expect(heardNow(a, "250.", "tr")).toBe(true);
    expect(heardNow(a, "300.")).toBe(false);
    expect(heardNow(a, "٢٥٠")).toBe(true);
    expect(heardNow(translated("İki yüz elli lira.", "250 ليرة", trim), "250.")).toBe(true);
    expect(heardNow(translated("Tamam.", "تمام.", trim), "250.")).toBe(false);
  }
});

test("one number among the several the app is saying is echo, another number is not", () => {
  for (const trim of [true, false]) {
    const g = translated("Kira 250, depozito 500.", "الإيجار ٢٥٠ والتأمين ٥٠٠.", trim);
    expect(heardNow(g, "500.")).toBe(true);
    expect(heardNow(g, "250.")).toBe(true);
    expect(heardNow(g, "250.", "ar")).toBe(true);
    expect(heardNow(g, "300.")).toBe(false);
    // all of them joined, as before; a part of a number, or two numbers that are not all of them, is not one of them
    expect(heardNow(g, "250 500.")).toBe(true);
    expect(heardNow(g, "50.")).toBe(false);
    expect(heardNow(translated("250, 500 ve 750 lira.", "", trim), "250 500.")).toBe(false);
  }
  // a number of the source alone, and a number written with a point or a comma inside it
  const source = translated("Yirmi beş bin lira, depozito elli bin.", "الإيجار 25.000 والتأمين 50,000.");
  expect(heardNow(source, "25000.")).toBe(true);
  expect(heardNow(source, "50.000")).toBe(true);
  expect(heardNow(source, "000.")).toBe(false);
  expect(heardNow(source, "25.")).toBe(false);
});

test("a spoken number does not make a one-word reply an echo", () => {
  const g = translated("250.", "250.");
  expect(heardNow(g, "Tamam.")).toBe(false);
  const t = "250. Aylık.";
  expect(g.trim("tr", t, clock.t)).toEqual({ start: 0, end: t.length });
});

test("a short real sentence beside the echo is kept", () => {
  const g = playing(TIME);
  expect(slice(g, `${TIME} Hayır. O saatte evde değilim.`)).toBe("Hayır. O saatte evde değilim.");
});

test("an echo then a one-word reply keeps the reply", () => {
  const g = playing(TIME);
  expect(slice(g, `${TIME} Hayır.`)).toBe("Hayır.");
});

test("a real sentence before the echo keeps the whole text", () => {
  const g = playing(TIME);
  const t = `Bir dakika. ${TIME} Faturayı bu hafta ödemeniz gerekiyor.`;
  expect(g.trim("tr", t, clock.t)).toEqual({ start: 0, end: t.length });
});

test("echo at the end of a turn that began before the app spoke is cut off", () => {
  const X = "حسناً، سأكون عندك غداً الساعة العاشرة إن شاء الله.";
  const g = guard();
  const t0 = clock.t;
  clock.t += 2000;
  said(g, "u2", X, 8000, "ar");
  g.playback("u2", "started");
  clock.t += 6000;
  const t = `سؤال ثاني، قديش التأمين؟ ${X}`;
  const r = g.trim("ar", t, t0);
  expect(t.slice(r.start, r.end)).toBe("سؤال ثاني، قديش التأمين؟");
  const own = "سؤال ثاني، قديش التأمين؟";
  expect(g.trim("ar", own, t0)).toEqual({ start: 0, end: own.length });
});

test("a one-sentence turn that began before the app spoke is never tested", () => {
  const X = "حسناً، سأكون عندك غداً الساعة العاشرة إن شاء الله.";
  const g = guard();
  const t0 = clock.t;
  clock.t += 2000;
  said(g, "u2", X, 8000, "ar");
  g.playback("u2", "started");
  clock.t += 6000;
  expect(g.isEcho("ar", X, t0)).toBe(false);
});

test("with trimming off a text is kept whole unless all of it is echo", () => {
  const g = new EchoGuard({ threshold: 0.72, tailMs: 600, now: () => clock.t, trim: false });
  said(g, "u2", TIME, 3000);
  g.playback("u2", "started");
  const t = `${TIME} Faturayı bu hafta ödemeniz gerekiyor.`;
  expect(g.trim("tr", t, clock.t)).toEqual({ start: 0, end: t.length });
  expect(g.trim("tr", TIME, clock.t)).toEqual({ start: 0, end: 0 });
  expect(heardNow(g, "Tamam, yarın saat 10.00'da sendeyim inşallah.")).toBe(true);
});

describe("fragments of a spoken text", () => {
  const SPOKEN = "Yarın sabah saat onda sizi bekliyorum.";
  const T0 = 1_000_000;
  /** Moves the clock to `ms` after T0. */
  const at = (ms: number): void => {
    clock.t = T0 + ms;
  };
  /** `text` spoken with playback started at 1000 and, unless `endedAt` is null, ended at `endedAt`. */
  const played = (text: string, endedAt: number | null = 4000, g = guard()): EchoGuard => {
    at(1000);
    said(g, "u1", text, 3000);
    g.playback("u1", "started");
    if (endedAt !== null) {
      at(endedAt);
      g.playback("u1", "ended");
    }
    return g;
  };
  /** Is `text`, opened `openedAt` ms after T0 and checked at `now`, echo? */
  const echo = (g: EchoGuard, text: string, openedAt: number, now = 4800, lang: Lang = "tr"): boolean => {
    at(now);
    return g.isEcho(lang, text, T0 + openedAt);
  };

  test.each([
    ["Bekliyorum.", 3900], // the last word
    ["Sizi bekliyorum.", 4300], // the last two, opened inside the 600 ms tail
    ["Yarın.", 1600], // the first word
    ["Yarın sabah.", 2000], // the first two
  ])("«%s» opened at %i is echo", (heard, openedAt) => {
    expect(echo(played(SPOKEN), heard, openedAt)).toBe(true);
  });

  test.each([
    ["Yarın.", 4200], // first word, heard after the app finished speaking
    ["Yarın.", 3700], // first word, 2700 ms after the window began
    ["Bekliyorum.", 1200], // last word, 2800 ms before the end
    ["Sabah.", 2000], // a middle word
    ["Tamam.", 3900], // not said at all
    ["Bekliyorum.", 4700], // after the window closed
  ])("«%s» opened at %i is not echo", (heard, openedAt) => {
    expect(echo(played(SPOKEN), heard, openedAt)).toBe(false);
  });

  test("a fragment in another language is not echo", () => {
    expect(echo(played(SPOKEN), "Bekliyorum.", 3900, 4800, "ar")).toBe(false);
  });

  test("while the end is unknown the head is echo and the tail is not", () => {
    const g = played(SPOKEN, null);
    expect(echo(g, "Bekliyorum.", 3900, 4100)).toBe(false);
    expect(echo(g, "Yarın.", 1600, 2600)).toBe(true);
  });

  test("without playback reports the app finished when the audio's duration was over", () => {
    const g = guard();
    at(1000);
    g.speaking("u1", "tr", SPOKEN);
    at(1400);
    g.spoke("u1", 3000);
    expect(echo(g, "Bekliyorum.", 3900, 4900)).toBe(true);
  });

  test("the app's first word, said by a person after the app finished, is a real reply; its last word is echo", () => {
    const g = played("Merhaba, nasılsınız?", 2600);
    expect(echo(g, "Merhaba.", 2900)).toBe(false);
    expect(echo(g, "Nasılsınız?", 2900)).toBe(true);
  });

  test("a fragment in a sentence of its own is cut off a longer text", () => {
    const g = played(SPOKEN);
    at(4800);
    const heard = "Bekliyorum. Tamam, geliyorum.";
    const r = g.trim("tr", heard, T0 + 3900);
    expect(heard.slice(r.start, r.end)).toBe("Tamam, geliyorum.");
  });

  const LONG = "Tamam, yarın saat onda geliyorum.";

  test("a turn that began before the app spoke keeps a first word said at its end, and so does a piece of it", () => {
    const g = played(LONG, 9000);
    at(30_000);
    const turn = "Kapıyı açık bırakır mısın? Tamam.";
    expect(g.trim("tr", turn, T0 + 500)).toEqual({ start: 0, end: turn.length });
    expect(g.trim("tr", "Tamam.", T0 + 500, { piece: true })).toEqual({ start: 0, end: "Tamam.".length });
  });

  test("a turn that opened inside the window is still judged by the first word", () => {
    expect(echo(played(LONG, 9000), "Tamam.", 1200, 30_000)).toBe(true);
  });

  test("a skipped word is not a fragment", () => {
    expect(echo(played(SPOKEN), "Yarın saat.", 1600)).toBe(false);
  });

  test("a spoken text shorter than the heard run is left to the whole-text rule", () => {
    const off = new EchoGuard({ threshold: 0.72, tailMs: 600, now: () => clock.t, fragments: false });
    const without = echo(played("Tamam.", 4000, off), "Tamam tamam.", 1600);
    expect(echo(played("Tamam."), "Tamam tamam.", 1600)).toBe(without);
  });

  test("the last word counts from exactly 2.5 s before the end", () => {
    expect(echo(played(SPOKEN), "Bekliyorum.", 1500)).toBe(true);
    expect(echo(played(SPOKEN), "Bekliyorum.", 1499)).toBe(false);
  });

  test("a first word in a sentence of its own is cut off the start of a longer text", () => {
    const g = played(SPOKEN);
    at(4800);
    const heard = "Yarın. Tamam, geliyorum.";
    const r = g.trim("tr", heard, T0 + 1600);
    expect(heard.slice(r.start, r.end)).toBe("Tamam, geliyorum.");
  });

  test("with fragments off a tail word is kept", () => {
    const g = new EchoGuard({ threshold: 0.72, tailMs: 600, now: () => clock.t, fragments: false });
    expect(echo(played(SPOKEN, 4000, g), "Bekliyorum.", 3900)).toBe(false);
  });

  test("a run with a number in it is not a fragment, for heard digits equal any spoken word", () => {
    const Q = "Bu dairenin kirası kaç lira?";
    expect(echo(played(Q), "1000 lira.", 3500)).toBe(false);
    expect(echo(played(Q), "Kaç lira?", 3500)).toBe(true);
    expect(echo(played(Q), "1 dairenin.", 1200)).toBe(false); // nor at the head
  });

  test("a number alone is left to the digit rule", () => {
    // A whole text of digits never reaches the fragment rule: it is echo here because 10 is a number the app said,
    // even opened long after the head limit and before the end is known.
    expect(echo(played("Saat 10.", null), "10.", 3900, 4100)).toBe(true);
  });
});
