import { readdirSync, readFileSync } from "node:fs";
import { parseClientMsg, encodeServerMsg, serverMsgSchema, ProtocolError, voiceKind, VOICE_KINDS } from "../src/protocol.js";

const dir = new URL("../../protocol/fixtures/", import.meta.url);
const lines = readdirSync(dir).filter(f => f.endsWith(".jsonl")).flatMap(f =>
  readFileSync(new URL(f, dir), "utf8").trim().split("\n").map(l => ({ f, ...JSON.parse(l) })));

test("there are seven fixtures", () => {
  expect(new Set(lines.map(l => l.f)).size).toBe(7);
});
test.each(lines.filter(l => l.dir === "c2s"))("client line parses: $f", l => {
  expect(parseClientMsg(JSON.stringify(l.msg))).toEqual(l.msg);
});
test.each(lines.filter(l => l.dir === "s2c" && l.msg))("server line is valid: $f", l => {
  expect(serverMsgSchema.parse(l.msg)).toEqual(l.msg);
  expect(JSON.parse(encodeServerMsg(l.msg))).toEqual(l.msg);
});
test("rejects bad input", () => {
  for (const raw of ["", "{", "[]", '{"type":"nope"}', '{"type":"hello","v":2}',
    '{"type":"hello","v":1,"mine":"ar","guest":"ar","mode":"auto","speak":true,"voice":"calm","rate":1}',
    '{"type":"fix","id":"u1","flag":-1,"replacement":"x"}',
    '{"type":"speak","id":"u9","text":"x","lang":"ar"}'])           // speak ids must start with "r"
    expect(() => parseClientMsg(raw)).toThrow(ProtocolError);
});
test("B5: a replay id matches ^r[\\w-]{1,32}$; anything else is a bad message", () => {
  const speak = (id: string) => JSON.stringify({ type: "speak", id, text: "Merhaba", lang: "tr" });
  for (const id of ["r1", "r-12_a", `r${"a".repeat(32)}`])
    expect(parseClientMsg(speak(id))).toEqual({ type: "speak", id, text: "Merhaba", lang: "tr" });
  for (const id of ["x1", "r", `r${"a".repeat(33)}`, "r 1", "r1\n", "rü"])
    expect(() => parseClientMsg(speak(id)), id).toThrow(ProtocolError);
});
test("R93: speak.text takes up to 2000 characters; 2001 is a bad message", () => {
  const speak = (text: string) => JSON.stringify({ type: "speak", id: "r1", text, lang: "tr" });
  expect(parseClientMsg(speak("ç".repeat(2000)))).toEqual({ type: "speak", id: "r1", text: "ç".repeat(2000), lang: "tr" });
  expect(() => parseClientMsg(speak("ç".repeat(2001)))).toThrow(ProtocolError);
});
test("unknown fields are dropped, not rejected", () => {
  expect(parseClientMsg('{"type":"pause","extra":1}')).toEqual({ type: "pause" });
});
test("encode refuses marker characters", () => {
  expect(() => encodeServerMsg({ type: "delta", id: "u1", text: "a ⟦b⟧" })).toThrow();
});
test("ready carries a configurable session length", () => {
  const msg = { type: "ready", v: 1, session: "s-1", maxSeconds: 600 } as const;
  expect(serverMsgSchema.parse(JSON.parse(encodeServerMsg(msg)))).toEqual(msg);
});

test.each(["calm", "clear", "woman-calm", "woman-clear", "man-calm", "man-clear"])("hello and config accept voice %s", v => {
  expect(parseClientMsg(`{"type":"hello","v":1,"mine":"ar","guest":"tr","mode":"auto","speak":true,"voice":"${v}","rate":1}`)).toMatchObject({ type: "hello", voice: v });
  expect(parseClientMsg(`{"type":"config","voice":"${v}"}`)).toEqual({ type: "config", voice: v });
});
test.each(["woman", "man-loud", "", "Calm"])("voice %j is refused", v => {
  expect(() => parseClientMsg(`{"type":"config","voice":${JSON.stringify(v)}}`)).toThrow(ProtocolError);
  expect(() => parseClientMsg(`{"type":"hello","v":1,"mine":"ar","guest":"tr","mode":"auto","speak":true,"voice":${JSON.stringify(v)},"rate":1}`)).toThrow(ProtocolError);
});
test("the old values keep the voices the owner hears today: calm is the calm man, clear the clear woman", () => {
  expect(voiceKind("calm")).toBe("man-calm");
  expect(voiceKind("clear")).toBe("woman-clear");
  expect(VOICE_KINDS.map(voiceKind)).toEqual(VOICE_KINDS);
});
