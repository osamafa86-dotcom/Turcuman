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
    "status.offline", "idle.title", "idle.body", "ptt.hold", "ptt.release"])
    for (const l of ["ar", "tr", "en"]) expect(strings[k][l], `${k}.${l}`).toBeTruthy();
  expect(strings["welcome.title"].ar).toBe("حديث واحد بلغتين");
  expect(strings["fix.correct"].ar).toBe("الكلمة صحيحة");
  expect(strings["idle.body"].ar).toContain("{guestLanguage}");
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
