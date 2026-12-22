# Tercüman: quick turns and echo after the change, 2026-12-22

This measures the live engine at Turcuman `b7a6008`, deployed 07:11 UTC by mahfazapay `0afc4d1`. It is the same method and the same material as the "before" runs in `2026-12-22-language-overlap-diagnosis.md`: ElevenLabs TTS in native voices, talking to `127.0.0.1:8080/v1/session` as the app does (auto, mine=ar, guest=tr, voice calm), 40 ms frames in real time, playback reports, and echo of the engine's own speech mixed back into the microphone. The runs are read-only. The engine did not restart (start time 07:07:40, the same before and after both runs).

## 1. Before / after

| Scenario | Before | After |
|---|---|---|
| S1 Turkish opens (6 sessions, 24 turns), right speaker and direction | 24/24 (2 Arabic sentences cut at a comma) | **24/24** (0 cut) |
| S2 alternating at 1.2 s (3 sessions, 24 turns) | 22/24, both misses «ألو؟» → guest/tr | **22/24**, the same «ألو؟» ×2 |
| S3 quick turns at 0.3 s and 0.6 s (S2a ×2, S2b ×1, 30 turns): finals | 8 | **29** |
| S3: turns with the right speaker and direction | about 19 | **29/30** |
| S3: turns inside a segment of the wrong language | 11/30 | **1/30** (owner's «ألو» inside the guest's «Selamünaleyküm. Alo. Alo.») |
| S3: first translation after the first word | final at +14.7/+17.3/+15.3 s, translation about 1.7 s later | +18.0 / +19.0 / about +20 s (not better) |
| S3: last piece translated / last piece spoken | translation done about 2 s after the final (2–4 pieces) | last translation +34.9/+36.9/+34.1 s; last spoken piece ends **+35.9/+37.9/+35.0 s** (worse) |
| S4 echo (12 sessions, 48 turns): finals with echo merged in / pure echo translated back / real turns lost | 15 / 8 / 3 (2 feedback loops) | **7 / 4 / 1** (0 loops) |
| S4 echo drops / `echo_trimmed` lines; no-echo controls | 18 / —; controls clean | 14 / 11; controls clean (8/8) |

## 2. What improved, what did not, what got worse

**Improved:**
- **Merged quick turns.** Every turn inside one recogniser commit now gets its own final: 29 finals for 30 turns, against 8 before. 10 of 10 were right in both S2a sessions at 0.3 s and 0.6 s gaps. Turns in a segment of the wrong language fell from 11/30 to 1/30. The `split` field in the log shows the cutting: 9, 9 and 7 pieces.
- **Turkish «Merhaba» written in Arabic script.** It is no longer swallowed into the owner's segment. In this run the recogniser wrote it in Latin (it is not the segmenter that fixes this).
- **Echo:**
  - Merged echo: 15 → 7. Pure echo translated back: 8 → 4. Real turns lost: 3 → 1. Feedback loops: 2 → 0.
  - With the reply 1.0 s after playback, all 4 sessions are now clean (before: 1 merge, 6 leaks and 1 lost turn).
  - With the reply 0.3 s after playback (r3 at −20 and −12 dB, r2 at −6 dB), 3 sessions are clean, with the echo trimmed off the head (`echo_trimmed` 46–74 characters).
- **Arabic sentences no longer cut at the comma.** AM1 and AM3 were split 3 times in S1 and S2 before; now 0 times.

**Not improved:**
- «ألو؟» from the owner is still guest/tr (2 of 2 in S2, and 1 in S3).
- **The delay of quick exchanges.** Nothing is translated until the speakers pause for 0.8 s. The first translation came at +18–20 s, the same as before.

**Got worse:**
- **The end of a quick exchange is spoken later.** There are now 9–10 pieces in the queue instead of 2–4. Each is translated and spoken one after another (about 1.7 s per piece), so the last spoken piece ends 35–38 s after the first word. Before, the last translation came about 17–20 s after the first word. Each piece is correct, but the exchange takes roughly 15–18 s longer to finish.
- **One S4 session got worse than before:** r2 at −20 dB with the talker starting 1 s into playback was clean before, and now has 1 merged fragment and 1 one-word leak. Across all 12 sessions the totals went down. With one session per cell, this is within run-to-run variation.

## 3. New scenarios

**a. A long reply (TM1 and TM2, about 7.5 s) starting 0.3 s after playback, then the owner replies 0.3 s after the next playback.**

| Echo | Turns | Right | Echo merged | Echo translated back | Lost | `echo_trimmed` (head chars) | Echo drops |
|---|---|---|---|---|---|---|---|
| −20 dB | 3 | 3 | 0 | 0 | 0 | 62, 135 | 1 |
| −12 dB | 3 | 3 | 0 | 0 | 0 | 56 | 2 |
| none | 3 | 3 | 0 | 0 | 0 | — | 0 |

Both Turkish sentences stayed whole in one guest/tr final in every session, and the translation was complete.

**b. A monologue (TM1, TM2, TM3 with 1.0 s pauses) that is still going when the translation of sentence 1 plays, then an Arabic reply.**

| Echo | Turns | Finals | Right | Echo translated back | Lost | Note |
|---|---|---|---|---|---|---|
| −20 dB | 4 | 4 | 4 | 1: «صيانة الشقة.» (misheard tail of «لمعاينة الشقة»), translated «Dairenin tadilatı.» | 0 | TM2 and TM3 merged into one final: the echo filled the 1 s pause. `echo_trimmed` 63/25. |
| −12 dB | 4 | 3 | 4 | 0 | 0 | TM2 and TM3 merged; 2 echo drops while playing |
| none | 4 | 4 | 4 | 0 | 0 | — |

**c. The owner's Arabic with brand names and Turkish loan words** (6 sentences × 2 voices, clean, no echo).

| Word said | How the recogniser wrote it (M / W) | One utterance, me/ar? |
|---|---|---|
| الواتساب (WhatsApp) | «الـ WhatsApp» / «الـ WhatsApp» (Latin) | yes / yes |
| Google | «Google» / «Google» (Latin) | yes / yes |
| رانديفو (randevu) | «rendez-vous» / «rendez-vous» (Latin) | yes / yes |
| الكيملك (kimlik) | «key lock» / «Kimlex» (Latin) | **M: no.** Split into «نسيت الـ» me/ar, «key lock» **guest/tr** (translated «قفل المفتاح»), «تبعي بالبيت.» me/ar. W: yes. |
| الإقامة (ikamet) | «الإقامة» / «الإقامة» (Arabic) | yes / yes |
| Mehmet Yılmaz (Latin in the text) | «مهمة يلماز» / «مهمة يلماز» (Arabic; the translation restored «Mehmet Yılmaz») | yes / yes |

11 of 12 sentences stayed one owner utterance. The failure was two consecutive Latin words («key lock»), which the segmenter cut off as a Turkish turn.

**d. Real replies that repeat what the app just said** (no echo fed, so anything removed is real speech; 2 sessions).

| Reply | App had just said | Kept | Lost |
|---|---|---|---|
| «Evet, yarın saat onda gelebilirim.» | «Yarın saat 10'da gelebilir misin?» / «Yarın saat onda gelebilir misin?» | 2/2, whole | 0 |
| «Tamam.» (guest) | «Tamamdır.» / no translation (the owner's «تمام» was dropped) | 0/2 right | 1 dropped as **noise**; 1 written «تمام.» and attributed **me/ar** |
| «250.» (guest) | «Ücret.» / «Fiyat nedir?» | 0/2 | 2 dropped as **noise** |
| (owner) «تمام.», «السعر؟» before them | — | 3/4 | 1 «تمام.» dropped as noise |

No `echo_trimmed` line and no echo drop fired in these sessions. The log shows only `dropped noise` with `play: false`. So the new echo cutting removed none of this real speech. The very short replies (0.3–0.5 s) were lost because the recogniser withdrew its hypothesis. Before the change I did not test single words right after a playback, so I cannot say whether this is new.

**Log fields** (all runs):
- `hello` carries guest=tr and mode auto as sent.
- `audio_in` peak −1 to 0 dB in every session.
- `final.split` counts match the per-turn cutting (S3: 9/9/7; Nc M: 2).
- `final.play` is true for the turns opened during playback (S4: 0–3 per session).
- `dropped` echo drops were all `play: true` in S4, while the echo drops in Na were `play: false` (opened just after playback).

## 4. What still leaks or is lost, and why

| Case (S4, after) | Shape |
|---|---|
| r2 −20 dB and r2 −12 dB, 0.3 s after: echo of «Merhaba, ilandaki daire için gelmiştim, hâlâ müsait mi?» kept before TM1 (both sessions) | The recogniser split the echo into two sentences («… gelmiştim. Hâlâ müsait mi?») where the app spoke one sentence with a comma. `echo_trimmed` fired (67 / 27 head chars), but the delivered final still starts with both echoed sentences (18 words). |
| r2 −12 dB, 0.3 s after: «Biraz daha yavaş konuşabilir misiniz lütfen?" Tamam, anladım…» | Misheard echo: the app said «Lütfen biraz daha yavaş…». The recogniser reordered the words, so the sentence does not match. |
| r2 −20/−12/−6 dB, 1 s into playback: «مرحبًا.» before the owner's reply (×3), and «هل يمكنني المجيء صباحًا لـ...» | A one- or two-word or cut-off echo fragment with no full stop before the reply, or only part of a spoken sentence. It is not a whole sentence of the spoken text, so the edge rule does not cut it. |
| r3 −12 dB, 1 s into: «عليك أن تدفع-» before AM2 | Same: a cut-off fragment. |
| Pure leaks (4): «مرحبًا.», «رؤية الشقة.», «معاينة الشقة.», «كهربائي عنك.» | All are one- or two-word fragments of the start or end of a translation, heard when the talker started 1 s into playback. They are too short or too partial to match, so they are translated (e.g. «Daireyi görmek.»). Nb −20 dB adds «صيانة الشقة.», a misheard fragment. |
| Lost (1): r2 −12 dB, 1 s into: TM3 | The Turkish talker spoke while the Turkish translation of AM2 was still playing. The utterance opened inside the echo window was dropped whole as echo (only a noise drop followed). |

Other cases:
- **S2 and S3, «ألو» from the owner:** only «alo» in the sentence gives no language, so the previous speaker decides. Twice the previous speaker was the guest. At session start (S2c) it also came out guest/tr.
- **Nc «key lock»:** the recogniser turned the Arabic loan word «كيملك» into two Latin words, and the segmenter cut them off as a Turkish turn.
- **Nd:** short Turkish replies of 0.3–0.5 s right after the app spoke («Tamam.», «250.») were withdrawn by the recogniser (noise, 3 of 4). One «Tamam.» was written in Arabic and given to the owner.

## 5. Commits

| Run | mahfazapay commit | Log commit | Window (UTC) |
|---|---|---|---|
| 4: S1, S2, S3, S4 matrix with controls | `cca047b` ops: Tercuman turns and echo after the change, scenarios S1-S4 (read-only) | `aee10aa` «سجل تشغيل الخادم (07:33 UTC)» | 07:18–07:33 |
| 5: new scenarios a–d | `9f27868` ops: Tercuman turns and echo after the change, new scenarios (read-only) | `5ac7c8d` «… (07:46 UTC)» | 07:37–07:46 |

`deploy/ops/task.sh` holds run 5, a read-only measurement. The deploy task is in its history at `0afc4d1`.

The S2b quick-turn session had a material defect: the TTS clip for «السلام عليكم.» (voice M) came out 4.0 s long with extra words. It produced one extra final («أي التحدي سيبقيك؟»), which I left out of the counts.

## 6. Spend

**ElevenLabs** (account counter `character_count`):

| Run | Before | After | Delta |
|---|---|---|---|
| 4 | 10,763 | 12,171 | 1,408 |
| 5 | 12,238 | 13,016 | 778 |

- Total 2,186 credits, inside the Creator quota (13,016 of 409,084). At list rate that is about $0.48.
- Engine recogniser audio (`audio_in.s` summed): 14.7 + 8.0 = about 23 min, at most about $0.18 if billed separately.

**Gemini:** about 150 translations on `gemini-3.8-flash`, at most about $0.05.

**Total:** about $0.7 at list prices (upper bound).
