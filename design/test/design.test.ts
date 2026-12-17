import tokens from "../tokens.json" with { type: "json" };
import strings from "../strings.json" with { type: "json" };
import { readdirSync, readFileSync, statSync } from "node:fs";

test("colours match the spec", () => {
  expect(Object.keys(tokens.color)).toHaveLength(20);
  expect(tokens.color["me/solid"]).toEqual({ porcelain: "#E4472B", ink: "#FF6A4D" });
  expect(tokens.color["guest/solid"]).toEqual({ porcelain: "#0FA596", ink: "#2FD0BD" });
  expect(tokens.color["flag/text"]).toEqual({ porcelain: "#8F5C07", ink: "#F5C674" });
  expect(tokens.color["surface/base"]).toEqual({ porcelain: "#F4F1E9", ink: "#0B1423" });
});
test("scale and type", () => {
  expect(tokens.space).toEqual([2, 4, 8, 12, 16, 20, 24, 32, 40, 48]);
  expect(tokens.radius).toEqual({ "8": 8, "12": 12, "16": 16, "20": 20, "28": 28, full: 999 });
  expect(tokens.type["Display/Live"]).toEqual({ weight: 500, size: 28, line: 44 });
  expect(Object.keys(tokens.type)).toHaveLength(10);
});
test("strings", () => {
  for (const k of ["status.listening", "status.translating", "status.reading", "status.paused",
    "status.offline", "status.ended", "status.limit", "a11y.replay", "idle.title", "idle.body", "ptt.hold", "ptt.release"])
    for (const l of ["ar", "tr", "en"]) expect(strings[k][l], `${k}.${l}`).toBeTruthy();
  expect(strings["welcome.title"].ar).toBe("حديث واحد بلغتين");
  expect(strings["fix.correct"].ar).toBe("الكلمة صحيحة");
  expect(strings["idle.body"].ar).toContain("{guestLanguage}");
});
test("client copy added for the apps", () => {
  const all: Record<string, Record<string, string>> = strings;
  const added: Record<string, Record<string, string>> = {
    "app.name": { ar: "ترجمان" },
    "status.ended": { ar: "انقطع الاتصال. المس للمحاولة من جديد.", tr: "Bağlantı kesildi. Yeniden denemek için dokunun.", en: "Disconnected. Tap to try again." },
    "status.limit": { ar: "انتهى وقت الترجمة المتاح لهذا اليوم.", tr: "Bugünkü çeviri süresi doldu.", en: "Today's translation time is used up." },
    "settings.voice.clear": { ar: "واضح" },
    "settings.voice.womanCalm": { ar: "امرأة هادئة" },
    "settings.voice.womanClear": { ar: "امرأة واضحة" },
    "settings.voice.manCalm": { ar: "رجل هادئ" },
    "settings.voice.manClear": { ar: "رجل واضح" },
    "settings.voice.sample": { ar: "مرحباً، ستسمع الترجمة بهذا الصوت.", tr: "Merhaba, çeviriyi bu sesle duyacaksınız.", en: "Hello, you will hear the translation in this voice." },
    "settings.rate.slow": { ar: "بطيئة" },
    "settings.rate.fast": { ar: "سريعة" },
    "settings.deleteAll.title": { ar: "حذف كل المحادثات؟" },
    "settings.deleteAll.body": { ar: "تُحذف كل المحادثات المحفوظة على هذا الهاتف، ولا يمكن استرجاعها." },
    "settings.deleteAll.confirm": { ar: "حذف" },
    "settings.deleteAll.cancel": { ar: "إلغاء" },
    "mic.openSettings": { ar: "فتح الإعدادات" },
    "a11y.pause": { ar: "إيقاف مؤقت" },
    "a11y.resume": { ar: "متابعة الاستماع" },
    "a11y.layout.toHandheld": { ar: "التبديل إلى وضع الهاتف في اليد" },
    "a11y.layout.toFacing": { ar: "التبديل إلى وضع المواجهة" },
    "a11y.replay": { ar: "إعادة نطق الترجمة", tr: "Çeviriyi yeniden dinle", en: "Play the translation again" },
    "a11y.delete": { ar: "حذف المحادثة" },
    "a11y.share": { ar: "مشاركة النص" },
    "a11y.back": { ar: "رجوع" },
    "a11y.close": { ar: "إغلاق" },
    "a11y.speaker.me": { ar: "أنا" },
    "a11y.speaker.guest": { ar: "الضيف" },
    "a11y.fix": { ar: "تصحيح كلمة غير مؤكَّدة" },
    "a11y.fix.confirm": { ar: "تأكيد الكلمة" },
    "languages.guest.title": { tr: "Konuştuğunuz dil", en: "The language you speak" },
    "languages.more": { ar: "لغات أخرى تُضاف قريباً.", tr: "Yakında başka diller de eklenecek.", en: "More languages are coming soon." },
  };
  expect(Object.keys(all)).toHaveLength(80);
  for (const [k, v] of Object.entries(added)) expect(all[k], k).toEqual(v);
  for (const [k, v] of Object.entries(all))
    for (const t of Object.values(v)) expect(t.includes("†"), k).toBe(false);
});
test("B10: the guest heading on the mine-language screen is languages.mine.guestHeading", () => {
  const all: Record<string, Record<string, string>> = strings;
  expect(all["languages.mine.guestHeading"]).toEqual({ ar: "ضيفي يتكلّم" });
  expect(Object.keys(all)).not.toContain("languages.mine.guest");
});
test("icons and references", () => {
  const icons = readdirSync(new URL("../icons/", import.meta.url));
  expect(icons).toHaveLength(25);
  for (const f of icons)
    expect(readFileSync(new URL(`../icons/${f}`, import.meta.url), "utf8")).toMatch(/viewBox="0 0 24 24"/);
  expect(readdirSync(new URL("../reference/ios/", import.meta.url))).toHaveLength(13);
  expect(readdirSync(new URL("../reference/android/", import.meta.url))).toHaveLength(3);
  expect(statSync(new URL("../brand/app-icon.svg", import.meta.url)).size).toBeGreaterThan(200);
});
