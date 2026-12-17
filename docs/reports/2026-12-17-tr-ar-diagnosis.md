# Tercüman: why Turkish → Arabic was weak and slow (diagnosis, 2026-12-17)

Measurement only. Nothing was changed on the server or in the product. All test speech is synthetic material written for this check. No user's words were read: the engine logs no text, and the log summary below has counts and times only.

## 1. Conclusion

- **The weak quality comes from the translation link, not from recognition.** Turkish recognition was almost perfect in every setting I tried: clean audio, speakerphone-like, quiet, and noisy. Word error was about 0.02–0.03, with no Arabic-script mix-ups and no lost sentences.
- **The current model writes broken Arabic words.** The engine uses `gemini-3.5-flash-lite` with thinking `minimal`. In 15–20 % of its Turkish → Arabic outputs, at least one word was broken. Examples:
  - non-words such as «نتلتقي» and «أدحضروا»
  - wrong words such as «نتلقى» and «الدفء عطلان»
  - Latin, Hebrew or Thai letters inside the Arabic: «Kadıköy'deki», «الإrent», «وسיيأتي», «قبلเวลานั้น»
- **The rest of the Arabic reads stiff and literal.** It follows the Turkish structure («من أجل طلب إذن الإقامة … حتى يوم الإثنين», «فيرجى إعلامنا»). It turns the polite Turkish "siz" into a plural you (تدفعوا، اتصلوا). It sometimes guesses that the listener is a woman (أحضري، ستكونين).
- **The speech output gets numbers wrong.** The voice output (TTS) mispronounces numbers written as digits. When the spoken Arabic was fed back to the recogniser:
  - «09:30» came back as «3:00»
  - «250» came back as «150»
  - «12500» came back as «1500»
  
  The same sentences with the numbers written in words came back right, and so did digits with ElevenLabs text normalisation switched on. Times and prices are the facts that matter most in these conversations.
- **The slowness came mostly from the old Gemini key, which was on the free tier.** Proof:
  - the quota id `…PerModel-FreeTier`, with a limit of 15 requests a minute
  - a limit of 20 requests a day on flash
  - when requests were paced so that none was refused, 38 % of them still waited 4.5–10 s at Google before the first byte
  - the owner's own sessions showed p90 7.5 s and a maximum of 13.9 s for translation alone
  
  On the owner's new paid key, the current model answers in 0.37 s median (first token), 0.46 s p90 and 0.53 s maximum over 54 calls. The owner's own session at 18:11 had translations in 0.34–0.48 s. **The paid key is live:** 24 requests in 3.6 s were all answered (the free tier refuses after 15), and run 3 had zero 429s across 218 Gemini attempts.
- **Calls have two structural delays that remain.**
  - When the caller does not pause for about 0.7 s, the whole monologue becomes one utterance. In a 13 s test, the first sentence was heard 10.8 s after it was spoken.
  - The spoken Arabic lasts about twice as long as the Turkish (median ×1.96), so playback falls further and further behind.
- **Recommended configuration** (details in §10):
  - `TRANSLATION_MODEL=gemini-3.8-flash` with `GEMINI_THINKING_LEVEL=low`. It refuses `minimal` with HTTP 400.
  - The natural-Arabic prompt line.
  - `apply_text_normalization: "on"` in the TTS request.
  - Keep `STT_SILENCE_MS=800`.
  
  Measured on the paid key, this model made 0 accuracy errors in 36 outputs. The current model made 9 in 54. Its first token takes 1.68 s median and 2.4 s p90; 2 of 36 calls took 8.6 s and 13.1 s. That adds about 1.2 s per sentence compared with flash-lite, and a hedge to flash-lite after 2.5 s would cap the slow tail.
  
  If speed matters more than polish, the alternative is flash-lite with the same prompt: 0.50 s, but 4 of 27 outputs had a wrong or odd word.

## 2. What was run

Each run executed inside the engine's container: its own `config.js`, its own `GeminiTranslator`, prompt and message shape, its recogniser URL, and its TTS request. Everything stayed in memory and nothing was written to disk.

| Run | Task commit (mahfazapay) | Log commit | Gemini key | Content |
|---|---|---|---|---|
| 1 | `0638cf0` | `1bd3f80` (17:32 UTC) | old, free tier | End to end through the live engine; recognition (STT) with 6 configurations; translation (only flash-lite answered); spoken output fed back to the recogniser; engine log since 08:00 |
| 2 | `32ecd8d` | `b58fd1d` (17:59) | old, free tier | Every Gemini HTTP attempt logged with its quota fields; flash-lite paced at one call per 3 s or more; recognition partials during continuous speech; harder speakerphone audio; length of the spoken Arabic; quota-tier burst |
| 3 | `2fe888b` | `4afa301` (18:18) | **new, paid** (engine redeployed 18:01, `4852dbb`) | Proof that the key is paid; probe of the stronger models; 4 model configurations × 2 prompts × 9 sentences × 3 repeats (2 for the stronger model); numbers spoken as digits vs words |

**Test material:**
- 8 natural spoken Turkish sentences (T1–T8), each with a reference Arabic translation and one exchange of context.
- T9: the 13 s three-sentence monologue that the engine produced as a single utterance in run 1.
- 4 Arabic sentences as a baseline.
- The Turkish was spoken by two native ElevenLabs voices.
- The speakerphone-like version of each sentence went through:
  - telephone band (300–3400 Hz)
  - 8 kHz G.711 μ-law codec
  - weak bass of a small loudspeaker
  - room reflections
  - −12 dB level and noise at 22 dB SNR
  
  Run 2 added a quiet version (−28 dB, 15 dB SNR) and a noisy one (−14 dB, 6 dB SNR).

## 3. End to end through the live engine (run 1, old free key)

The test client spoke to the engine exactly as the app does:
- ar↔tr, auto mode, voice calm, rate 1
- 40 ms frames at real-time pace
- 1.5 s of silence after each sentence

Times in the table, all in seconds from the end of speech or from the previous step:
- **a**: end of speech → final text
- **1st tok**: final → first translated text
- **b**: final → full translation
- **c**: full translation → first audio byte
- **total**: end of speech → first audio byte
- **Ar audio**: length of the spoken Arabic
- **×**: Ar audio ÷ length of the Turkish speech

| Run | Sentence | Heard as (WER) | a | 1st tok | b | c | total | Ar audio | × | Translation shown and spoken — judgment |
|---|---|---|---|---|---|---|---|---|---|---|
| E1 clean | A1 (ar→tr) | ar (0.11) | 1.07 | 0.37 | 0.45 | 0.15 | 1.67 | 3.3 | 0.66 | «Merhaba, ilandaki daire için gelmiştim, hâlâ müsait mi?» Natural and correct. |
| E1 | T1W | — | | | | | | | | Missed by my client's time window. The engine log shows 10/10 finals, translated and spoken, so this is a measurement gap, not a loss. |
| E1 | T2M | tr (0.08) | 1.20 | 0.72 | 0.83 | 0.16 | 2.18 | 8.1 | 1.95 | «تنتظركم الدكتورة عائشة غداً صباحاً الساعة 09:30. **أدحضروا** هويتكم أيضاً.» Misspelled verb (أدحضروا means "refute"). Plural you. The time in digits was lost in speech. |
| E1 | T3W | tr (0.08) | 1.18 | 1.00 | 1.14 | 0.18 | 2.50 | 9.9 | 2.60 | «هذا الجاكيت بسعر 250 ليرة، ولكن إذا دفعتم نقداً فيمكنني أن أقدم لكم تخفيضاً بنسبة 10 بالمئة.» Correct, plural you. "250" came back as "200" in speech. |
| E1 | T4M | tr (0) | 1.16 | 0.82 | 0.96 | 0.17 | 2.29 | 13.7 | 1.56 | «من أجل طلب إذن الإقامة، تحتاجون إلى نسخة عن جواز السفر، صورتين شخصيتين، وعقد الإيجار. يجب عليكم إحضار هذه الأشياء حتى يوم الإثنين.» Meaning right, but literal: من أجل / إذن الإقامة / هذه الأشياء / حتى ("until" instead of "by"). |
| E1 | T5W | tr (0) | 1.18 | 1.26 | 1.33 | 0.16 | 2.67 | 2.6 | 1.84 | «هل يمكنني أن أرى هويتكم من فضلك؟» Fine, plural. |
| E1 | T6M | tr (0) | 1.11 | 0.34 | 0.46 | 0.15 | 1.72 | 10.2 | 2.40 | «… الساعة 15:00 في المكتب الذي في كاديكوي **Kadıköy**؟» Latin-script leak. "المكتب الذي في" is a calque. |
| E1 | T7W | tr (0) | 1.18 | 0.82 | 0.94 | 0.15 | 2.28 | 6.4 | 1.75 | «المرجل معطل. سيأتي المصلح يوم الخميس. هل ستكونون في البيت في ذلك اليوم؟» Correct. المرجل is bookish for "kombi". Plural. |
| E1 | T8M | tr (0) | 1.12 | 0.89 | 1.00 | 0.15 | 2.27 | 8.2 | 1.97 | «حسناً، سأرسل لكم العنوان عبر الواتساب. إذا حدثت أي مشكلة، اتصلوا بي على هذا الرقم.» Correct, plural. |
| E1 | A4 (ar→tr) | ar (0.14) | 1.23 | 0.37 | 0.41 | 0.13 | 1.77 | 2.6 | 0.89 | «Tamam, yarın saat üç bana uyar. Çok teşekkürler.» Perfect. |
| E2 phone | T1W | tr (0) | 1.06 | 0.48 | 0.57 | 0.16 | 1.80 | 7.2 | 1.71 | «يجب أن تدفعوا الإيجار … إذا تأخرتم، فيرجى إعلامنا مسبقاً.» Correct, bureaucratic, plural. |
| E2 | T2M | tr (0.08) | 1.12 | 0.36 | **5.63** | 0.16 | **6.91** | 8.6 | 2.08 | «تنتظركم … الساعة 09:30. أحضروا معكم هويتكم أيضاً.» Correct. The stream stalled for 5.3 s after the first token (free tier). |
| E2 | T3W | tr (0.08) | 1.07 | 0.42 | 0.57 | 0.17 | 1.81 | 10.5 | 2.76 | «… خصماً بنسبة 10 بالمئة **على هذا السعر**.» Adds words. Plural. |
| E2 | T4M | tr (0) | 1.24 | 1.12 | 1.30 | 0.17 | 2.71 | 14.7 | 1.67 | «من أجل طلب إذن الإقامة الخاص بكم … يجب أن تجلبوا هذه الأشياء حتى يوم الإثنين.» Stiff and literal. |
| E2 | T5W | tr (0) | 1.17 | 0.33 | 0.38 | 0.14 | 1.69 | 2.7 | 1.87 | «هل يمكنني رؤية هويتكم من فضلك؟» Fine. |
| E2 | T6M | tr (0) | 0.91 | 0.34 | 0.48 | 0.17 | 1.56 | 9.2 | 2.16 | «… الساعة 15:00 في المكتب الواقع في كاديكوي؟» Correct. "15:00" was spoken as «خمسة عشر شعيف». |
| E2 | T7W | tr (0) | 1.01 | 0.95 | — | — | — | — | — | **translation_failed**: text started at 0.95 s, then the stream failed (free tier). The owner would see nothing for this sentence. |
| E2 | T8M | tr (0) | 1.13 | 0.40 | 1.99 | 0.15 | 3.26 | 8.2 | 1.97 | Correct, plural. |

**Group medians:**

| Group | n | Heard as Turkish | a | b | c | total (max) |
|---|---|---|---|---|---|---|
| ar clean | 2 | — | 1.07 | 0.41 | 0.13 | 1.67 (1.77) |
| tr clean | 7 of 8 | 7 | 1.18 | 0.96 | 0.16 | 2.28 (2.67) |
| tr phone | 8 | 8 | 1.07 | 0.57 | 0.16 | 1.81 (6.91) |

On recognition: on the phone path every Turkish sentence was recognised as Turkish, word error 0.02. The ar-primary setting caused no misdetection.

**Continuous speech: a caller who talks on (run 1, phone audio)**

- **400 ms pauses** (E3: T6, T7, T8):
  - All 13 s of speech became **one** utterance. Its final came 1.17 s after the last word.
  - The first translated audio started 10.8 s after sentence 1 ended.
  - The Arabic audio lasted 23.4 s and played until 38.4 s.
- **1000 ms pauses** (E4):
  - 3 separate utterances, each final about 1.1–1.2 s after its sentence.
  - The playback queue still lagged. The third translation became audible 8.1 s after its sentence ended, because each Arabic clip (7.2 s, 9.4 s, 9.1 s) is longer than the Turkish sentence it translates.
  - One translation took 3.9 s (free-tier stall).
- **Run 2 timeline of recognition partials** (same audio, engine's exact recogniser settings):
  - With 400 ms pauses there was one commit at 14.67 s. But the partial text already showed each sentence complete with its final «?» or «.» at about the moment that sentence ended: −0.28 s, +1.50 s and −0.77 s after each sentence's end.
  - So sentence 1 was readable about **10 s** before the commit.
  - The partials were not always stable. At 4.0 s one read «…Kadıköy'deki mağazamda mı ol…» before it was corrected to «ofiste buluşabilir miyiz?».
  - With **700 ms** pauses the recogniser's silence detection already split the speech into 3 commits, 0.93–1.0 s after each sentence. Only callers who pause for less than about 0.7 s merge.

## 4. Latency budget per stage

| Stage | Run 1, old free key (phone, median) | Owner's sessions on the free key (12:00–17:16) | Run 3, paid key, measured or added up |
|---|---|---|---|
| End of speech → final text (silence detection 0.8 s + commit) | 1.07 (clean 1.18) | — | same: 1.1 |
| Final → first translated token | 0.41 (clean 0.82) | — | flash-lite 0.37 (p90 0.46); 3.8-flash 1.68 (p90 2.39) |
| First token → full translation | 0.15 | — | 0.13 / 0.10 |
| Final → full translation | 0.57 (clean 0.96), max 5.63 | median 0.86, **p90 7.51, max 13.88** | flash-lite 0.51 (p90 0.64, max 0.68); 3.8-flash 1.74 (p90 2.39; 2 of 36 at 8.7 and 13.2) |
| Full translation → first audio byte | 0.16 | synthesis end 0.17 | 0.15 |
| **End of speech → first audio** | **1.81** (clean 2.28), max 6.9 | ≈ 2.0 median, ≈ 9 p90 | **flash-lite ≈ 1.75; 3.8-flash ≈ 3.0** (p90 ≈ 3.7) |
| Playing the Arabic | ×1.96 the Turkish speech | audio median 1.07 s (short utterances) | — |

**Changes that cut the time**, with their measured effect:

| Change | Measured effect | Cost | Risk |
|---|---|---|---|
| Paid Gemini key (**done 18:01**) | Translation first token, flash-lite: free tier paced p90 7.93 s (run 2, 38 % of calls stalled 4.5–10 s) → paid p90 0.46 s, max 0.53 s (run 3, n=54). Owner's real session afterwards: 0.34–0.48 s (n=5) vs p90 7.51 s before. No more refusals (run 1 lost a sentence to `translation_failed`). | Paid tokens: about $0.00006 per utterance (flash-lite) | None |
| Silence detection 0.8 → 0.5 s (`STT_SILENCE_MS=500`) | Commit 1.19 → 0.86 s clean, 1.11 → 0.82 s phone (**−0.33 s**); no Turkish splits | none | Split 2 of 4 Arabic sentences in two, which hurts the good direction. **Not recommended**; 0.6 s was not measured. |
| ElevenLabs `turn_prediction` instead of VAD | No gain: 1.21 s median, p90 1.63; Arabic 1.88 s | none | Slower for Arabic |
| App settings: voice "clear" instead of "calm" | Arabic audio −20 % (T2: 9.18 → 7.36 s), −12 % (T4: 15.24 → 13.44 s) | none | Taste |
| App settings: rate "fast" (1.15) | −11 % (9.18 → 8.14 s), −13 % (15.24 → 13.32 s) | none | Taste |
| Times and numbers in words (natural prompt) | Same sentence, same voice: T2 9.18 → 7.16 s (−22 %); T4 15.24 → 13.0 s (−15 %) | none | — |
| Early cut on a complete punctuated partial (engine code) | Potential, from the partial timeline: sentence 1 of a nonstop 13 s monologue ready about 10 s earlier, sentence 2 about 4 s earlier | Development | Partials change before they settle. Needs a stability rule, for example the text unchanged for 300–500 ms after «.?!». |
| Start TTS at the first sentence of a translation | about 0: the first sentence arrives with the whole (first sentence 1.87 vs end 1.87 s on 3.8-flash) | — | Not worth it |
| Hedge: if the chosen model has no first token by 2.5 s, also ask flash-lite and take the first answer (engine code) | Caps the 3.8-flash tail (2 of 36 calls at 8.6 and 13.1 s) at about 3.0 s | ≈ 11 % extra flash-lite calls | Those few sentences get flash-lite quality |

## 5. Recognition (STT) comparison

Run 1: 8 Turkish sentences × 2 voices, clean and phone, plus 4 Arabic sentences. Real-time pace, 2.5 s tail.

Configurations:
- **S1**: the engine's own configuration: `language_code=ar`, `secondary_languages=tr`, multilang, VAD 0.8. I checked that S1's query is identical to the live one.
- **S2**: Turkish first.
- **S3**: Turkish only.
- **S4**: S2 with VAD 0.5.
- **S5**: S2 with `turn_prediction`.
- **S6**: automatic language.

| Configuration | tr clean WER | tr phone WER | Arabic-script output on Turkish | Empty or lost | Commit median clean / phone (s) | p90 | Arabic WER (n=4) | Arabic splits |
|---|---|---|---|---|---|---|---|---|
| S1 now (ar first) | 0.030 | 0.028 | 0 | 0 | 1.195 / 1.109 | 1.29 / 1.22 | 0.109 | 0 |
| S2 tr first | 0.025 | 0.024 | 0 | 0 | 1.191 / 1.139 | 1.24 | 0.109 | 0 |
| S3 tr only | 0.025 | 0.024 | 0 | 0 | 1.191 / 1.158 | 1.26 | — | — |
| S4 VAD 0.5 | 0.025 | 0.024 | 0 | 0 | **0.862 / 0.819** | 1.02 / 1.00 | 0.145 | **2 of 4** |
| S5 turn prediction | 0.034 | 0.028 | 0 | 0 | 1.210 / 1.199 | 1.63 / 1.69 | 0.117 (1.88 s) | 0 (1 Turkish split) |
| S6 auto | 0.025 | 0.024 | 0 | 0 | 1.175 / 1.134 | 1.25 | 0.145 | 0 |

Run 2 used harder speakerphone audio with the live S1 settings, plus S2 on the noisy version:

| Condition | S1 WER | S2 WER | Empty | Arabic-script output | Commit median |
|---|---|---|---|---|---|
| Quiet (−28 dB, 15 dB SNR) | 0.02 | — | 0 | 0 | 1.16 |
| Noisy (−14 dB, 6 dB SNR) | 0.02 | 0.02 | 0 | 0 | 1.15 / 1.17 |

The only "errors" were number formats: «09.30» for "dokuz buçuk", and «%10».

**Verdict:** recognition is not the cause, and the ar-primary setting is fine. Keep VAD 0.8 for now.

## 6. Translation comparison

### 6.1 Old free key (runs 1 and 2): results that depend on the free tier

- Run 1:
  - `gemini-3.5-flash` returned 0 answers out of 72: 429s, or "aborted" after two 10 s timeouts.
  - `gemini-3.1-pro-preview` returned 404.
  - flash-lite was refused (429) on about 15 % of calls.
- Run 2 found why:
  - The flash quota was `GenerateRequestsPerDayPerProjectPerModel-FreeTier`, limit **20 per day**, retry in 14 h.
  - A burst of 20 requests to a model the engine does not use was refused at request 18 with `GenerateRequestsPerMinutePerProjectPerModel-FreeTier`, limit **15/min**.
  - 3.8-flash: 10 s timeout, then 503.
- Paced flash-lite (one call per ≥ 3 s, no 429 at all) was bimodal:
  - 0.25–2 s, or 4.5–9.8 s before the first byte (`headersMs`), on 15 of 39 calls.
  - Plus one stall in the middle of a stream (first token 1.8 s, end 7.8 s) and one 503.
- **These free-tier latencies and failures no longer apply.**
- The word-level errors of flash-lite do not depend on the tier. The model made the same kinds of error on both keys:
  - free: 10 of 66 outputs (15 %)
  - paid: 5 of 27 (19 %)

The first natural-Arabic prompt line (run 1, on flash-lite, 20 outputs):
- More spoken Arabic: «ممكن أرى هويتك من فضلك؟», «إخباري», «هذه الأوراق».
- But it drifted into Levantine twice: «هاد الجاكيت بمئتين وخمسين ليرة، بس إذا بتدفع كاش…», «عم بعتلك العنوان».
- And added garbage once: «…عشرة بالمية نصف بالمئة».

The refined line (run 2, flash-lite):
- Fixed dialect, times («التاسعة والنصف»), deadlines («قبل يوم الاثنين») and the polite plural.
- But **dropped sentences** on flash-lite: T7 became only «هل ستكون في المنزل في ذلك اليوم؟» twice, and T2 ended «ورقة الهوية أيضاً».
- Hence the final variant below adds a "translate everything" line.

### 6.2 Paid key (run 3): the comparison

- Material: 9 sentences, the engine's own recognised text with one exchange of context.
- Repeats: 3 for flash-lite and flash; 2 for the stronger model.
- Calls were sequential and interleaved across configurations.
- Stronger-model probe:
  - `gemini-3.1-pro-preview`: 404, not served to this key.
  - `gemini-3.8-flash`: refuses `minimal` with HTTP 400. At `low`, first token 1.2–1.6 s, so admitted.
  - `gemini-3.7-flash` at low: median 1.76 s, so not admitted.
- Time to first token and to the end are in seconds. "Accuracy errors" counts outputs with at least one wrong word, non-word, foreign script, wrong name, time or meaning, an omission, an untranslated output or a failure.

| Configuration | Prompt | n | HTTP attempts | First token median / p90 / max | End median / p90 / max | Accuracy errors | Mean characters |
|---|---|---|---|---|---|---|---|
| flash-lite, minimal (**now**) | engine | 27 | 27×200 | **0.37 / 0.46 / 0.53** | **0.51 / 0.61 / 0.67** | **5 (19 %)** | 97 |
| flash-lite, minimal | natural | 27 | 27×200 | 0.36 / 0.50 / 0.54 | 0.50 / 0.67 / 0.68 | 4 (15 %) | 104 |
| 3.5-flash, minimal | engine | 27 | 27×200, 2 timeouts | 1.37 / 6.30 / 16.98 | 1.64 / 6.45 / 17.58 | 6 (22 %) | 97 |
| 3.5-flash, minimal | natural | 27 | 27×200, 3 timeouts | 1.10 / 12.57 / 12.73 | 1.56 / 12.69 / 12.97 | 8 (30 %) | 98 |
| 3.5-flash, low | engine | 27 | 27×200, 3 timeouts | 1.61 / 12.49 / 17.35 | 1.77 / 12.59 / 17.48 | 0 | 96 |
| 3.5-flash, low | natural | 27 | 26×200, 3 timeouts (1 failed) | 1.05 / 3.77 / 12.52 | 1.28 / 3.93 / 21.56 | 6 (22 %) | 100 |
| **3.8-flash, low** | engine | 18 | 18×200 | 1.73 / 2.57 / 2.71 | 1.87 / 2.57 / 2.83 | **0** | 97 |
| **3.8-flash, low** | **natural** | 18 | 18×200, 1 timeout | 1.58 / 8.61 / 13.12 | 1.69 / 8.73 / 13.25 | **0** | 100 |

- Zero 429s in the whole run (240 Gemini attempts, including the burst and the probes). The "timeouts" are no first byte within 10 s, after which the SDK retries once; it is Google being slow, not a refusal.
- Tokens per call: about 283 in and 40 out (engine prompt); 516 in and 38 out (natural). Thinking tokens were reported as 0 at both levels.
- Spend for the whole of run 3 at upper-bound list prices: $0.049.

**The accuracy errors, one by one:**

- **flash-lite, engine prompt:** T6 ×2 and T9 ×3 «نتلتقي» (a non-word); T6 ×2 also «Kadıköy»/«Kadıköy'deki» in Latin script inside the Arabic.
- **flash-lite, natural prompt:**
  - T4: Hebrew letters in «شخصיות».
  - T7: order reversed and wrong voice («…سيأتي المصلح يوم الخميس، لقد عطل المرجل»).
  - T8: invented clause «على هذا الرقم الذي تتصل منه».
  - T9: invented alternatives «تعطل السباك أو المُرجل الحراري/الكومبي».
- **3.5-flash, minimal, engine prompt:**
  - T4: «إقامة الوظيفة» (work residence; wrong).
  - T5: «هوتكم» (misspelled).
  - T7 ×3: non-words for "kombi" («الكيلدر», «السطاطة», «الـكوديما»), one of them all in Levantine dialect («عطلانة… رح يجي… هداك اليوم»).
  - T9: «سيعود الفني» ("will come back").
- **3.5-flash, minimal, natural prompt:**
  - T1: «إذا أردت التأخر» ("if you want to be late").
  - T2: «السابعة والنصف» (wrong time).
  - T3: «نقعاً».
  - T4 ×2: «izin» and «permit» in Latin script.
  - T7: «الفيّان».
  - T9 ×2: Mehmet renamed «مهند» and «أحمد».
- **3.5-flash, low, natural prompt:**
  - T2: «الرابعة والدقيقة الثلاثين» (wrong time).
  - T6 ×2: Mehmet renamed «أوفوك».
  - T7 and T8: returned untranslated Turkish.
  - T8: one call failed after two 10 s timeouts.
- **3.8-flash:** none.

**Naturalness, by configuration:**

- **flash-lite + engine prompt (what runs now):**
  - Bureaucratic and literal: «فيرجى إعلامنا مسبقاً», «يجب إحضار هذه حتى يوم الإثنين», «إذن الإقامة».
  - Switches between singular and plural you (عليكم/تأخرتم/ستكونون).
  - Guesses a female listener in 4 of 27 outputs (أحضري، ستكونين).
  - Times in digits («9:30», «09.30», «15:00»), which the TTS then mispronounces.
  - This matches the owner's "correct but not high quality".
- **flash-lite + natural prompt:** clearly better register.
  - «يُرجى إبلاغي مسبقاً», «قبل يوم الاثنين», «الساعة التاسعة والنصف», «بمئتين وخمسين ليرة… عشرة بالمئة», singular masculine.
  - Still says «أهلاً» for the phone's «ألو» and keeps some «من أجل».
  - The errors above remain.
- **3.5-flash:** decent phrasing («تصريح الإقامة… بحلول يوم الاثنين»). But its vocabulary is unstable, and with the natural prompt it invents names and times. It also has a heavy latency tail. **Not suitable.**
- **3.8-flash, engine prompt:** natural and correct.
  - «إذا كنت ستتأخر، يرجى إخباري مسبقاً», «لطلب تصريح الإقامة، يلزمك… يجب أن تحضرها بحلول يوم الإثنين», «سخان الغاز معطل», «بمئتين وخمسين ليرة».
  - It still guesses a female listener in T2 (×2) and keeps «15:00».
- **3.8-flash + natural prompt: the best.** Consistent singular masculine, times in words, idiomatic, and nothing dropped. Examples:
  - «الدكتورة عائشة في انتظارك غداً في الساعة التاسعة والنصف صباحاً. وأحضر هويتك معك أيضاً.»
  - «هل يمكننا أن نلتقي غداً في الساعة الثالثة بعد الظهر في مكتب كاديكوي؟»
  - «جهاز التدفئة معطل. الفني سيأتي يوم الخميس، فهل ستكون في البيت ذلك اليوم؟»
  - «سعر هذه السترة 250 ليرة، لكن إذا دفعت نقداً يمكنني أن أعمل لك خصماً بنسبة 10 بالمئة.»
  
  Remaining weaknesses: prices sometimes stay in digits (fixed by TTS normalisation, §7), and once «سخان التدفئة» for kombi, which is acceptable.

**One sentence across configurations.** T4: «İkamet izni başvurunuz için … bunları pazartesiye kadar getirmeniz gerekiyor.»
- **Now:** «لطلب إذن الإقامة، تحتاج إلى نسخة عن جواز السفر، وصورتين شمسيتين، وعقد الإيجار الخاص بك. يجب إحضار هذه حتى يوم الإثنين.»
- **3.8-flash + natural:** «من أجل طلب تصريح الإقامة، تحتاج إلى صورة عن جواز سفرك، وصورتين شخصيتين، وعقد الإيجار. ويجب أن تحضر هذه الأوراق بحلول يوم الإثنين.»

The full outputs of every call are in the log commits `1bd3f80`, `b58fd1d` and `4afa301` of mahfazapay, as rows `TR|`, `CMP|` and `CMP3|`.

### 6.3 The natural-Arabic prompt variant (as tested in run 3)

It replaces only the engine's line `- Write the Arabic in simple Modern Standard Arabic.` in `buildSystemPrompt`. Every other line, the context turns and the ⟦ ⟧ markers are unchanged.

```
- Translate everything the person said, every sentence and every detail, in the same order; never drop, shorten or summarise anything.
- Write the Arabic as a fluent native speaker would say it aloud in this situation: clear, everyday Modern Standard Arabic that sounds spoken, not written, and that any Arab understands. Never use dialect words, even when the other person speaks dialect.
- Rebuild each sentence in natural Arabic word order and idiom instead of following the Turkish structure (for example "-e kadar" before a deadline is قبل or بحلول, not حتى), and avoid stiff or bookish words.
- The Turkish polite "siz" to one person is respect, not plural: address one person in the singular, in the masculine unless the conversation shows the listener is a woman.
- Say clock times the way Arabic speakers say them (14.30 → الثانية والنصف بعد الظهر); keep amounts, prices and percentages as the speaker said them.
- Render Turkish titles the way Arabic speakers use them (Fatma Hanım → السيدة فاطمة, Ali Bey → الأستاذ علي) and write place names in their usual Arabic spelling (Beşiktaş → بشكتاش).
```

Two notes on this variant:
- The "masculine unless…" default is a guess about the owner. A setting for the user's grammatical gender, sent to the engine, would be the proper fix.
- The time line conflicts on purpose with the engine's "keep numbers as the speaker said them". The recogniser writes "saat üçte" as «15.00», so writing «الثالثة بعد الظهر» restores what was actually said.

## 7. The spoken Arabic

**Run 1 round trip.** The engine's own Arabic audio was fed back to an Arabic-only recogniser:
- Sentences without digits came back with WER 0.10 on average, and 0 for most.
- 8 of the 9 utterances containing a time or price in digits came back with the number lost or changed:
  - «09:30» → «الساعة .» (twice), and «30:00»
  - «250» → «200», «مية اثنين وخمسين», «مية وخمسين»
  - «15:00» → «خمسة عشر شعيف», and «5:00»

**Run 3, numbers in digits vs words.** Engine TTS request (eleven_flash_v2_5, man-calm, rate 1), heard back in Arabic:

| Sentence | Digits | Words | Digits + `apply_text_normalization: "on"` |
|---|---|---|---|
| N1 …الساعة 09:30 | heard «الساعة 3:00» ✗ | «التاسعة والنصف» ✓ | «التاسعة والنصف» ✓ |
| N2 …بـ 250 ليرة | «150 ليرة» ✗ | «بمئتين وخمسين ليرة» ✓ | «250 ليرة» ✓ |
| N3 …الساعة 15:00؟ | «15:00 لي» (extra syllable) | ✓ | — |
| N4 …بنسبة 10% | ✓ | ✓ | — |
| N5 الإيجار 12500 ليرة | «1500 ليرة» ✗ | ✓ | — |

Normalisation was accepted on this model (HTTP 200). I did not measure its effect on the time to first audio byte.

**Length of the spoken Arabic (run 2).** Compared with the Turkish speech, median ×1.96 (range 1.56–2.76). Per setting:

| Text | man-calm 1.0 (default) | man-calm 1.15 | woman-clear 1.0 | Natural text, man-calm 1.0 |
|---|---|---|---|---|
| T2 (Turkish 4.2 s) | 9.18 s | 8.14 | 7.36 | 7.16 |
| T4 (Turkish 9.0 s) | 15.24 s | 13.32 | 13.44 | 13.00 |

## 8. Server log summary (engine, counts and times only)

Since 08:00 UTC, before the tests:

| Hour | open | hello | final | translated | dropped (noise) | dropped (echo) |
|---|---|---|---|---|---|---|
| 08 | 3 | 2 | 5 | 5 | 1 | 0 |
| 09 | 5 | 5 | 11 | 11 | 0 | 6 |
| 10 | 1 | 1 | 3 | 3 | 1 | 1 |
| 11 | 2 | 2 | 4 | 4 | 1 | 1 |
| 12 | 2 | 2 | 8 | 8 | 1 | 2 |
| 14 | 1 | 1 | 8 | 8 | 0 | 0 |
| 16 | 2 | 2 | 6 | 3 | 3 | 0 |
| 17 (to 17:16) | 2 | 2 | 11 | 10 | 5 | 0 |

There were no `stt_drop`, `translation_failed` or `tts_failed` events, and `ip_limited` ×5.

Sessions since 12:00:

| # | Start | Length | Finals | Translated | Translation median / max (s) | Final → translated max | Dropped noise / echo |
|---|---|---|---|---|---|---|---|
| 1 | 12:32 | 72 s | 8 | 8 | 0.62 / 2.9 | 2.9 | 1 / 2 |
| 2 | 12:33 | 13 s | 0 | 0 | — | — | 0 |
| 3 | 14:41 | 53 s | 8 | 8 | **5.06 / 8.99** | 10.96 | 0 |
| 4 | 16:26 | 53 s | 5 | **2** | **13.48 / 13.88** | 13.88 | 3 / 0 |
| 5 | 16:44 | 23 s | 1 | 1 | 0.86 | 0.86 | 0 |
| 6 | 17:09 | 44 s | 1 | 1 | 0.38 | 0.38 | 2 / 0 |
| 7 | 17:10 | 103 s | 10 | 9 | 0.59 / 5.37 | 5.81 | 3 / 0 |

Distributions since 12:00:
- translation alone: median 0.86 s, p90 **7.51 s**, max 13.88 s (n=29)
- final → translated: median 1.08 s, p90 9.71 s
- synthesis end: median 0.17 s
- final text: median 10 characters, p90 41
- **25 % of heard utterances were dropped**: 9 as noise, 2 as echo, of 44

Session #4 at 16:26 looks like the call test:
- 3 of 5 finals were never translated before the session ended. Each translation in the serial queue took 13.5 s and blocked the next, and no `translation_failed` was logged because the jobs were cancelled at close.
- 3 more utterances were dropped as noise.

After the switch to the paid key:
- The owner's session at 18:11 had 5 finals, all translated in 0.34–0.48 s.
- But 4 of 9 heard utterances were dropped (3 noise, 1 echo).
- The engine restarted at 18:01 (redeploy) and was healthy throughout. My runs caused no restart.

## 9. The iPhone speakerphone path (from the app code; not measurable from the server)

**How the app captures audio:**
- `AVAudioSession` uses `.playAndRecord`, mode `.voiceChat`, `[.defaultToSpeaker, .allowBluetoothHFP]`.
- `inputNode.setVoiceProcessingEnabled(true)`: Apple's voice processing, which applies echo cancellation, noise suppression and automatic gain, tuned for one talker close to the phone.
- The tap is converted to 16 kHz mono and sent as 40 ms frames.
- The microphone is **not gated** while the app speaks. `onFrame` sends whenever `running`.
- `PCMPlayer` plays clips one after another, so playback lag adds up.

**During a call:**
- No iPhone app can capture the microphone during a cellular call. So the owner held a second phone on speaker next to the iPhone, as the app's docs also say.
- The iPhone then hears far-field, band-limited (300–3400 Hz) and codec-compressed speech from a small loudspeaker. Apple's noise suppressor treats that kind of sound as background.
- The app's own Arabic plays from the iPhone loudspeaker over the next Turkish sentence. Echo cancellation removes most of it, and what remains is mixed with the caller's speech.

**What the server-side simulation shows:**
- The channel itself is harmless: telephone band, μ-law, loudspeaker, room, −28 dB, 6 dB SNR all gave WER 0.02 with no losses.
- So the 25 % (and at 18:11, 44 %) of utterances dropped as "noise" or "echo" must come from what happens on the phone:
  - the voice processing (suppression and gain)
  - overlap with the app's own playback
  - or real background sounds
- "Noise" here means the recogniser showed a partial hypothesis and then withdrew it. That is typical of weak or garbled audio.

**Proposal**, to test on the iPhone; it is not measured:
- A "speakerphone / other phone" mode with voice processing off: mode `.default` or `.measurement`, `setVoiceProcessingEnabled(false)`.
- Plus a mic gate while the app is playing.
- Effect: the iPhone stops suppressing the other phone's speech and stops hearing itself.
- Risk: no double-talk while the app speaks. Needs a device A/B with the same call, counting finals vs noise drops in the engine log.

## 10. Recommendation

**One configuration:**

1. **Model** (configuration only, no code): `TRANSLATION_MODEL=gemini-3.8-flash`, `GEMINI_THINKING_LEVEL=low`.
   - This model answers HTTP 400 to `minimal`. If the model is switched without the level, every translation fails.
   - The flagged-word alternatives use the same model.
2. **Prompt** (code, `engine/src/translate/prompt.ts`, the `to === "ar"` line): replace it with the variant in §6.3.
3. **TTS** (code, `engine/src/tts/elevenlabs.ts` body): add `apply_text_normalization: "on"`.
4. **Recogniser**: keep `STT_SILENCE_MS=800`.

**Measured result**, run 3, paid key, 3.8-flash with the natural prompt:
- 0 accuracy errors in 18 outputs; 0 in 36 counting the engine prompt too. Compare 5/27 and 4/27 for flash-lite.
- The most natural Arabic of all the configurations (§6.2).
- First token 1.58 s median. Across both prompts: 1.68 s median, 2.39 s p90, with 2 of 36 calls slow (8.6 s, and 13.1 s after a timeout and retry).
- End of speech → first audio ≈ 3.0 s median, against ≈ 1.75 s with flash-lite on the paid key. On the free key the owner got about 2 s median and about 9 s p90.
- Numbers spoken correctly, 2 of 2 with normalisation, against 0 of 2 without.

**Cost:**
- Gemini at upper-bound list prices: about $0.0003 per utterance, around $0.10 per busy hour, against $0.00006 for flash-lite.
- No extra ElevenLabs cost expected from normalisation.

**Risk:**
- About +1.2 s per sentence against flash-lite.
- An occasional 8–13 s stall (about 6 % of calls). Follow-up: the hedge from §4 (if no first token by 2.5 s, also ask flash-lite and take whichever answers first). It would cap that tail at about 3 s.
- Normalisation latency is not measured. Check `audio.start` timing after the change.

**If the owner prefers speed:**
- Keep `gemini-3.5-flash-lite` / `minimal`, with the same prompt and TTS change.
- 0.50 s median, 0.67 s maximum.
- About 1 in 7 sentences has an odd or broken word.

**Not recommended:**
- `gemini-3.5-flash`, at either level: slow tail with 10 s timeouts, and with the natural prompt it invents names and times.
- VAD 0.5 s, because it splits Arabic.

**For calls, also:**
- (a) Owner settings now: voice "clear", rate "fast". Together they make the Arabic audio about 25 % shorter, so the queue lags less.
- (b) The speakerphone mode in §9, after a device test.
- (c) Later, an early cut on stable punctuated partials. It measured about 10 s earlier for a nonstop speaker.

**Privacy:** per Google's Gemini API terms, free-tier content may be used to improve Google's products and paid-tier content is not. The switch to a paid key therefore also matters for real conversations.

**To repeat the comparison later:** restore the task from `2fe888b` (`git show 2fe888b:deploy/ops/task.sh`). Its candidate list is resolved from the key's model list at run time. It does not open engine sessions, so it does not show in the session counts.

## 11. Spend and housekeeping

**ElevenLabs:**
- The account counter (Creator tier) read 6,448 credits used before run 2, 6,994 before run 3, and 7,015 after run 3.
- The 546 credits between 17:53 and 18:08 cover run 2, the redeploy's voice check and the owner's 18:01 session, about $0.12 at Creator rates.
- Run 1 was about twice run 2 in speech characters and about ten times in recogniser audio. Estimate $0.3–0.6.
- Run 3 used 439 characters and 19 s of audio.

**Gemini:** free for runs 1–2; run 3 at most $0.05.

**Total:** roughly $0.5–0.8.

**On the server:**
- The engine was never restarted by these runs, and its health was the same before and after each.
- Nothing was written outside the container's memory.
- `deploy/ops/task.sh` in mahfazapay is left holding run 3, the last experiment.

**This report:** the file sits directly in `.superpowers/`, which git currently shows as untracked (only `sdd/` carries its own ignore file). Do not `git add -A` in turcuman-ios while it is there.
