# Tercüman Foundation and Conversation Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A deployable server that turns a stream of microphone audio from two people into heard text, streamed translation text and spoken translation, over the wire protocol both apps will use.

**Architecture:** One Node process. A WebSocket gateway owns one `Session` per connection; the session wires four replaceable stages (speech-to-text, translation, alternatives, speech) with pure text utilities between them. Every stage has an interface and a scripted fake, so all behaviour is tested without vendor keys; vendor adapters are tested against local fake servers and, last, against the real services.

**Tech Stack:** Node 22, TypeScript (strict, ESM), pnpm, `ws`, `zod`, `@anthropic-ai/sdk`, vitest, tsx. No web framework, no database.

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` — sections 3 (protocol), 4 (engine behaviour), 6–8 (design export), 10 (vendor facts).

## Global Constraints

- Project root is the root of the project's git repository, which already exists and holds `docs/`. All paths below are relative to it.
- TypeScript `strict: true`, `noUncheckedIndexedAccess: true`, ESM (`"type": "module"`), Node ≥ 22. Use the newest stable version of each dependency at execution time and commit the lockfile.
- Wire protocol exactly as spec §3. Flag offsets are UTF-16 code units, `end` exclusive.
- Audio in: PCM s16le mono 16 000 Hz. Audio out: PCM s16le mono 24 000 Hz. Never forward an odd number of bytes.
- Constants (all in `engine/src/config.ts`, overridable by environment): `FLAG_CONFIDENCE=0.60`, `MAX_UTTERANCE_MS=12000`, `FORCE_CUT_LOOKBACK_MS=6000`, `ECHO_THRESHOLD=0.72`, `ECHO_TAIL_MS=600`, `TTS_MIN_CHUNK=12`, `CONTEXT_EXCHANGES=6`, `SESSION_MAX_S=1800`, `IDLE_S=120`, `HELLO_TIMEOUT_MS=5000`, `DAILY_MINUTES=120`, `STT_KEEPALIVE_MS=10000`, `MAX_TEXT_FRAME=8192`, `MAX_AUDIO_FRAME=6400`.
- Vendor defaults: `SONIOX_MODEL=stt-rt-v5`, `TRANSLATION_MODEL=claude-opus-5-5`, `TRANSLATION_EFFORT=low`, `TTS_MODEL=eleven_flash_v2_5`. Secrets: `SONIOX_API_KEY`, `ANTHROPIC_API_KEY`, `ELEVENLABS_API_KEY`, `APP_TOKEN`, `VOICE_CALM_ID`, `VOICE_CLEAR_ID`.
- Marker characters `⟦` (U+27E6) and `⟧` (U+27E7) must never appear in any message sent to a client.
- Logs contain ids, sizes, durations and error codes only. Never transcript text, never audio.
- API keys are never written to a file in the repository, a commit, a log or a chat message. Locally they come from the environment; in this cloud session they come from the secure credential form.
- Claude code follows the `claude-api` skill (load it before Tasks 6, 7 and 12): official SDK only, exact model ids, no guessed SDK shapes.
- Commit after every task. Do not push or open a pull request unless the user asks.

## Review Focus

1. **The app hears its own voice.** Speakerphone audio of a spoken translation re-enters the microphone and comes back from the recogniser with small differences (a missing word, different punctuation, Turkish `İ/ı` casing). Expected: dropped as echo, never translated back. Tests: Task 5 (`EchoGuard`), Task 10 (session).
2. **Someone talks for a long time without pausing.** No endpoint arrives for 30 seconds. Expected: text is cut at a sentence end every ≤ 12 s, nothing is lost or reordered, translation keeps flowing. Test: Task 4.
3. **Short or mixed-language utterances.** "OK", "تمام", a name, an Arabic sentence with one English word, tokens with no language. Expected: attributed by the majority language or the previous speaker, never to a third party, never crashing. Test: Task 4.
4. **A vendor fails in the middle.** Translation throws after two deltas, speech returns HTTP 500, the recogniser socket drops. Expected: one non-fatal `error` for that utterance, text stays, the next utterance works; only a second consecutive recogniser failure is fatal. Test: Task 10.
5. **Markers split or malformed.** `⟦` arrives in one delta and the word in the next, the model forgets the closing marker, or adds markers nobody asked for. Expected: clean text to the client in every case, flags only when the pair is balanced. Test: Task 3.

---

## File Structure

```
.gitignore  README.md  pnpm-workspace.yaml
design/
  tokens.json  strings.json  icons/*.svg  brand/*.svg  reference/{ios,android}/*.png
  test/design.test.ts  package.json
protocol/fixtures/                 seven fixtures, two files each (spec §3)
engine/
  package.json  tsconfig.json  vitest.config.ts  Dockerfile  .env.example
  src/protocol.ts                  zod schemas, types, parseClientMsg, encodeServerMsg
  src/config.ts                    loadConfig(env) → Config
  src/text/normalize.ts            words for comparison
  src/text/sentences.ts            SentenceChunker
  src/text/markers.ts              MarkerStream, wrapFlag
  src/stt/types.ts  stt/fake.ts  stt/soniox.ts
  src/segment/segmenter.ts
  src/echo/guard.ts
  src/translate/types.ts  translate/prompt.ts  translate/claude.ts  translate/fake.ts
  src/tts/types.ts  tts/fake.ts  tts/elevenlabs.ts
  src/session/session.ts  session/limits.ts
  src/server.ts  src/main.ts  src/devpage.html
  test/*.test.ts                   one file per source file, plus session and server integration
  bench/live.ts  bench/audio/      real-vendor contract check and latency report
.github/workflows/engine.yml
```

---

### Task 1: Repository, protocol types and fixtures

**Files:**
- Create: `.gitignore`, `README.md`, `pnpm-workspace.yaml`, `engine/package.json`, `engine/tsconfig.json`, `engine/vitest.config.ts`
- Create: `engine/src/protocol.ts`, `engine/test/protocol.test.ts`
- Create: `protocol/fixtures/{rent-dialogue,fix-a-word,keep-a-word,ptt,pause-resume,echo-and-noise,failures}.jsonl` and matching `.expected.json`

**Interfaces:**
- Produces:

```ts
export type Lang = "ar" | "tr" | "en";
export type Who = "me" | "guest";
export interface Flag { n: number; start: number; end: number }
export type ClientMsg = /* union of spec §3 client messages, discriminated by `type` */;
export type ServerMsg = /* union of spec §3 server messages, discriminated by `type` */;
export class ProtocolError extends Error { readonly code: "bad_message" }
export function parseClientMsg(raw: string): ClientMsg;      // throws ProtocolError
export function encodeServerMsg(msg: ServerMsg): string;     // validates, then JSON.stringify
export const serverMsgSchema: z.ZodType<ServerMsg>;
export const clientMsgSchema: z.ZodType<ClientMsg>;
```

- [ ] **Step 1: Scaffold** in the repository root: pnpm workspace with packages `engine` and `design`; `.gitignore` covers `node_modules`, `dist`, `.env*`, `*.pcm`, `*.wav`. `engine/package.json` scripts: `test` = `vitest run`, `typecheck` = `tsc --noEmit`, `dev` = `tsx watch src/main.ts`, `start` = `node dist/main.js`, `build` = `tsc -p .`.

- [ ] **Step 2: Write the seven fixtures** exactly as spec §3 describes them, using the Figma dialogue texts. Flags in `fix-a-word`: source `{"n":0,"start":21,"end":26}`, translation `{"n":0,"start":6,"end":14}`. Write each `.expected.json` by applying the reducer rules of spec §5 by hand, keys sorted, `connection: "online"`.

- [ ] **Step 3: Write the failing tests**

```ts
// engine/test/protocol.test.ts
import { readdirSync, readFileSync } from "node:fs";
import { parseClientMsg, encodeServerMsg, serverMsgSchema, ProtocolError } from "../src/protocol.js";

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
test("unknown fields are dropped, not rejected", () => {
  expect(parseClientMsg('{"type":"pause","extra":1}')).toEqual({ type: "pause" });
});
test("encode refuses marker characters", () => {
  expect(() => encodeServerMsg({ type: "delta", id: "u1", text: "a ⟦b⟧" })).toThrow();
});
```

- [ ] **Step 4: Run** `pnpm --filter engine test protocol` — expected: FAIL, module `../src/protocol.js` not found.
- [ ] **Step 5: Implement `engine/src/protocol.ts`** with zod discriminated unions. `hello` requires `mine !== guest`; pair support (`ar` + `tr|en`) is checked by the session, not here. `replacement` and `speak.text` are 1–200 and 1–600 characters. `encodeServerMsg` throws if any string field contains U+27E6 or U+27E7.
- [ ] **Step 6: Run** `pnpm --filter engine test protocol && pnpm --filter engine typecheck` — expected: PASS, no type errors.
- [ ] **Step 7: Commit** — `git add -A && git commit -m "scaffold repo, wire protocol types and shared fixtures"`

---

### Task 2: Design export from Figma

**Files:**
- Create: `design/tokens.json`, `design/strings.json`, `design/icons/<name>.svg` (25), `design/brand/{wordmark-ar,wordmark-latin,symbol,app-icon}.svg`, `design/reference/ios/01…13.png`, `design/reference/android/A1…A3.png`
- Create: `design/package.json`, `design/test/design.test.ts`

**Interfaces:**
- Produces: `tokens.json` shape `{ color: { "<token>": { porcelain: "#RRGGBB", ink: "#RRGGBB" } }, space: number[], radius: { "<name>": number }, type: { "<style>": { weight: number, size: number, line: number } } }`; `strings.json` shape `{ "<key>": { ar?: string, tr?: string, en?: string } }`. Both apps read these two files in parity tests.

- [ ] **Step 1: Write the failing test**

```ts
// design/test/design.test.ts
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
test("icons and references", () => {
  const icons = readdirSync(new URL("../icons/", import.meta.url));
  expect(icons).toHaveLength(25);
  for (const f of icons)
    expect(readFileSync(new URL(`../icons/${f}`, import.meta.url), "utf8")).toMatch(/viewBox="0 0 24 24"/);
  expect(readdirSync(new URL("../reference/ios/", import.meta.url))).toHaveLength(13);
  expect(readdirSync(new URL("../reference/android/", import.meta.url))).toHaveLength(3);
  expect(statSync(new URL("../brand/app-icon.svg", import.meta.url)).size).toBeGreaterThan(200);
});
```

- [ ] **Step 2: Run** `pnpm --filter design test` — expected: FAIL, `tokens.json` not found.
- [ ] **Step 3: Export.** Load the `figma:figma-use` skill, open a session on fileKey `DW6QHLGLveHhkE9dSR0JeE`, and with read-only `use_figma` scripts: read collections `Theme` and `Scale` and the ten text styles into `tokens.json`; export each `Icon/<name>` component and the four brand components with `exportAsync({ format: "SVG_STRING" })`; export every screen frame listed in spec §8 as PNG at scale 2 into `design/reference/`. Build `strings.json` from spec §7 plus every text node of the thirteen iOS screens that is interface copy (not dialogue), giving each a dotted key by screen (`languages.mine.title`, `saved.copy`, …). Icon files use `currentColor` for strokes.
- [ ] **Step 4: Run** `pnpm --filter design test` — expected: PASS.
- [ ] **Step 5: Commit** — `git add design && git commit -m "export design tokens, strings, icons and reference frames from Figma"`

---

### Task 3: Text utilities

**Files:**
- Create: `engine/src/text/normalize.ts`, `engine/src/text/sentences.ts`, `engine/src/text/markers.ts`
- Test: `engine/test/text.test.ts`

**Interfaces:**
- Consumes: `Lang`, `Flag` from Task 1.
- Produces:

```ts
export function normalizeForCompare(text: string, lang: Lang): string[];   // lowercase words, no punctuation
export function hasLetters(text: string): boolean;
export class SentenceChunker { constructor(minChars?: number); push(delta: string): string[]; flush(): string[] }
export function wrapFlag(text: string, flag: Flag): string;                // inserts ⟦ ⟧ around [start,end)
export class MarkerStream {
  push(delta: string): string;                        // clean text safe to send now
  finish(): { text: string; flags: Flag[] };          // full clean text; flags [] unless exactly balanced pairs
}
```

- [ ] **Step 1: Write the failing tests**

```ts
// engine/test/text.test.ts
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
test("wrapFlag", () => {
  expect(wrapFlag("ممكن أشوفه اليوم بعد القصر؟", { n: 0, start: 21, end: 26 })).toBe("ممكن أشوفه اليوم بعد ⟦القصر⟧؟");
});
test("markers: clean stream and offsets", () => {
  const m = new MarkerStream();
  const out = m.push("Bugün ⟦saray") + m.push("dan⟧ sonra görebilir miyim?");
  expect(out).toBe("Bugün saraydan sonra görebilir miyim?");
  expect(m.finish()).toEqual({ text: out, flags: [{ n: 0, start: 6, end: 14 }] });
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
```

- [ ] **Step 2: Run** `pnpm --filter engine test text` — expected: FAIL, modules not found.
- [ ] **Step 3: Implement.** `normalizeForCompare`: NFKC, strip Arabic diacritics (U+064B–U+0652, U+0670) and tatweel (U+0640), fold `أ إ آ` → `ا` and `ى` → `ي`, remove the combining circumflex (NFD, drop U+0302, NFC; Turkish `â î û` are written both ways and recognisers vary), `toLocaleLowerCase("tr")` for Turkish and plain `toLowerCase` otherwise, split on anything that is not a letter or digit (`\p{L}\p{N}`). `SentenceChunker`: a sentence ends at `. ? ! ؟ …` or a newline when the mark is followed by whitespace or ends the text pushed so far — except a mark between two digits, and a mark that ends the text right after a digit, which waits for the next push (it may be a decimal point); a piece shorter than `minChars` joins the next piece; `flush` returns whatever remains, however short. `MarkerStream`: a marker character is removed from the output the moment it is seen; `finish` reports flags only if openings and closings alternate strictly and all are closed, numbering pairs from 0.
- [ ] **Step 4: Run** `pnpm --filter engine test text` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "text utilities: normalisation, sentence chunker, marker stream"`

---

### Task 4: Segmenter

**Files:**
- Create: `engine/src/stt/types.ts`, `engine/src/segment/segmenter.ts`
- Test: `engine/test/segmenter.test.ts`

**Interfaces:**
- Consumes: `hasLetters` (Task 3); `Lang`, `Who`, `Flag` (Task 1).
- Produces:

```ts
// stt/types.ts
export interface SttToken { text: string; isFinal: boolean; language?: string; confidence?: number; endpoint?: boolean }
export interface SttStream {
  sendAudio(pcm: Buffer): void; finalize(): void; keepAlive(): void; close(): Promise<void>;
  onTokens(cb: (tokens: SttToken[]) => void): void; onError(cb: (e: Error) => void): void;
}
export type SttFactory = (cfg: { languages: [Lang, Lang] }) => Promise<SttStream>;

// segment/segmenter.ts
export type SegEvent =
  | { kind: "partial"; id: string; who: Who; lang: Lang; text: string }
  | { kind: "final"; id: string; who: Who; lang: Lang; text: string; flags: Flag[] }
  | { kind: "dropped"; id: string; reason: "noise" };
export class Segmenter {
  constructor(o: { mine: Lang; guest: Lang; flagConfidence: number; maxUtteranceMs: number; lookbackMs: number; now: () => number });
  push(tokens: SttToken[]): SegEvent[];     // one vendor message: its final tokens are new, its non-final tokens replace the previous non-final tail
  forceWho(who: Who | null): void;          // push-to-talk
  flush(): SegEvent[];                      // close whatever is open
}
```

- [ ] **Step 1: Write the failing tests** (helper `tok(text, lang, final = true, confidence = 0.95)`, `end()` = `{ text: "", isFinal: true, endpoint: true }`, a settable `clock`)

```ts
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
test("no flag for one-letter words or when confidence is missing", () => {
  expect(seg().push([tok("و", "ar", true, 0.1), tok(" نعم", "ar", true, undefined), end()])[0]).toMatchObject({ flags: [] });
});
test("majority language wins; unknown and third languages follow their neighbour", () => {
  expect(seg().push([tok("أرسل", "ar"), tok(" email", "en"), tok(" اليوم", "ar"), end()])[0]).toMatchObject({ who: "me", lang: "ar" });
  expect(seg().push([tok("Tamam", undefined), end()])[0]).toMatchObject({ who: "me" });          // nothing decides, no previous speaker
  const s = seg(); s.push([tok("Evet", "tr"), end()]);
  expect(s.push([tok("OK", "de"), end()])[0]).toMatchObject({ who: "guest", lang: "tr" });       // previous speaker
});
test("a language switch of two final tokens closes the utterance without an endpoint", () => {
  const ev = seg().push([tok("شكرا", "ar"), tok(" Rica", "tr"), tok(" ederim", "tr")]);
  expect(ev.map(e => [e.kind, e.id])).toEqual([["final", "u1"], ["partial", "u2"]]);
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
```

- [ ] **Step 2: Run** `pnpm --filter engine test segmenter` — expected: FAIL.
- [ ] **Step 3: Implement `Segmenter`.** Words are runs of final tokens split at leading whitespace; a word's confidence is the minimum of its tokens. Text is the concatenation of final tokens, trimmed. A partial event is emitted only when the visible text changed.
- [ ] **Step 4: Run** `pnpm --filter engine test segmenter` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "segmenter: utterances, speaker attribution, uncertain-word flags"`

---

### Task 5: Echo guard

**Files:**
- Create: `engine/src/echo/guard.ts`
- Test: `engine/test/echo.test.ts`

**Interfaces:**
- Consumes: `normalizeForCompare` (Task 3).
- Produces:

```ts
export class EchoGuard {
  constructor(o: { threshold: number; tailMs: number; now: () => number });
  spoke(id: string, lang: Lang, text: string, audioMs: number): void;   // called at audio.end with the audio duration
  playback(id: string, state: "started" | "ended"): void;
  isEcho(lang: Lang, text: string): boolean;
}
```

- [ ] **Step 1: Write the failing tests**

```ts
const T = "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.";
test("recogniser variants of the spoken text are echo while it plays", () => {
  const g = guard(); g.spoke("u2", "tr", T, 3000); g.playback("u2", "started");
  for (const heard of ["evet hala kiralık", "Aylık yirmi beş bin lira", "hâlâ kiralık aylık yirmi beş bin", "AYLIK YİRMİ BEŞ BİN LİRA."])
    expect(g.isEcho("tr", heard), heard).toBe(true);
});
test("a real reply in the same language is not echo", () => {
  const g = guard(); g.spoke("u2", "tr", T, 3000); g.playback("u2", "started");
  expect(g.isEcho("tr", "Peki, depozito ne kadar?")).toBe(false);
  expect(g.isEcho("tr", "Evet")).toBe(false);                    // under three words never counts as echo
  expect(g.isEcho("ar", "نعم ما زال للإيجار")).toBe(false);      // other language
});
test("window: 600 ms tail after playback ended, then open", () => {
  const g = guard(); g.spoke("u2", "tr", T, 3000); g.playback("u2", "started"); g.playback("u2", "ended");
  clock.t += 599; expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;   expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
});
test("without playback reports the window is the audio duration plus the tail", () => {
  const g = guard(); g.spoke("u2", "tr", T, 3000);
  clock.t += 3599; expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(true);
  clock.t += 2;    expect(g.isEcho("tr", "aylık yirmi beş bin lira")).toBe(false);
});
```

- [ ] **Step 2: Run** `pnpm --filter engine test echo` — expected: FAIL.
- [ ] **Step 3: Implement.** Similarity = best ratio, over every contiguous window of the spoken words with the heard length ±1, of `1 − wordLevenshtein / max(len)`, where two words are equal if identical or within one character edit for words of five letters or more. Heard text of fewer than three words is never echo.
- [ ] **Step 4: Run** `pnpm --filter engine test echo` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "echo guard"`

---

### Task 6: Translator

**Files:**
- Create: `engine/src/config.ts`, `engine/src/translate/types.ts`, `engine/src/translate/prompt.ts`, `engine/src/translate/claude.ts`, `engine/src/translate/fake.ts`
- Test: `engine/test/config.test.ts`, `engine/test/translate.test.ts`

**Interfaces:**
- Produces:

```ts
// config.ts
export interface Config { /* every constant and secret named in Global Constraints, camelCase, plus
  translationFallbacks ("default" | "none", env TRANSLATION_FALLBACKS, default "default"), sonioxUrl, elevenLabsBaseUrl,
  port (env PORT, default 8080) and devPage (env DEV_PAGE === "1") */ }
export function loadConfig(env: Record<string, string | undefined>): Config;   // throws listing every missing secret

// translate/types.ts
export interface Exchange { who: Who; source: string; target: string }
export interface TranslateRequest { from: Lang; to: Lang; source: string; context: Exchange[] }   // source may contain ⟦ ⟧
export class TranslationError extends Error { constructor(readonly code: "translation_failed" | "translation_declined") }
export interface Translator { translate(req: TranslateRequest, signal: AbortSignal): AsyncIterable<string> }

// translate/prompt.ts
export function buildSystemPrompt(from: Lang, to: Lang): string;
export function buildMessages(req: TranslateRequest): { role: "user" | "assistant"; content: string }[];

// translate/claude.ts
export class ClaudeTranslator implements Translator { constructor(client: Anthropic, cfg: Config) }
// translate/fake.ts
export class ScriptedTranslator implements Translator { constructor(script: Record<string, string[] | Error>) }  // source → deltas
```

- [ ] **Step 1: Write the failing tests**

```ts
test("loadConfig applies defaults and names missing secrets", () => {
  const c = loadConfig({ SONIOX_API_KEY: "a", ANTHROPIC_API_KEY: "b", ELEVENLABS_API_KEY: "c", APP_TOKEN: "d", VOICE_CALM_ID: "e", VOICE_CLEAR_ID: "f" });
  expect(c).toMatchObject({ flagConfidence: 0.6, maxUtteranceMs: 12000, echoThreshold: 0.72, ttsMinChunk: 12,
    contextExchanges: 6, sessionMaxS: 1800, translationModel: "claude-opus-5-5", translationEffort: "low", ttsModel: "eleven_flash_v2_5" });
  expect(() => loadConfig({})).toThrow(/SONIOX_API_KEY.*ANTHROPIC_API_KEY.*ELEVENLABS_API_KEY.*APP_TOKEN/s);
});
test("system prompt states the pair and the rules", () => {
  const p = buildSystemPrompt("ar", "tr");
  for (const s of ["Arabic", "Turkish", "⟦", "⟧", "only the translation"]) expect(p).toContain(s);
  expect(buildSystemPrompt("tr", "ar")).toContain("Modern Standard Arabic");
});
test("messages: context alternates user/assistant, at most six exchanges, current source last", () => {
  const ctx = Array.from({ length: 8 }, (_, i) => ({ who: "me" as const, source: `s${i}`, target: `t${i}` }));
  const m = buildMessages({ from: "ar", to: "tr", source: "الآن", context: ctx });
  expect(m).toHaveLength(13);
  expect(m[0]).toEqual({ role: "user", content: "s2" });
  expect(m.at(-1)).toEqual({ role: "user", content: "الآن" });
});
test("ClaudeTranslator streams text deltas and sends the configured request", async () => {
  const client = fakeAnthropic({ deltas: ["Bugün ", "ikindiden"], stopReason: "end_turn" });
  const out = []; for await (const d of new ClaudeTranslator(client, cfg).translate(req, new AbortController().signal)) out.push(d);
  expect(out).toEqual(["Bugün ", "ikindiden"]);
  expect(client.lastRequest).toMatchObject({ model: "claude-opus-5-5", output_config: { effort: "low" } });
  expect(client.lastRequest.temperature).toBeUndefined();
  expect(client.lastRequest.thinking).toBeUndefined();
});
test.each([["refusal", "translation_declined"], ["max_tokens", "translation_failed"]])("stop reason %s → %s", async (stopReason, code) => {
  const t = new ClaudeTranslator(fakeAnthropic({ deltas: ["x"], stopReason }), cfg);
  await expect(drain(t.translate(req, new AbortController().signal))).rejects.toMatchObject({ code });
});
test("SDK errors map to translation_failed; abort stops the stream quietly", async () => { /* APIError → code; signal.abort() → iterator ends */ });
```

- [ ] **Step 2: Run** `pnpm --filter engine test config translate` — expected: FAIL.
- [ ] **Step 3: Implement.** Load the `claude-api` skill and read `typescript/claude-api/README.md` and `streaming.md` first. `ClaudeTranslator` calls the SDK's streaming Messages API with `model: cfg.translationModel`, `max_tokens: 4096`, `output_config: { effort: cfg.translationEffort }`, the system prompt and messages; no sampling parameters and no `thinking` field. It yields `text_delta` text as it arrives, then reads the final message and maps `stop_reason`. When `cfg.translationFallbacks === "default"` (the default for `claude-opus-5-5`) the request goes through the beta namespace with `betas: ["server-side-fallback-2026-07-01"]` and `fallbacks: "default"`, so a safety decline is retried on a fallback model inside the same call. The system prompt is the spec §4 translation rules, written once as a constant with `{from}` and `{to}` names filled in; the full prompt text is the one place where wording is the implementer's to draft, and Task 12 judges it on real speech.
- [ ] **Step 4: Run** `pnpm --filter engine test config translate` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "config and Claude translator"`

---

### Task 7: Alternatives for a flagged word

**Files:**
- Modify: `engine/src/translate/types.ts`, `engine/src/translate/claude.ts`, `engine/src/translate/fake.ts`
- Test: `engine/test/alternatives.test.ts`

**Interfaces:**
- Produces:

```ts
export interface AlternativesProvider {
  alternatives(req: { lang: Lang; sentence: string; word: string; context: Exchange[] }, signal: AbortSignal): Promise<string[]>;  // exactly 2, or throws
}
export class ClaudeAlternatives implements AlternativesProvider { constructor(client: Anthropic, cfg: Config) }
export class ScriptedAlternatives implements AlternativesProvider { constructor(script: Record<string, string[]>) }
```

- [ ] **Step 1: Write the failing tests**

```ts
test("returns exactly two distinct alternatives, never the heard word", async () => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["العصر", "القصر", "الظهر", "العصر"] } }), cfg);
  expect(await a.alternatives({ lang: "ar", sentence: "ممكن أشوفه اليوم بعد القصر؟", word: "القصر", context: [] }, sig))
    .toEqual(["العصر", "الظهر"]);
});
test("fewer than two usable alternatives rejects", async () => {
  const a = new ClaudeAlternatives(fakeAnthropic({ json: { options: ["القصر"] } }), cfg);
  await expect(a.alternatives({ lang: "ar", sentence: "…القصر…", word: "القصر", context: [] }, sig)).rejects.toThrow();
});
test("the request asks for structured output and names the word and sentence", async () => { /* lastRequest.output_config.format is set; user content contains both */ });
```

- [ ] **Step 2: Run** `pnpm --filter engine test alternatives` — expected: FAIL.
- [ ] **Step 3: Implement** with the SDK's structured-output call exactly as shown in the `claude-api` skill (`typescript/claude-api/tool-use.md`, structured outputs): schema `{ options: string[] }`; the instruction asks for words that sound like the heard word and fit the sentence. Filter: trim, drop the heard word and duplicates, take the first two.
- [ ] **Step 4: Run** `pnpm --filter engine test alternatives` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "alternatives for an uncertain word"`

---

### Task 8: Speech adapter

**Files:**
- Create: `engine/src/tts/types.ts`, `engine/src/tts/elevenlabs.ts`, `engine/src/tts/fake.ts`
- Test: `engine/test/tts.test.ts`

**Interfaces:**
- Produces:

```ts
export interface TtsRequest { text: string; lang: Lang; voice: "calm" | "clear"; rate: number; previousText?: string }
export interface Tts { synthesize(req: TtsRequest, signal: AbortSignal): AsyncIterable<Buffer> }   // PCM s16le 24 kHz mono, even-length chunks
export class ElevenLabsTts implements Tts { constructor(cfg: Config, fetchImpl?: typeof fetch) }
export class SilentTts implements Tts { constructor(msPerChar?: number) }   // deterministic zero-filled audio for tests
```

- [ ] **Step 1: Write the failing tests** (a local `node:http` server stands in for the vendor)

```ts
test("requests the stream endpoint with the right voice, model, language and speed", async () => {
  await drain(tts.synthesize({ text: "Merhaba.", lang: "tr", voice: "calm", rate: 1.15, previousText: "Evet." }, sig));
  expect(seen.method).toBe("POST");
  expect(seen.url).toBe(`/v1/text-to-speech/${cfg.voiceCalmId}/stream?output_format=pcm_24000`);
  expect(seen.headers["xi-api-key"]).toBe(cfg.elevenLabsApiKey);
  expect(seen.body).toEqual({ text: "Merhaba.", model_id: "eleven_flash_v2_5", language_code: "tr",
    voice_settings: { speed: 1.15 }, previous_text: "Evet." });
});
test("re-chunks odd-sized network chunks into even-length buffers, losing nothing", async () => {
  respondWith([Buffer.alloc(3, 1), Buffer.alloc(5, 2), Buffer.alloc(2, 3)]);
  const chunks = await drain(tts.synthesize(req, sig));
  expect(chunks.every(c => c.length % 2 === 0)).toBe(true);
  expect(Buffer.concat(chunks).length).toBe(10);
});
test("HTTP 500 and a dropped connection reject; abort ends quietly and closes the request", async () => { /* … */ });
```

- [ ] **Step 2: Run** `pnpm --filter engine test tts` — expected: FAIL.
- [ ] **Step 3: Implement** with global `fetch`, base URL from `cfg.elevenLabsBaseUrl` (default `https://api.elevenlabs.io`), reading `response.body` as a stream and carrying one odd byte between chunks.
- [ ] **Step 4: Run** `pnpm --filter engine test tts` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "ElevenLabs speech adapter"`

---

### Task 9: Speech-to-text adapter

**Files:**
- Create: `engine/src/stt/soniox.ts`, `engine/src/stt/fake.ts`
- Test: `engine/test/stt.test.ts`

**Interfaces:**
- Consumes: `SttStream`, `SttFactory`, `SttToken` (Task 4).
- Produces: `export function sonioxFactory(cfg: Config): SttFactory;` and `export class ScriptedStt implements SttStream { emit(tokens: SttToken[]): void; fail(e: Error): void; readonly audioBytes: number; readonly finalized: number; readonly closed: boolean }` with `export function scriptedFactory(): { factory: SttFactory; streams: ScriptedStt[] }`.

- [ ] **Step 1: Write the failing tests** (a local `ws` server stands in for Soniox)

```ts
test("opens with bearer auth and sends the config frame first", async () => {
  const s = await sonioxFactory(cfg)({ languages: ["ar", "tr"] });
  expect(server.headers.authorization).toBe(`Bearer ${cfg.sonioxApiKey}`);
  expect(server.firstFrame).toEqual({ model: "stt-rt-v5", audio_format: "pcm_s16le", sample_rate: 16000, num_channels: 1,
    language_hints: ["ar", "tr"], enable_language_identification: true, enable_endpoint_detection: true });
});
test("maps vendor tokens", async () => {
  server.send({ tokens: [{ text: "مرحبا", is_final: true, language: "ar", confidence: 0.91 }, { text: "<end>", is_final: true }] });
  expect(await nextTokens()).toEqual([{ text: "مرحبا", isFinal: true, language: "ar", confidence: 0.91 }, { text: "", isFinal: true, endpoint: true }]);
});
test("audio is forwarded as binary; finalize, keepAlive and close send the control frames", async () => {
  s.sendAudio(Buffer.alloc(1280)); s.finalize(); s.keepAlive(); await s.close();
  expect(server.binaryBytes).toBe(1280);
  expect(server.textFrames).toEqual(['{"type":"finalize"}', '{"type":"keepalive"}', ""]);
});
test("a vendor error frame and an unexpected close both surface through onError once", async () => { /* error_code/error_message; socket close 1006 */ });
```

- [ ] **Step 2: Run** `pnpm --filter engine test stt` — expected: FAIL.
- [ ] **Step 3: Implement** with `ws`, URL from `cfg.sonioxUrl` (default `wss://stt-rt.soniox.com/transcribe-websocket`). Vendor tokens `<end>` and `<fin>` both become `{ text: "", isFinal: true, endpoint: true }`.
- [ ] **Step 4: Run** `pnpm --filter engine test stt` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "Soniox speech-to-text adapter"`

---

### Task 10: Session

**Files:**
- Create: `engine/src/session/session.ts`
- Test: `engine/test/session.test.ts`

**Interfaces:**
- Consumes: everything produced by Tasks 1 and 3–9.
- Produces:

```ts
export interface SessionDeps {
  stt: SttFactory; translator: Translator; alternatives: AlternativesProvider; tts: Tts;
  config: Config; now: () => number;
  send: (msg: ServerMsg) => void; sendAudio: (pcm: Buffer) => void;
  log: (event: string, fields: Record<string, string | number | boolean>) => void;
}
export class Session {
  constructor(deps: SessionDeps);
  handle(msg: ClientMsg): Promise<void>;
  audio(pcm: Buffer): void;
  close(): Promise<void>;
  readonly ended: Promise<{ code: number; reason: string }>;   // resolves when the session wants the socket closed
}
```

- [ ] **Step 1: Write the failing tests.** Fixtures hold only wire messages, so `loadFixture` derives the fakes' scripts from them: each utterance's `final` (or, for one that is `dropped`, its last `partial`) becomes final tokens in its `lang` with a confidence of 0.3 on a flagged word and 0.95 elsewhere, followed by an endpoint, after one non-final token per `partial`; the `delta` texts become the translator's deltas for the source as the translator receives it (flagged word wrapped by `wrapFlag`), with `⟦ ⟧` inserted where `translated` reports flags; `options` become the alternatives script; an `error` line becomes a scripted failure of that stage. Output is compared with the fixture without `timing` messages. A harness builds a `Session` with `scriptedFactory()`, `ScriptedTranslator`, `ScriptedAlternatives`, `SilentTts`, a manual clock, and records every `send` and every `sendAudio` in order as `out`. `settle()` awaits the session's internal queue.

```ts
test("hello: ready, idle; an unsupported pair is fatal", async () => {
  await h.hello(); expect(h.types()).toEqual(["ready", "state"]);
  const g = harness(); await g.session.handle({ ...HELLO, mine: "tr", guest: "en" });
  expect(g.out.at(-1)).toMatchObject({ type: "error", code: "unsupported_pair", fatal: true });
  expect((await g.session.ended).code).toBe(4400);
});
test.each(["rent-dialogue", "fix-a-word", "keep-a-word", "ptt", "pause-resume", "echo-and-noise", "failures"])(
  "reproduces fixture %s", async name => {
    const fx = loadFixture(name);                // drives c2s lines into the session and scripted tokens/errors into the fakes
    expect(await fx.run(harness())).toEqual(fx.serverLines);   // messages equal; binary lines compared by presence and order
  });
test("the recogniser opens on the first audio frame, not at hello", async () => {
  await h.hello(); expect(h.stt.streams).toHaveLength(0);
  h.session.audio(Buffer.alloc(1280)); await h.settle(); expect(h.stt.streams).toHaveLength(1);
});
test("push-to-talk: audio outside a press is not forwarded; release finalises", async () => {
  await h.hello({ mode: "ptt" }); h.session.audio(Buffer.alloc(1280)); await h.settle();
  expect(h.stt.streams).toHaveLength(0);
  await h.session.handle({ type: "ptt", who: "guest", down: true }); h.session.audio(Buffer.alloc(1280)); await h.settle();
  await h.session.handle({ type: "ptt", who: "guest", down: false });
  expect(h.stt.streams[0]).toMatchObject({ audioBytes: 1280, finalized: 1 });
});
test("utterances are generated strictly in order and audio never interleaves", async () => {
  await h.say("u1 text", "ar"); await h.say("u2 text", "tr"); await h.settle();
  const audio = h.out.filter(o => o.type === "audio.start" || o.type === "audio.end" || o.binary).map(o => o.id ?? o.binaryOf);
  expect(audio.join(",")).toMatch(/^(u1,)+(u2,?)+$/);
});
test("speak off: no audio at all, timing has no firstAudioMs", async () => { /* hello{speak:false} */ });
test("translation failure mid-stream: non-fatal error, no audio for it, the next utterance still works", async () => {
  h.translator.script["bad"] = new TranslationError("translation_failed");
  await h.say("bad", "ar"); await h.say("good", "ar"); await h.settle();
  expect(h.out).toContainEqual({ type: "error", code: "translation_failed", message: expect.any(String), id: "u1", fatal: false });
  expect(h.out.some(o => o.type === "translated" && o.id === "u2")).toBe(true);
});
test("speech failure: tts_failed for that id, audio.end is still sent if audio.start was", async () => { /* … */ });
test("recogniser drop: reopened once silently; a second drop within 10 s is fatal stt_unavailable with close 1011", async () => { /* … */ });
test("fix aborts speech in progress for that utterance and runs before queued utterances", async () => { /* order of ids after fix: u1 then u2 */ });
test("config{guest:'en'} reopens the recogniser with [ar,en] and clears context", async () => { /* … */ });
test("speak{id:'r1'} replays text as audio.start r1 … audio.end r1 without translation", async () => { /* … */ });
test("idle 120 s and total 1800 s end the session with limit_reached and close 4429", async () => { /* advance the clock */ });
test("logs never contain utterance text", async () => {
  await h.say("نص سري جداً", "ar"); await h.settle();
  expect(JSON.stringify(h.logs)).not.toContain("سري");
});
test("close() aborts everything and closes the recogniser", async () => { /* stream.closed === true, no sends after close */ });
```

- [ ] **Step 2: Run** `pnpm --filter engine test session` — expected: FAIL.
- [ ] **Step 3: Implement `Session`.** One serial job queue per session. A job for an utterance: `state{translating}` → translate through `MarkerStream` (send `delta`) and `SentenceChunker` → after the stream ends send `translated`, start the alternatives call if the utterance is flagged (its result is sent whenever it resolves; a failure is logged and sends nothing) → synthesise chunk by chunk between one `audio.start`/`audio.end` → register with `EchoGuard` → send `timing`. `state{speaking}` follows the client's `playback` reports. `state` is sent only when phase or `who` changes. Every vendor call receives an `AbortSignal` owned by the job.
- [ ] **Step 4: Run** `pnpm --filter engine test session` — expected: PASS (all seven fixtures reproduced).
- [ ] **Step 5: Commit** — `git commit -am "session orchestration"`

---

### Task 11: Gateway server and dev page

**Files:**
- Create: `engine/src/session/limits.ts`, `engine/src/server.ts`, `engine/src/main.ts`, `engine/src/devpage.html`, `engine/.env.example`
- Test: `engine/test/limits.test.ts`, `engine/test/server.test.ts`

**Interfaces:**
- Produces:

```ts
export class UsageLimiter {
  constructor(o: { dailyMinutes: number; now: () => number });
  tryOpen(installId: string): "ok" | "busy" | "exhausted";
  close(installId: string, usedSeconds: number): void;
}
export function createServer(o: { config: Config; makeSession: (deps: Pick<SessionDeps, "send" | "sendAudio">) => Session; limiter: UsageLimiter }):
  { listen(port: number): Promise<number>; close(): Promise<void> };
```

- [ ] **Step 1: Write the failing tests** (real `ws` client against the server on an ephemeral port, sessions built from the fakes)

```ts
test("healthz", async () => { expect(await (await fetch(`${http}/healthz`)).json()).toEqual({ ok: true }); });
test("upgrade is refused without the app token (401), without a valid install id (400), on other paths (404)", async () => { /* … */ });
test("second concurrent session for the same install id is refused with 429; allowed again after the first closes", async () => { /* … */ });
test("a client that exceeded its daily minutes is refused with 429", async () => { /* … */ });
test("no hello within 5 s → close 4400; binary before hello → close 4400; bad JSON after hello → error bad_message, not fatal", async () => { /* … */ });
test("frames over 8192 text bytes or 6400 audio bytes close the socket", async () => { /* … */ });
test("end to end with fakes: fixture rent-dialogue over a real socket", async () => {
  const got = await playFixtureOverSocket("rent-dialogue");
  expect(got.messages).toEqual(fixture.serverMessages);
  expect(got.binaryBytes % 2).toBe(0);
});
test("client disconnect closes the session", async () => { /* session.close called once */ });
test("dev page is served at /dev only when DEV_PAGE=1 and only with ?token=<APP_TOKEN>", async () => { /* 200 / 404 / 401 */ });
```

- [ ] **Step 2: Run** `pnpm --filter engine test limits server` — expected: FAIL.
- [ ] **Step 3: Implement.** `node:http` server plus `ws` in `noServer` mode with `maxPayload`. Token comparison uses `crypto.timingSafeEqual`. `main.ts` builds the real stages from `loadConfig(process.env)` and listens on `PORT` (default 8080). `devpage.html` is one static file: microphone through an `AudioWorklet` resampled to 16 kHz mono, the protocol over a WebSocket, two columns of text, playback of the 24 kHz PCM, and a live table of `timing` events. It exists so the engine can be tried by voice from a phone browser before the native apps exist.
- [ ] **Step 4: Run** `pnpm --filter engine test && pnpm --filter engine typecheck` — expected: every test in the package PASS.
- [ ] **Step 5: Commit** — `git commit -am "gateway server, usage limits, dev page"`

---

### Task 12: Real vendors — contract check, latency report, model decision

This task spends money on three vendor accounts and needs three keys. Before starting: ask the user for a spending cap and for approval to spend (estimate it from the audio length and listed prices and state it), then request each key with the secure credential form — hosts `stt-rt.soniox.com` (Bearer), `api.elevenlabs.io` (header `xi-api-key`), `api.anthropic.com` (header `x-api-key`). If the secure form cannot inject credentials into a WebSocket upgrade, run this task against the deployed engine of Task 13 instead and say so.

**Files:**
- Create: `engine/bench/live.ts`, `engine/bench/README.md`, `engine/bench/audio/` (git-ignored recordings), `docs/reports/2026-engine-live-report.md`

**Interfaces:**
- Consumes: the real `sonioxFactory`, `ClaudeTranslator`, `ClaudeAlternatives`, `ElevenLabsTts`, and `Session`.
- Produces: `pnpm --filter engine bench -- --audio <dir> [--model <id>] [--effort <level>] [--tts-model <id>]` printing one row per utterance (`endpoint→first text`, `endpoint→first audio`, heard text, translation) and a median/p90 summary; exit code 1 if any contract assertion fails.

- [ ] **Step 1: Contract assertions in `live.ts`** (run first, on one 10-second Arabic clip and one Turkish clip): the Soniox stream accepts the config of Task 9; tokens carry `language` equal to `ar` / `tr`; tokens carry a numeric `confidence` between 0 and 1; `{"type":"finalize"}` produces an endpoint token; the model id in `SONIOX_MODEL` is the newest real-time model on Soniox's models page. ElevenLabs returns 24 kHz PCM for `ar`, `tr` and `en` with `TTS_MODEL`. Claude returns a streamed translation and keeps the `⟦ ⟧` markers around the matching word in at least 9 of 10 flagged test sentences.
- [ ] **Step 2: Run** `pnpm --filter engine bench -- --audio bench/audio/contract` — expected: every assertion prints `ok`. For each one that fails, fix the adapter or the spec §10 note it contradicts (for example: no `confidence` field → flags come from a second cheap Claude call that names the least plausible word; record the change in the spec) and re-run.
- [ ] **Step 3: Record test speech.** With the user: 20 utterances per language (`ar` in the user's own dialect, `tr`, `en`), 3–12 seconds each, including numbers, names, a question, and one noisy clip per language. Add, from the final review: an echo with real endpoint delay (speakerphone, the app's own voice picked up by the microphone); a one-word echo ("Evet" / "نعم"); code-switched Arabic with two consecutive English words ("بدي أعمل check in بكرا الصبح"); noise-only audio (no speech at all); and a sentence with quoted speech. The user's voice recordings stay in `bench/audio/`, which is git-ignored.
- [ ] **Step 4: Measure** the same clips under each candidate in one run: `claude-opus-5-5` effort `low`; `claude-opus-5-5` effort `low` with `speed: "fast"`; `claude-sonnet-5-5`; `claude-haiku-5-5`; and for speech `eleven_flash_v2_5` against `eleven_v4_turbo`. Write `docs/reports/2026-engine-live-report.md`: median and p90 of both latencies per candidate, cost per hour of speech computed from measured token and character counts and the vendors' current price pages, and the 60 translations side by side for a human quality read.
- [ ] **Step 5: Checks from the final review.** On the recorded set with the live vendors, and recorded in the live report:
  - both echo clips end as `dropped{echo}`; the one-word echo does not ping-pong;
  - the code-switched clip stays one utterance; if Soniox tags the two English words `en` and the utterance splits, propose a longer run or a pause before switching (a spec change, decided with the owner);
  - noise-only audio leaves no line on screen (withdrawn hypotheses end as `dropped{noise}`);
  - a time-from-end-of-speech figure: carry the recogniser's token end time in `SttToken` if the live service provides it, so `timing.endpointMs` is real (M-b);
  - a Soniox liveness check: a silent dead socket becomes an error, not a deaf session (M-d);
  - how long `phase` reads `translating` while the first sentence already plays (M-e);
  - `max_tokens` is still enough at a higher effort;
  - the speech chunker on quoted speech;
  - what Soniox sends with `error_code 0`, and that the adapter treats it correctly;
  - the dev page on a real phone;
  - if first audio misses 1500 ms: synthesise sentence 1 as soon as the chunker emits it and hold the PCM until `translated` is sent (this keeps the fixture order).
- [ ] **Step 6: Decide with the user.** Present the report in plain words (seconds, cost per hour, translation quality). The user picks the translation model and the speech model; a cheaper or faster model is never chosen without them. Set the chosen ids as defaults in `config.ts`, choose the two voices (`calm`, `clear`) with the user by listening to three candidates each, and tune `FLAG_CONFIDENCE` so that roughly one utterance in ten carries a flag on the recorded set.
- [ ] **Step 7: Commit** — `git commit -am "live vendor report; fix model and voice defaults"`

---

### Task 13: Container, deployment, continuous integration

**Files:**
- Create: `engine/Dockerfile`, `.dockerignore`, `.github/workflows/engine.yml`, `docs/deploy.md`

- [ ] **Step 1: Hardening (from the final review, required before any deployment).** Each item gets a failing test first, then the fix:
  - inbound audio capped per session at about 1.5× real time;
  - at most 3 queued replays (`speak`) per session; further ones are refused with `bad_message`;
  - a global cap on concurrent sessions, set in config;
  - a per-IP connect limit;
  - an outgoing back-pressure cap on the socket's `bufferedAmount`; past it the session closes with 1011.
- [ ] **Step 2: Dockerfile** — multi-stage on `node:22-slim`: install with the lockfile, `pnpm --filter engine build`, run as a non-root user, `CMD ["node","dist/main.js"]`, `EXPOSE 8080`, health check on `/healthz`.
- [ ] **Step 3: Verify the image.** Run `docker build -f engine/Dockerfile -t tercuman-engine . && docker run --rm -p 8080:8080 --env-file .env.local tercuman-engine` and `curl -s localhost:8080/healthz` — expected: `{"ok":true}`. (No Docker daemon runs in the cloud session; run this step on the host chosen below or in CI.)
- [ ] **Step 4: Workflow** `.github/workflows/engine.yml`: on push and pull request touching `engine/`, `protocol/` or `design/` — `pnpm install --frozen-lockfile`, `pnpm --filter engine typecheck`, `pnpm --filter engine test`, `pnpm --filter design test`, and a Docker build without push.
- [ ] **Step 5: Deploy.** Ask the user which host to use; requirements are long-lived WebSockets, a region close to the users, secrets storage, one instance (usage limits are in memory). Deploy the image, set the six secrets and `APP_TOKEN` in the host's secret store, and record the steps and the URL in `docs/deploy.md`.
- [ ] **Step 6: Verify the deployment** — `curl -s https://<host>/healthz` returns `{"ok":true}`; opening `https://<host>/dev?token=…` on a phone with `DEV_PAGE=1` and speaking produces text on both sides and audio. Then set `DEV_PAGE=0` for anything beyond private testing.
- [ ] **Step 7: Commit** — `git commit -am "container image, CI workflow, deployment notes"`
