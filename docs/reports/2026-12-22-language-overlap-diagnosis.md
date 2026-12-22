# Tercüman: language identification, quick turns, echo and overlap — measurement, 2026-12-22

Read-only measurement on the live engine (`tercuman-engine`, started 2026-12-17 18:53 UTC, not restarted by any run). Test speech is ElevenLabs TTS (`eleven_flash_v2_5`) in the engine's own native voices. Every sentence is synthetic and written for this test. No real user's text was read or printed.

## 1. Conclusion

1. **Turkish openers are not the problem, at least with clean TTS voices.** A Turkish speaker opening the session was recognised, attributed and translated correctly 24 of 24 times through the live engine (6 sessions: clean and phone-loudspeaker). The recogniser alone got all 12 Turkish openers and short words right as the first words of a fresh link: 96 of 96 runs, all configurations, clean and phone. Arabic short words: 103 of 104. The owner's main symptom was **not reproduced** with synthetic voices.
2. **Cause 1, quick turn-taking (strongest evidence).** The engine sends text only after 0.8 s of silence. When replies start 0.2–0.6 s after the other person stops, the whole exchange becomes one utterance. Across 5 sessions, 50 turns produced only 15 finals. Nothing was translated until everyone stopped, 15–18 s after the start. 11 of 30 turns (run 3) landed in a segment of the other language and were translated the wrong way or passed through untranslated. With 1.0 s gaps the same audio was 10 of 10 correct. The language-switch split never fires between single-word turns (it needs two consecutive words). In a merged link the recogniser also writes a word in the other language's script (Turkish «Merhaba» → «مرحبا», Arabic «ألو» → «Alo»).
3. **Cause 2, the app's own translation coming back through the microphone.** This depends on the iPhone, which I could not measure. With a residual echo of −20 or −12 dB, 11 of 12 sessions went wrong: 15 finals had echo merged into a real turn, 8 pure echo finals were translated back (a feedback loop), and 3 real turns were lost to echo drops. The 2 controls without echo had no errors. Main mechanism: a reply that starts less than 0.8 s after the playback ends merges with the echo tail, and the echo check compares the whole utterance, so it lets the merged utterance through. Also, a number spoken in words but written in digits («onda» → «10.00’da») defeats the echo check even for pure echo. I confirmed this with the engine's own `EchoGuard`.
4. **Cause 3, two people talking at once.** The second voice was lost in 6 of 6 overlaps (half overlap and 75 % overlap). Once, the Turkish speech came out as Arabic text attributed to the owner. Nothing in the engine separates speakers.
5. **Cause 4, minor: shared words.** Arabic «ألو؟» is written «Alo» in Latin letters and attributed to the guest in 10 of 10 cases (recogniser alone and engine). All other shared words (تمام/Tamam, مرحبا/Merhaba, السلام عليكم/Selamün aleyküm) were right on a fresh link.
6. **Ruled out:** the previous-speaker fallback and the start-of-session default never decided a single final (every final was decided by the script majority). Withdrawn hypotheses ("noise") never cost a turn outside overlap. The vendor's language code is always `null` with the live settings.
7. With `include_language_detection=true` and the language pair set, the vendor's per-commit language code was right in 92 of 92 fresh-link runs, including «ألو» → `ar`. It sticks to the dominant language inside a continuous link (16 of 44 wrong). Without `language_code` it is useless for short words (48 of 92 wrong: it, fa, pl, de, en…).
8. The owner's real use since 2026-12-17 19:00 UTC is only 2 sessions (90 s): one heard nothing at all for 50 s, and the other had 7 finals and 2 withdrawn. That is too little to say which cause hit him.

## 2. What was run

All three runs went through the self-hosted runner in `mahfazapay` (`deploy/ops/task.sh`). Each was read-only: the engine was never restarted, its state was the same before and after, and nothing was written on the server.

| Run | Commit (pushed) | Log commit | Window (UTC) | Content |
|---|---|---|---|---|
| 1 | `f8aa888` ops: … part A (read-only) | `681b5c8` «سجل تشغيل الخادم (05:36 UTC)» | 05:28–05:36 | Part L (engine log since 2026-12-17 19:00) and Part A (recogniser alone, 370 links, 30.0 min audio) with Part C on the tokens |
| 2 | `5da3763` ops: … part B (read-only) | `e298f0c` «… (05:50 UTC)» | 05:39–05:50 | Part B: 22 engine sessions (S1–S5) |
| 3 | `711bb4a` ops: … part B2 (read-only) | `30d4ff4` «… (06:08 UTC)» | 06:00–06:08 | Quick turns at 0.3, 0.6 and 1.0 s with full texts, Part C replay of the 0.3 s audio through one live link and the engine's `Segmenter`, echo at −20 and −12 dB with the reply 0.3 s or 1.0 s after playback or 1 s into it, and 75 % overlaps (13 sessions) |

`deploy/ops/task.sh` in mahfazapay is left holding run 3 (a read-only measurement). The deploy task is in its history at `1079b2d`.

**Method notes:**
- **Part A** used the engine's own URL builder (`elevenLabsSttUrl`) for the live configuration, and the same query with options changed for the others. Each link was paced at real time with 40 ms frames.
- **Part B** talked to `ws://127.0.0.1:8080/v1/session` exactly as the app does:
  - hello: auto, mine=ar, guest=tr, voice calm;
  - 40 ms frames at real time;
  - playback started/ended reports sent at first audio byte and at audio end.
- `speak` was on only in S4, where echo matters.
- **Echo (S4)** = the engine's own 24 kHz speech, resampled to 16 kHz and mixed into the microphone stream from 0.2 s after its first byte, at −20, −12 or −6 dB relative to the talkers' median speech level.
- **"Phone"** = the earlier phone-loudspeaker simulation (phone band, 8 kHz μ-law, small speaker, room, −12 dB, noise at 22 dB SNR), applied to the Turkish talker.

**Material** (26 texts × 2 native voices = 52 clips):
- Turkish short: «Alo?», «Alo, merhaba.», «Merhaba.», «Tamam.», «Evet.», «Hayır.», «Teşekkürler.», «Selamün aleyküm.», «Efendim?», «Buyurun.», «Alo, kimsiniz?», «İyi günler.»
- Turkish medium:
  - TM1 «Merhaba, ben ev sahibiyim, yarın sabah daireye bakmaya gelebilir miyim?»
  - TM2 «Faturayı bu hafta ödemeniz gerekiyor, yoksa elektriğiniz kesilecek.»
  - TM3 «Tamam, anladım, akşam saat yedide sizi tekrar ararım.»
- Arabic short: «ألو؟», «مرحبا.», «تمام.», «نعم.», «لا.», «شكراً.», «السلام عليكم.», «تفضل.»
- Arabic medium (Levantine):
  - AM1 «مرحبا، أنا جاي بخصوص الشقة اللي بالإعلان، لسا متاحة؟»
  - AM2 «ما فهمت عليك منيح، فيك تحكي شوي أبطأ لو سمحت؟»
  - AM3 «تمام، بكرا الساعة عشرة بكون عندك إن شاء الله.»

## 3. Results

### Part L — the owner's real sessions (engine log, 2026-12-17 19:00 → 2026-12-22 05:28 UTC)

31 log events in the window. Nothing else (no `stt_drop`, `translation_failed` or `tts_failed`).

| # | Day | Start–end UTC | Length | Close | Finals | Translated | Spoken | Dropped noise | Dropped echo | `translation_fallback` | Translate ms median / p90 / max | Outcome order |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 12-17 | 23:25:56–23:26:46 | 50 s | 1006 | 0 | 0 | 0 | 0 | 0 | 0 | — | nothing heard |
| 2 | 12-21 | 14:42:29–14:43:09 | 40 s | 1006 | 7 | 6 | 6 | 2 | 0 | 1 (slow) | 1879 / 2365 / 3270 | F F F F F n F F n |

| Day | Sessions | Minutes | Finals | Noise | Echo | Lost share | `translation_fallback` |
|---|---|---|---|---|---|---|---|
| 2026-12-17 | 1 | 0.8 | 0 | 0 | 0 | — (nothing heard) | 0 |
| 2026-12-21 | 1 | 0.7 | 7 | 2 | 0 | 22 % | 1 (slow) |

What this does and does not show:
- Both sessions closed with 1006, an abnormal close (app killed or network lost), not a normal `bye`.
- In session 1 the engine produced no recogniser output at all for 50 s: no final, no drop, no `stt_drop`. The log cannot tell whether audio arrived.
- In session 2, one final was not translated, with no failure logged (it was probably still in flight when the socket dropped).
- The log has no language or speaker field, so it cannot say which direction failed.

### Part A — the recogniser alone

**A1: each utterance as the first words of a fresh link.** This is what the engine does: it opens a new link after every commit. Counts are runs (2 voices per text).

| Config (query) | Condition | Class | n | Right script | Wrong script | Empty | Withdrawn | Split | Commit s median / p90 | Engine segmenter lang right |
|---|---|---|---|---|---|---|---|---|---|---|
| LIVE (ar + tr, multilang) | clean | tr short | 24 | 24 | 0 | 0 | 0 | 0 | 1.17 / 1.21 | 24 |
| | clean | tr medium | 6 | 6 | 0 | 0 | 0 | 0 | 1.10 / 1.32 | 6 |
| | clean | ar short | 16 | 14 | 2 (ألو→Alo ×2) | 0 | 0 | 0 | 1.16 / 1.20 | 14 |
| | clean | ar medium | 6 | 6 | 0 | 0 | 0 | 1 | 1.19 / 1.23 | 6 |
| | phone | tr short | 24 | 24 | 0 | 0 | 0 | 0 | 1.17 / 1.22 | 24 |
| | phone | tr medium | 6 | 6 | 0 | 0 | 0 | 0 | 1.10 / 1.22 | 6 |
| | phone | ar short | 16 | 13 | 2 (ألو) | 1 (تفضل, M) | 0 | 0 | 1.13 / 1.21 | 13 |
| | phone | ar medium | 6 | 6 | 0 | 0 | 0 | 1 | 1.23 / 1.28 | 6 |
| LIVE_LD (+`include_language_detection`) | clean | all 4 classes | 52 | 50 | 2 (ألو) | 0 | 0 | 1 | ≈1.17 | 50 |
| TRAR_LD (tr + ar, LD) | clean | all | 52 | 50 | 2 (ألو) | 0 | 0 | 1 | ≈1.17 | 50 |
| AUTO_LD (no language, LD) | clean | all | 52 | 50 | 2 (ألو) | 0 | 0 | 1 | ≈1.16 | 50 |
| | phone | all | 52 | 49 | 2 (ألو) | 1 | 0 | 1 | ≈1.17 | 49 |
| AUTOML_LD (multilang, no language, LD) | clean | all | 52 | 50 | 2 (ألو) | 0 | 0 | 1 | ≈1.17 | 50 |

Notes on A1:
- Turkish was never written in Arabic letters on a fresh link: 0 of 150 runs.
- Arabic was written in Latin letters only for «ألو».
- «Selamün aleyküm» came back as «Selamünaleyküm» (one word, Latin), every time.
- Medium sentences were transcribed essentially verbatim. AM3 (voice M) was committed in two pieces once per configuration.

**Vendor `language_code` per commit (A1):**

| Config | Right | `null` | Other code | Wrong examples |
|---|---|---|---|---|
| LIVE | 0 | 104 / 104 | 0 | always `null` |
| LIVE_LD | 52 / 52 | 0 | 0 | — («Alo.» from ألو → `ar`, correct) |
| TRAR_LD | 52 / 52 | 0 | 0 | — |
| AUTO_LD clean | 29 / 52 | 0 | 23 | short words: Alo→it, Merhaba→pl, Tamam→en, Evet→de, Selamün→de, Efendim→ar, مرحبا/تمام/شكراً→fa |
| AUTO_LD phone | 31 / 52 | 1 | 20 | same pattern |
| AUTOML_LD | 28 / 52 | 0 | 24 | same pattern |
| Medium sentences, any LD config | 22 / 24 | 0 | 2 | AM3 → `fa` once per auto config |

`include_language_detection` changes nothing in the transcripts. Its `language_code` is one value per commit; the vendor documents and sends no per-word language. Word keys are: `text, start, end, type, speaker_id, logprob, characters, channel_index`. Commit keys are: `message_type, text, language_code, words`.

**A2: one continuous link, languages alternating with 1.5 s pauses** (22 turns per sequence, 2 sequences per config). The engine itself does not do this, because it rotates the link after every commit. It shows what context does whenever several turns share one link (see S3).

| Config | Turns | Right script | Wrong script | Empty (lost) | Withdrawn | Vendor code right / wrong / null |
|---|---|---|---|---|---|---|
| LIVE | 44 | 35 | 5 | 4 | 0 | — / — / 44 |
| TRAR_LD | 44 | 37 | 6 | 1 | 1 | 27 / 16 / 1 |
| AUTO_LD | 44 | 35 | 8 | 1 | 0 | 21 / 22 / 1 |

Wrong script in a continuous link:
- Turkish «Tamam» → «تمام»; «Selamün aleyküm» → «سلامٌ عليكم» (LIVE, AUTO); «Efendim?» → «إفندم؟» (TRAR, AUTO).
- The whole sentence TM3 → «تمام، أنلم. أكشام سات يدي…» (AUTO).
- Arabic «تمام» → «Tamam»; «ألو» → «Alo»; «تفضل» → «Tafaddal» (AUTO); AM2 → «Ma fahimte aleke minih…» in Latin letters (TRAR).
- Empty: Turkish one-word turns right after an Arabic turn («Evet», «Efendim», «Buyurun»).

### Part B — the live engine as the app talks to it (auto, mine=ar, guest=tr)

My automatic matcher was wrong in places: false "merged" on «Alo.»/«Alo, kimsiniz?», and false "lost" for split pieces. The counts below are hand-checked against the full lines in the logs.

| Scenario | Sessions | Turns said | Heard | Right speaker + language | Right direction | Lost | Split | Merged | Echo translated back | Withdrawn ("noise") |
|---|---|---|---|---|---|---|---|---|---|---|
| S1 Turkish opens (4 clean, 2 phone) | 6 | 24 | 24 | **24** | 24 | 0 | 2 (Arabic sentence cut at a comma: AM1, AM3) | 0 | — | 2, both trailing, no turn lost |
| S2 Arabic opens, alternating, 1.2 s gaps | 3 | 24 | 24 | 22 | 22 | 0 | 1 (AM1 at the comma) | 0 | — | 1, recovered |
| — of which «ألو؟» from the owner | 2 | 2 | 2 | **0** (→ guest/tr «Alo.», translated to «ألو.») | 0 | 0 | | | | |
| S3 quick turns, 0.2–0.6 s gaps | 5 | 50 | 50 words heard, but in only 15 finals | see below | see below | 0 | | **every final merged 2–9 turns** | — | 0 |
| S3 control, 1.0 s gaps | 1 | 10 | 10 | 10 | 10 | 0 | 0 | 0 | — | 0 |
| S4 echo (see table below) | 12 | 48 | 45 + 1 partial | | | 3 | | 15 merged with echo | 8 | |
| S4 control, no echo | 2 | 8 | 8 | 8 | 8 | 0 | 0 (AM1 split ×1) | 0 | 0 | 0 |
| S5 overlap by half (run 2) | 4 | 12 | the 4 follow-up turns: 4 of 4; the 8 overlapped turns: see detail | | | in every overlap one speaker lost or reduced to a fragment (4 of 4); once Turkish was rendered as Arabic text | | | — | 1 |
| S5 interruption at 75 % (run 3) | 2 | 6 | 4 | 4 | 4 | 2 (the interrupter both times) | | | — | 3 |

**S1 detail:** the openers «Alo, merhaba.», «Merhaba.», «Selamün aleyküm.» (written «Selamünaleyküm.» and translated «السلام عليكم.»), «Alo?», «Alo, kimsiniz?», «İyi günler.», «Efendim?», «Buyurun.» and «Evet.» were all guest/tr and translated to Arabic. The phone-loudspeaker versions were also right. The Arabic reply that followed was me/ar every time.

**S3 detail, quick turns.** One final appears only when everyone stops. Engine text in full, run 3:
- **0.3 s gap (S2a order).** 10 turns gave 2 finals at 15.2 s:
  - me/ar «مرحبا. مرحبا. أنا جاي بخصوص الشقة اللي بالإعلان لسه متاحة؟». The Turkish «Merhaba.» is written in Arabic and swallowed.
  - guest/tr «Merhaba, ben ev sahibiyim… gelebilir miyim? تمام. Tamam. شكرًا. Teşekkürler. نعم. Evet.» was translated tr→ar, so the owner's «تمام / شكرًا / نعم» are never translated into Turkish.
- **0.6 s gap.** Same result: 2 finals at 17.8 s, with the same mixing.
- **0.3 s gap (S2b order).** 4 finals, all at 15.8 s:
  - «السلام عليكم.»
  - guest/tr «Selamünaleyküm. Alo. Alo.» The owner's «ألو» is inside it.
  - «ما فهمت عليك منيح…»
  - guest/tr «Faturayı … kesilecek. تفضل. Buyurun. لا. Hayır.»
- **Run 2, 0.2–0.4 s gaps.** 2 finals and 5 finals, the same pattern.
- **Turns in a wrong-language segment (run 3, 0.3/0.6 s): 11 of 30.** Translated the wrong way or passed through.
- **Delay:** the first translation came 15–18 s after the first word, against about 1.5–2 s per turn at 1.0 s gaps.

**Part C on the same 0.3 s audio** (one live-configuration link, its commit through the engine's own `Segmenter`):
- **S2a.**
  - One commit; word scripts in order: `ar×10 tr×10 ar tr ar tr ar tr`.
  - Segmenter output: me/ar (first 10 words, rule = script); guest/tr (everything after, rule = script).
  - The split happened once, at the first two consecutive Turkish words. It never happened again, because the remaining turns are one word each.
- **S2b.**
  - In the single merged commit 3 turns were missing altogether: «Selamün aleyküm», one of the two «Alo», and «Hayır». The engine's own run of the same audio kept them, so this varies from run to run.
  - Word scripts: `ar ar tr ar×11 tr×9 ar tr ar`.
  - Segmenter output: me/ar «السلام عليكم. Alo. ما فهمت عليك منيح…» (the Turkish «Alo» is swallowed: one Latin word is not a switch), then guest/tr «Faturayı … تفضل. Buyurun. لا.».

**S4 echo, per session** (run 2: reply 0.3 s after playback or 1 s into it; run 3 adds 1.0 s after; four turns AM, TM, AM, TM each):

| Level | Next talker | Run | Finals with echo merged in | Pure echo translated back | Real turn lost | Echo drops |
|---|---|---|---|---|---|---|
| −20 dB | 0.3 s after playback | 2 | 2 (TM1, TM3) | 0 | 0 | 1 |
| −20 dB | 0.3 s after | 3 | 2 (TM2, TM3; TM3 re-translates the owner's own sentence) | 0 | 0 | 2 |
| −20 dB | 1.0 s after | 3 | 1 | 2 (the Turkish echo → Arabic → its Arabic echo → Turkish: a loop) | 0 | 1 |
| −20 dB | 1 s into playback | 2 | 0 | 0 | 0 | 1 (clean session) |
| −20 dB | 1 s into | 3 | 1 | 2 («عنك الكهرباء.», «Lütfen.») | 0 | 1 |
| −12 dB | 0.3 s after | 2 | 2 (TM3 translated as «لم أفهمك جيداً…», the owner's own words) | 0 | 0 | 2 |
| −12 dB | 0.3 s after | 3 | 1 | 1 («تمام.») | 1 (AM2 swallowed by an echo-dropped utterance) | 1 |
| −12 dB | 1.0 s after | 3 | 0 | 2 (loop again) | 1 (AM2: only «أبطأ لو سمحت.» survived) | 2 |
| −12 dB | 1 s into | 2 | 1 | 1 («رؤية الشقة.» → «Daireyi görmek.») | 1 (TM3: only «Tamam.» survived) | 3 |
| −12 dB | 1 s into | 3 | 2 (echo before and after AM2; echo before TM3) | 0 | 0 | 0 |
| −6 dB | 0.3 s after | 2 | 2 | 0 | 0 | 1 |
| −6 dB | 1 s into | 2 | 1 (AM2 misheard «من ناحية» for «منيح»; meaning changed) | 0 | 0 | 1 |
| **Total** | | | **15** | **8** | **3** | 18 |
| Controls (no echo) | 0.3 s after | 2, 3 | 0 | 0 | 0 | 0 |

By timing:
- Reply 0.3 s after playback (5 sessions): mostly merges (9).
- Reply 1.0 s after (2 sessions): mostly pure leaks (4).
- Reply 1 s into playback (5 sessions): 5 merges, 3 leaks, 1 lost.

By level:
- −20 dB: 6 merges, 4 leaks.
- −12 dB: 6 merges, 4 leaks, 3 lost.
- −6 dB: 3 merges.

The echo check works when echo arrives alone and is transcribed as spoken (18 drops). It fails in the three ways shown in the table below.

**Why the echo check misses**, each case confirmed with the engine's own `EchoGuard` from `/dist` and the texts observed:

| Case | Heard text | Spoken text | `isEcho` |
|---|---|---|---|
| Recogniser writes the number in digits | «Tamam, yarın saat 10.00’da sendeyim inşallah.» (normalised: tamam yarın saat **10 00 da** sendeyim inşallah) | «… saat onda sendeyim …» | **false** |
| Echo followed by the reply in one utterance | «Tamam, yarın saat onda sendeyim inşallah. Faturayı bu hafta …» | «Tamam, yarın saat onda sendeyim inşallah.» | **false** (the whole utterance is compared) |
| Echo carried by a language-switch split | «إن شاء الله سأكون عندك غدًا…» opened inside the playback window | «تمام، إن شاء الله سأكون…» | true |
| Same text, but the split piece "opens" at the split time | same | same | **false** (outside the window) |

**S5 overlap detail:**
- Half overlap, AM1 + TM1: TM1 lost.
- TM2 + AM2: the result was «فـ-فـ-» (me/ar), translated «Ş-şey-»; AM2 left only «أبطأ لو سمحت.»; TM2 lost.
- AM3 + TM3: the result was «تمام. أنضد، وأشوفك في الساعة 7:00.», a blend; TM3 gave only «Tekrar ararım.».
- TM1 + AM1 at −6 dB: TM1 came out as Arabic text «مرحبًا، أنا ساكن هنا، يمكنني زيارة…», attributed to the owner and translated to Turkish.
- 75 % overlap: the interrupter was lost both times. Once, the Arabic final gained invented words («لأني ما سامعك»).

**Other observations:**
- Translation time in the engine log during runs 2 and 3: median 1.67–1.71 s, p90 2.2–2.5 s, max 3.1 s.
- `translation_fallback` (slow): 8 in 161 translations.
- No `translation_failed`, `tts_failed` or `stt_drop`.

### Part C — which segmenter rule goes wrong

Data: Part A LIVE tokens through the engine's own `Segmenter`, plus the S3 replays.

| Rule | Finals decided by it | Wrong-language finals caused |
|---|---|---|
| Script majority (`scriptLanguage` + `decide`) | 100 % of all finals (A1: 103/104 non-empty; A2: 79/79; S3 replay 4/4) | A1 LIVE: 4 (all «ألو» → tr). A2 LIVE: 5 (Tamam ×2 sides, Selamün, ألو). S3: every merged segment carries the other language's single words. |
| Previous-speaker fallback (tie or no tagged letters) | 0 | 0 |
| Start-of-session default (Arabic) | 0 | 0 |
| Switch split (`switchIndex`) | Fired once per merged S3 commit | It never split single-word turns: it needs two consecutive words of the other language and at least 3 words, so 6 of the 10 one-word turns in S2a stayed in the wrong segment. It never split wrongly. |

## 4. What the evidence rules out

- **"The recogniser does not recognise Turkish when the guest speaks first"** (with clean TTS voices, clean or phone-like):
  - 24 of 24 through the engine.
  - 96 of 96 Turkish short-word runs on a fresh link.
  - 0 Turkish words written in Arabic letters on a fresh link (0 of 150).
  - This includes the words shared with Arabic: Merhaba, Tamam, Selamün aleyküm.
- **The previous-speaker fallback and the start-of-session default** decided nothing in any test.
- **Withdrawn hypotheses ("noise") losing a whole turn when turns are separated:** 0 of 58 non-overlap turns in S1/S2/S3-1.0 s.
  - The 2026-12-17 deploy-check loss of one Turkish sentence after an Arabic exchange did not reproduce.
  - Withdrawn drops did appear (11 in Part B), but always trailing, recovered, or inside an overlap.
- **Translation direction errors coming from the translator:** in every wrong-direction case the segment's language was already wrong before translation.
- **The vendor's language code helping as configured now:** it is `null` on every commit without `include_language_detection`.
- **Latency as the cause of "irregular" output** with separated turns: about 1.1–1.2 s to commit and about 1.7 s to translate, which is steady. The irregular delays measured come from merged turns (15–18 s).

## 5. What I could not measure from the server

- **The iPhone's own audio.**
  - Is voice processing (echo cancellation, AGC, noise suppression) actually on in the owner's mode?
  - How much residual echo of the spoken translation reaches the engine: −20 dB, −40 dB, or nothing?
  - Does it attenuate a guest who sits farther away?
  - S4 shows what happens *if* residual echo is around −20 dB or louder. The owner's log has 0 echo drops in 2 sessions, which neither proves nor disproves echo (merged and number-mismatched leaks are not logged as echo).
- **Real human speech.** TTS voices make no hesitations, speak at studio level, and pause where TTS pauses. Real Turkish speakers, real accents, real room noise, and real turn-taking timing (how often the owner and guest reply within 0.8 s) were not measured.
- **Session 1 (12-17 23:25), which heard nothing for 50 s.** The engine does not log incoming audio levels, so I cannot tell whether the microphone sent silence.

What would measure these:
1. A short scripted test by the owner on his iPhone with one guest: e.g. a Turkish opener, three quick replies, and a reply right after the translation ends. Observe live, using the log plus the app's on-screen texts.
2. An opt-in debug mode in the app that records the exact PCM it sends, plus playback start/end times, for one test session, kept on the phone.
3. App metrics: input RMS per second, whether voice processing is active, and playback overlap.
4. An engine log field for each final: language, speaker, word count, and whether it overlapped a playback window. These are counts only, no text.

## 6. Options to fix (options only, no code)

| Option | What the evidence says it would solve | What it would not solve |
|---|---|---|
| **A. Cut turns at script change plus sentence end inside a merged commit.** Split at each «.?!؟» where the script flips, not only at two consecutive words. | In the S2a replay all 9 turn boundaries ended a sentence, and 7 of them also flipped script. The 2 that did not were around Turkish «Merhaba» written in Arabic. Splitting there would give 8 of 10 turns their own final with the right direction, against 2 finals now. | The 15–18 s delay: the commit still comes only at the end. Words written in the wrong script (Merhaba → مرحبا, ألو → Alo). |
| **B. Get text out before the 0.8 s silence:** shorter VAD (0.5 s; earlier measurement: it split Arabic sentences), or cutting on a stable punctuated partial. | The delay of merged quick exchanges, and the merging itself when gaps are 0.5–0.8 s. | Gaps under 0.5 s; overlap. Risks more splits of long Arabic sentences (1 split in 6 medium Arabic sentences already at 0.8 s). |
| **C. Make the echo check robust:** compare after normalising numbers, times and punctuation; drop an echoed prefix or suffix from a merged utterance instead of judging the whole; test split pieces against the parent utterance's open time. | All three measured leak paths: 8 pure leaks, most of the 15 merges, and the loop. | Echo so loud that it changes what the recogniser hears in the talker's words (the −6 dB «من ناحية» case). Real turns lost to an echo drop if the drop keeps the whole utterance. |
| **D. End the recogniser's utterance when the app's playback ends** (finalize at playback end), so echo and reply never share an utterance. | The merge path (reply 0.3 s after playback: 9 merges in 5 sessions). | Talking during playback; pure echo with number mismatch (needs C). |
| **E. Half-duplex in auto mode:** the app or engine ignores the microphone while the translation plays, plus a short tail. | All echo paths, if the iPhone's echo cancellation is weak. | Barge-in: a guest who starts during playback is cut. Overlap of the two people. |
| **F. Use the vendor's `include_language_detection=true` code as the utterance language** when the script is ambiguous (a single word, a known shared word, or a tie). | «ألو» → `ar`: 92 of 92 right on fresh links, including all 4 «ألو» runs. | Merged multi-language commits: one code per commit, sticky inside a continuous link (16 of 44 wrong). Useless without `language_code` (48 of 92 short words wrong). |
| **G. A small list of shared words** («Alo/ألو», «Tamam/تمام», «Merhaba/مرحبا») resolved by the vendor code (F) or the previous turn instead of by script. | The «ألو» → guest error (10 of 10). | Everything else. |
| **H. Speaker separation:** the vendor's realtime `diarize` option (documented, not tested here), or push-to-talk / two-button mode (already in the engine as forced speaker). | Overlap and quick turns, if diarization works in realtime on two languages (unmeasured). Push-to-talk solves attribution by construction. | Not tested. Push-to-talk changes how the owner uses the app. |
| **I. Measure the phone first** (section 5). | Says whether S4 (echo) applies to the owner at all, and how often real replies come within 0.8 s. | Fixes nothing by itself. |

## 7. Spend

**ElevenLabs** (account counter `character_count`, Creator tier):

| Run | Before | After | Delta | What it covers |
|---|---|---|---|---|
| 1 | 7,681 | 8,427 | 746 | 980 TTS characters of material, plus 30 min of recogniser audio |
| 2 | 8,471 | 9,373 | 902 | Material, plus the engine's spoken translations in S4, plus about 10.8 min of engine sessions |
| 3 | 9,385 | 10,202 | 817 | Material, plus S4 speech, plus about 7.4 min of sessions, plus 0.6 min of direct links |

- Our three runs used about 2,465 credits. Another 56 were used between runs by something else.
- This is inside the plan's quota (10,202 of 409,084), so no extra charge. At Creator list rates (about $0.22 per 1,000) it is worth about $0.55.
- Realtime recogniser audio was about 49 min in all. If it is billed separately from the counter, that is at most about $0.40.

**Gemini:** about 161 translations on `gemini-3.8-flash` (8 fell back to flash-lite), at most about $0.05.

**Total:** about $0.6–1.0 at list prices (upper bound), within the $1.5 limit.

**On the server:** nothing was written, nothing was restarted, and no setting changed (the engine restart count and start time were identical before and after every run). Every printed line passed through `scrub()`.
