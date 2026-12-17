# Native Voices, Stage 1 (Engine) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The engine speaks every language with a voice native in it, chosen from four voice kinds, while the apps already on the owner's phone (which send `calm` / `clear`) keep working unchanged.

**Architecture:** The app's one `voice` value names a *kind*; the engine holds a table of vendor voice ids by kind and language and picks from it for each sentence, with fall-backs down to the two voices it has today. The wire protocol gains four values and keeps the two old ones as aliases. Nothing in the apps changes in this stage.

**Tech Stack:** The existing engine: Node 22, TypeScript, zod, vitest; ElevenLabs text-to-speech over HTTP (`eleven_flash_v2_5`).

**Spec:** `docs/superpowers/specs/2026-12-17-tercuman-voices-design.md` (stage 1 of it), amending `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` §1 item 10, §3 and §4.

## Global Constraints

> **Amended after the whole-branch review (2026-12-17).** Two rules below and in Task 1's steps were replaced before the merge; the design document and the v1 specification carry the final text. (1) The old wire values: `calm` means `man-calm` and `clear` means `woman-clear` — the voices the installed apps already play — and the two last-resort variables keep the ids deployed before this plan. (2) The choice of a voice is an ordered list — the kind's own voice for the language, the other kind of the same sex, the two kinds of the other sex (the same word first), the last resort of the kind's word, the other last resort — and a voice the vendor answers 404 or 403 for is replaced by the next one of that list, with one `tts_voice_fallback` log line (`kind`, `lang`, `status`, `tried`). The task text is kept as it was dispatched.

- Voice kinds, exactly: `woman-calm`, `woman-clear`, `man-calm`, `man-clear`. On the wire `hello.voice` and `config.voice` accept `"calm" | "clear" | "woman-calm" | "woman-clear" | "man-calm" | "man-clear"`; `calm` means `man-calm`, `clear` means `woman-clear`, for good. The protocol version stays `1`.
- Settings variables, exactly: `VOICE_<KIND>_<LANG>` with `KIND` in `WOMAN_CALM`, `WOMAN_CLEAR`, `MAN_CALM`, `MAN_CLEAR` and `LANG` in `AR`, `TR`, `EN` — twelve, all optional. `VOICE_CALM_ID` and `VOICE_CLEAR_ID` stay required.
- Choice of a voice for (kind, language): that kind's variable for the language; else the other kind of the same sex for the language; else `VOICE_CALM_ID` for a `-calm` kind, `VOICE_CLEAR_ID` for a `-clear` kind (the "last resort").
- A variable that is empty or only white space counts as not set.
- A 404 from the vendor for a voice that is not the last resort: the request is repeated once with the last resort, and one log line is written. Every other failure stays `tts_failed` as today.
- Logs hold ids, sizes, durations and codes only: never text, never a response body, never a key. Voice ids are public and may be in the versioned settings file; keys never are.
- Nothing under `ios/`, `android/`, `design/` or `protocol/fixtures/` changes in this plan.
- Engine commands, from `engine/`: `pnpm test`, `pnpm typecheck`, `pnpm build`. Commit after every task; do not push.

## Review Focus

1. **An app that sends the old values.** Builds 1–4 on the owner's phone send `voice:"calm"` or `"clear"` in `hello` and `config`. Expected: accepted, and spoken as `man-calm` / `woman-clear`. Test: Task 1 (protocol and session).
2. **A voice the vendor no longer has.** A library voice can be withdrawn by its maker. Expected: the sentence is spoken with the last-resort voice, one log line, no `tts_failed`. Test: Task 1 (speech adapter).
3. **A mistyped or blank line in the settings file.** `VOICE_WOMAN_CALM_TR=` (empty), a value of spaces, or a variable name the engine does not read. Expected: empty counts as not set (never a request to `/v1/text-to-speech//stream`); a `VOICE_` name the engine does not read in the deployed file fails a test, not a deploy. Tests: Task 1 (config), Task 2 (the deployed file).
4. **`config` changes the voice in the middle of a conversation.** Expected: the next sentence uses the new kind's voice for its language; a sentence already being synthesised is not cut. Test: Task 1 (session; the existing "in the current voice and rate" test is extended).
5. **The client goes away while the fall-back request is on its way.** Expected: the repeat is aborted like any speech request; no error is reported for a cancelled request. Test: Task 1 (speech adapter).

---

### Task 1: Six voice values, the voice table, and choosing a voice

**Files:**
- Modify: `engine/src/protocol.ts`, `engine/src/config.ts`, `engine/src/tts/types.ts`, `engine/src/tts/elevenlabs.ts`, `engine/src/session/session.ts`, `engine/src/session/speech.ts`, `engine/src/main.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md`, `engine/.env.example`
- Test: `engine/test/protocol.test.ts`, `engine/test/config.test.ts`, `engine/test/tts.test.ts`, `engine/test/session.test.ts`

**Interfaces:**
- Produces, in `engine/src/protocol.ts`:
  ```ts
  export type VoiceKind = "woman-calm" | "woman-clear" | "man-calm" | "man-clear";
  export type WireVoice = "calm" | "clear" | VoiceKind;
  export const VOICE_KINDS: readonly VoiceKind[];          // in the order above
  export function voiceKind(v: WireVoice): VoiceKind;      // calm → man-calm, clear → woman-clear, a kind → itself
  ```
- Produces, in `engine/src/config.ts`:
  ```ts
  // in Config, beside voiceCalmId / voiceClearId (both kept):
  voices: Record<VoiceKind, Partial<Record<Lang, string>>>;
  export function voiceFor(cfg: Config, kind: VoiceKind, lang: Lang): { id: string; lastResort: string };
  ```
- Produces, in `engine/src/tts/types.ts`: `TtsRequest.voice: VoiceKind` (was `"calm" | "clear"`).
- Produces, in `engine/src/tts/elevenlabs.ts`: `new ElevenLabsTts(cfg, fetchImpl = fetch, log: LogFn = () => {})` (`LogFn` from `../server.js`); log event name `tts_voice_fallback`, fields `{ kind, lang, status }`.
- Consumes: `Lang` from `protocol.ts`; the session's stored voice becomes a `VoiceKind` (normalised with `voiceKind` when `hello` and `config` are handled).

- [ ] **Step 1: Write the failing protocol tests** in `engine/test/protocol.test.ts`:

```ts
test.each(["calm", "clear", "woman-calm", "woman-clear", "man-calm", "man-clear"])("hello and config accept voice %s", v => {
  expect(parseClient(`{"type":"hello","v":1,"mine":"ar","guest":"tr","mode":"auto","speak":true,"voice":"${v}","rate":1}`).ok).toBe(true);
  expect(parseClient(`{"type":"config","voice":"${v}"}`).ok).toBe(true);
});
test.each(["woman", "man-loud", "", "Calm"])("voice %j is refused", v => {
  expect(parseClient(`{"type":"config","voice":${JSON.stringify(v)}}`).ok).toBe(false);
});
test("the old values are the calm man and the clear woman", () => {
  expect(voiceKind("calm")).toBe("man-calm");
  expect(voiceKind("clear")).toBe("woman-clear");
  expect(VOICE_KINDS.map(voiceKind)).toEqual(VOICE_KINDS);
});
```
(Use the file's existing helper for parsing a client message if it is not called `parseClient`.)

- [ ] **Step 2: Write the failing config tests** in `engine/test/config.test.ts` (with the file's existing required variables, `VOICE_CALM_ID: "e"`, `VOICE_CLEAR_ID: "f"`):

```ts
test("with no per-language voice every kind falls back to the last resort of its word", () => {
  const c = loadConfig(REQUIRED);
  for (const lang of ["ar", "tr", "en"] as const) {
    expect(voiceFor(c, "woman-calm", lang)).toEqual({ id: "e", lastResort: "e" });
    expect(voiceFor(c, "man-calm", lang)).toEqual({ id: "e", lastResort: "e" });
    expect(voiceFor(c, "woman-clear", lang)).toEqual({ id: "f", lastResort: "f" });
    expect(voiceFor(c, "man-clear", lang)).toEqual({ id: "f", lastResort: "f" });
  }
});
test("a kind's own voice for the language wins; then the other kind of the same sex; then the last resort", () => {
  const c = loadConfig({ ...REQUIRED, VOICE_WOMAN_CALM_TR: "wc-tr", VOICE_MAN_CLEAR_TR: "mx-tr" });
  expect(voiceFor(c, "woman-calm", "tr")).toEqual({ id: "wc-tr", lastResort: "e" });
  expect(voiceFor(c, "woman-clear", "tr")).toEqual({ id: "wc-tr", lastResort: "f" });   // the other woman
  expect(voiceFor(c, "man-calm", "tr")).toEqual({ id: "mx-tr", lastResort: "e" });      // the other man
  expect(voiceFor(c, "man-clear", "tr")).toEqual({ id: "mx-tr", lastResort: "f" });
  expect(voiceFor(c, "woman-calm", "en")).toEqual({ id: "e", lastResort: "e" });        // nothing set for English
});
test("all twelve variables are read, and an empty or blank one counts as not set", () => {
  const env: Record<string, string> = { ...REQUIRED };
  for (const k of ["WOMAN_CALM", "WOMAN_CLEAR", "MAN_CALM", "MAN_CLEAR"]) for (const l of ["AR", "TR", "EN"]) env[`VOICE_${k}_${l}`] = `${k}-${l}`;
  const c = loadConfig(env);
  expect(voiceFor(c, "man-calm", "en").id).toBe("MAN_CALM-EN");
  expect(voiceFor(c, "woman-clear", "ar").id).toBe("WOMAN_CLEAR-AR");
  const blank = loadConfig({ ...REQUIRED, VOICE_WOMAN_CALM_TR: "", VOICE_WOMAN_CLEAR_TR: "   " });
  expect(voiceFor(blank, "woman-calm", "tr").id).toBe("e");
});
```
(`REQUIRED` stands for the file's existing object of required variables.) Update the file's existing whole-config equality assertion for the new `voices` field.

- [ ] **Step 3: Write the failing speech-adapter tests** in `engine/test/tts.test.ts`. The file's fake server answers by `mode`; add a mode that answers by voice id, `{ kind: "byVoice"; notFound: string[]; chunks: Buffer[] }` (404 for a request whose URL holds one of `notFound`, the chunks otherwise), and build `cfg` for these tests with `VOICE_WOMAN_CALM_TR: "tr-woman"`:

```ts
test("the voice is the kind's voice for the language being spoken", async () => {
  await drain(new ElevenLabsTts(cfg).synthesize({ text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1 }, sig()));
  await drain(new ElevenLabsTts(cfg).synthesize({ text: "مرحبا.", lang: "ar", voice: "woman-calm", rate: 1 }, sig()));
  expect(seen[0]!.url).toBe("/v1/text-to-speech/tr-woman/stream?output_format=pcm_24000");
  expect(seen[1]!.url).toBe(`/v1/text-to-speech/${cfg.voiceCalmId}/stream?output_format=pcm_24000`);
});
test("a voice the vendor no longer has is replaced by the last resort, once, and logged without text", async () => {
  mode = { kind: "byVoice", notFound: ["tr-woman"], chunks: [Buffer.from([1, 0, 2, 0])] };
  const lines: [string, Record<string, unknown>][] = [];
  const out = await drain(new ElevenLabsTts(cfg, fetch, (e, f) => lines.push([e, f])).synthesize(
    { text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1 }, sig()));
  expect(Buffer.concat(out)).toEqual(Buffer.from([1, 0, 2, 0]));
  expect(seen.map(s => s.url)).toEqual([
    "/v1/text-to-speech/tr-woman/stream?output_format=pcm_24000",
    `/v1/text-to-speech/${cfg.voiceCalmId}/stream?output_format=pcm_24000`]);
  expect(seen[1]!.body).toEqual(seen[0]!.body);
  expect(lines).toEqual([["tts_voice_fallback", { kind: "woman-calm", lang: "tr", status: 404 }]]);
});
test("a 404 for the last resort itself, and any other status, are not repeated", async () => {
  mode = { kind: "byVoice", notFound: [cfg.voiceCalmId], chunks: [] };
  const e1 = await rejection(drain(new ElevenLabsTts(cfg).synthesize({ text: "مرحبا.", lang: "ar", voice: "woman-calm", rate: 1 }, sig())));
  expect(e1).toMatchObject({ name: "TtsError", status: 404 });
  expect(requests).toBe(1);
  mode = { kind: "status", status: 500 };
  const e2 = await rejection(drain(new ElevenLabsTts(cfg).synthesize({ text: "Merhaba.", lang: "tr", voice: "woman-calm", rate: 1 }, sig())));
  expect(e2).toMatchObject({ name: "TtsError", status: 500 });
  expect(requests).toBe(2);
});
test("an abort while the fall-back request is on its way ends quietly", async () => {
  // the first request (tr-woman) answers 404; the second hangs; abort; the generator returns with no error and both responses are closed
});
```
Write the last test in full with the file's existing `hang` mode and `until` helper. Change the two existing tests that use `voice: "calm"` / `"clear"` to kinds (`"woman-calm"` → `cfg.voiceCalmId`, `"man-clear"` → `cfg.voiceClearId`).

- [ ] **Step 4: Write the failing session tests** in `engine/test/session.test.ts`: extend "speech is cut into sentences with previousText, in the current voice and rate" so that `hello({ voice: "clear" })` gives requests with `voice: "man-clear"`, `config { voice: "calm" }` gives `voice: "woman-calm"`, and `config { voice: "man-calm" }` gives `voice: "man-calm"`; change the other expectations that pin `voice: "calm"` in a speech request to `"woman-calm"` (the `HELLO` constant keeps sending `"calm"`: it is the old app).

- [ ] **Step 5: Run** `pnpm test` in `engine/` — expected: the new and changed tests FAIL (unknown export `voiceKind`, `voiceFor`; refused enum values).

- [ ] **Step 6: Implement.**
  - `protocol.ts`: the two schemas' `voice` enums take the six values; export `VoiceKind`, `WireVoice`, `VOICE_KINDS`, `voiceKind`.
  - `config.ts`: read the twelve variables into `voices` (trimmed; empty → absent); `voiceFor` as the Global Constraints say. They are not added to the required list.
  - `tts/types.ts`, `session/speech.ts`, `session/session.ts`: the session's voice is a `VoiceKind`, set through `voiceKind(...)` in `hello` and `config`.
  - `tts/elevenlabs.ts`: one request function used twice; on a 404 with `id !== lastResort`, cancel that response, log, and repeat with `lastResort` under the same abort signal. The error message and the log never carry the response body or the text.
  - `main.ts`: `new ElevenLabsTts(cfg, fetch, log)`.
- [ ] **Step 7: Spec and example file.** In `2026-12-15-tercuman-v1-design.md`: §1 item 10 — "voice (two women and two men, each native in the language spoken)"; §3, the `hello` row — `voice:"woman-calm"\|"woman-clear"\|"man-calm"\|"man-clear"` followed by "(`"calm"` and `"clear"` are accepted and mean `man-calm` and `woman-clear`)"; §4 "Speech." — add: "The voice of a sentence is the session's voice kind in the language being spoken; the engine holds one voice per kind and language and falls back to the other kind of the same sex, then to its last-resort voice; a voice the vendor answers 404 for is replaced by the last resort for that request." Leave the §3 example line (`"voice":"calm"`) and the fixtures as they are. In `engine/.env.example`: document the twelve optional variables under the two required ones, with the rule in one comment.
- [ ] **Step 8: Run** `pnpm test && pnpm typecheck && pnpm build` in `engine/` — expected: all pass, no type error.
- [ ] **Step 9: Commit** — `git add -- engine docs/superpowers/specs/2026-12-15-tercuman-v1-design.md && git commit -m "engine: a voice per kind and language, four kinds on the wire"`

### Task 2: The deployed voices, the dev page, and their documents

**Files:**
- Modify: `deploy/vps/engine.env`, `deploy/vps/README.md`, `docs/deploy.md`, `engine/src/devpage.html`
- Test: `engine/test/config.test.ts`

**Interfaces:**
- Consumes: `loadConfig`, `voiceFor`, `VOICE_KINDS` from Task 1.

- [ ] **Step 1: Write the failing test** in `engine/test/config.test.ts`: read `../deploy/vps/engine.env` (relative to `engine/`), parse its `NAME=value` lines, and assert —

```ts
test("the deployed settings file names only voice variables the engine reads, and gives every kind a voice of its own in every language", () => {
  const file = parseEnvFile("../deploy/vps/engine.env");
  const known = new Set(["VOICE_CALM_ID", "VOICE_CLEAR_ID",
    ...["WOMAN_CALM", "WOMAN_CLEAR", "MAN_CALM", "MAN_CLEAR"].flatMap(k => ["AR", "TR", "EN"].map(l => `VOICE_${k}_${l}`))]);
  expect(Object.keys(file).filter(n => n.startsWith("VOICE_")).filter(n => !known.has(n))).toEqual([]);
  const c = loadConfig({ ...REQUIRED, ...file });
  const ids = new Set<string>();
  for (const kind of VOICE_KINDS) for (const lang of ["ar", "tr", "en"] as const) {
    const v = voiceFor(c, kind, lang);
    expect(file[`VOICE_${kind.toUpperCase().replace("-", "_")}_${lang.toUpperCase()}`]).toBe(v.id);
    ids.add(v.id);
  }
  expect(ids.size).toBe(12);
  expect(c.voiceCalmId).toBe(voiceFor(c, "man-calm", "ar").id);
  expect(c.voiceClearId).toBe(voiceFor(c, "woman-clear", "ar").id);
});
```
(`parseEnvFile` is a few lines in the test file: skip blank lines and `#` comments, split at the first `=`.)

- [ ] **Step 2: Run** `pnpm test -- config` — expected: FAIL (the file has no per-language voice).
- [ ] **Step 3: Write the settings.** In `deploy/vps/engine.env`, replace the two placeholder lines and their comment with the table of the design document, exactly:

```
# The owner's voices (2026-12-17): each is a speaker native in its language. Voice ids are public, not secrets.
# The apps send a voice kind; the old values "calm" and "clear" mean the calm man and the clear woman.
VOICE_WOMAN_CALM_TR=DOeQSfH26xEHKDVw9sJ9
VOICE_WOMAN_CLEAR_TR=3TVN4XRI2DCgooGeRXCC
VOICE_MAN_CALM_TR=exRx32NL158PW5v9XGp1
VOICE_MAN_CLEAR_TR=XGmF8ef40uAmGiSNFK6y
VOICE_WOMAN_CALM_AR=neuupZMh7HITtzzrdJ0N
VOICE_WOMAN_CLEAR_AR=RaelJk8tltOJ5KMrKjDu
VOICE_MAN_CALM_AR=FOyke8LaC5kHLkRFE8oG
VOICE_MAN_CLEAR_AR=apsZFlSToM2vmFpwz5jX
VOICE_WOMAN_CALM_EN=EXAVITQu4vr4xnSDxMaL
VOICE_WOMAN_CLEAR_EN=hpp4J3VqNfWAUOO0d1Us
VOICE_MAN_CALM_EN=cjVigY5qzO86Huf0OWal
VOICE_MAN_CLEAR_EN=iP95p4xoKVk53GoZ742B
# The last resort for any language: the Arabic calm man and clear woman.
VOICE_CALM_ID=FOyke8LaC5kHLkRFE8oG
VOICE_CLEAR_ID=RaelJk8tltOJ5KMrKjDu
```
- [ ] **Step 4: The dev page.** In `engine/src/devpage.html` the voice `<select>` offers the four kinds (values `woman-calm`, `woman-clear`, `man-calm`, `man-clear`; labels "Woman, calm", "Woman, clear", "Man, calm", "Man, clear"), `woman-calm` first. Nothing else of the page changes.
- [ ] **Step 5: Documents.** `docs/deploy.md` ("Settings and secrets"): replace the placeholder-voices line with the twelve variables, the two last-resort ones, the fall-back rule and how a voice is swapped (change its line, deploy; no app release). `deploy/vps/README.md`: the sentence that names `VOICE_CALM_ID` and `VOICE_CLEAR_ID` as living in `engine.env` also names the twelve.
- [ ] **Step 6: Run** `pnpm test && pnpm typecheck && pnpm build` in `engine/` — expected: all pass.
- [ ] **Step 7: Commit** — `git add -- deploy/vps docs/deploy.md engine/src/devpage.html engine/test/config.test.ts && git commit -m "deploy: native voices for each language; the dev page offers the four kinds"`

---

## Deployment (the controller, after the whole-branch review and the merge — not an implementer's task)

1. From the server, with the engine's own key and model, one short speech request per (kind, language) of the settings file — twelve — reading only the status and the number of audio bytes; none may fail.
2. Deploy `main` with the infrastructure repository's deployment task; read the container's `listening` line and `/healthz`.
3. One spoken sentence per guest language through `/v1/session` from the server's dev path, reading the log's event names only.
4. Tell the owner which voice each of «هادئ» and «واضح» now is, per language.
