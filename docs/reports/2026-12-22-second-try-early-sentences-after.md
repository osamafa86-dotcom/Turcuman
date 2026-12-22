# Tercüman: second try and early sentences after the change, 2026-12-22

Read-only measurement of the live engine, as the app talks to it, with synthetic speech only (ElevenLabs voices, the sentences of the earlier runs). Two configurations were measured:

- **Early sentences ON** (Turcuman `736b81a`, deployed 15:47 UTC by mahfazapay `6553dc2`; the engine came up at 15:43:45): runs R0 and R1. The controller turned early sentences off after R1, so this configuration is **no longer live**. Its results are in section 6.
- **Early sentences OFF, second try ON, number rules in** (Turcuman `5ef24f2`, deployed 16:52 UTC by mahfazapay `c3599bf`; the engine came up at 16:47:48): run R2. This is the engine the owner uses now; sections 2 to 5 describe it.

The engine did not restart during any run. The plan, the commits and what the budget cut are in section 9.

## 1. The facts the decisions rest on

**Early sentences (R1, no longer live): the app translated its own voice far more often than after plan 07.** In the same echo matrix (12 sessions, 48 turns, the app's speech fed back into the microphone at −20, −12 and −6 dB), 26 finals were the app's own speech, translated back and spoken, against 4 after plan 07. A translated-back sentence was itself translated back again in 2 of the 12 sessions (one chain ran 4 rounds), against none. Real turns lost were 2, plus 1 given to the wrong speaker, against 1. The shapes were: short spoken pieces whose echo is one or two words (17 of the 26), an utterance already open when the app starts to speak whose echo sentence then goes out early untested (5), and an echo run cut into early pieces that "open" after their playback window has closed (4). The harness overlapped the echoes of two pieces spoken back to back, which a phone does not do; 8 of the 26 follow such an overlap, so the comparison is 18–26 against 4. What early sentences bought was the first translation of a long turn after 3.9–4.7 s (Turkish) or 8.0–8.2 s (Arabic) instead of after the final pause, with no word lost or doubled in clean speech.

**The live engine (R2, early OFF): the echo figures are those of plan 07 again, and the short replies are no longer lost.** Echo matrix: 7 finals with echo merged in, 4 pure-echo finals translated back, 0 real turns lost (after plan 07: 7, 4, 1). Short replies after the app speaks: 0 of 45 dropped as noise (before: 25 of 90); the second try ran 10 times in those sessions and returned the text 10 times. The deploy case: 11 of 11 decided trials heard (before: 2 of 11).

## 2. Before / after, the live configuration (R2)

"Before" is `2026-12-22-early-sentences-and-withdrawals.md` for A and B (engine `b7a6008`) and `2026-12-22-turns-and-echo-after.md` for E and G.

| Scenario | Before | After (R2) |
|---|---|---|
| A (i) short reply 0.3 s after playback: dropped as noise | 8 of 30 | **0 of 15** (14 right speaker, 1 on the wrong side) |
| A (ii) 2 s after playback: dropped as noise / no trace | 12 / 1 of 30 | **0 / 1 of 15** (13 right speaker, 1 on the wrong side) |
| A (iii) `speak:false`, 0.3 s after the text: dropped as noise | 5 of 30 | **0 of 15** (14 right speaker, 1 on the wrong side) |
| A by word, lost in (i)–(iii) | «250.» 13 of 18, «Tamam.» 9, «Evet.» 2, «تمام.» 2, «نعم.» 0 | «250.» 0 of 9, «Tamam.» 0, «Evet.» 1 (no trace), «تمام.» 0, «نعم.» 0 |
| A `stt_second_try` | — | 10 in 9 sessions, all `text`; 453–687 ms, median 488; 2.8–3.2 s of audio |
| A `stt_empty_commit` | — | 0 |
| B deploy case, Arabic voice speaking Turkish | 0 of 6 | **5 of 5** decided (1 undecided) |
| B deploy case, native Turkish voices | 2 of 5 (1 undecided) | **6 of 6** |
| B `stt_second_try` | — | 6 in 12 sessions, all `text`; 587–649 ms; 4.5–5.0 s of audio |
| E echo matrix (12 sessions, 48 turns): finals with echo merged in | 7 | 7 |
| E pure echo translated back | 4 | 4 |
| E real turns lost | 1 | 0 (one turn lost 4 of its 10 words) |
| E a translated-back sentence translated back again | 0 | 0 (once its echo came back at the head of the next real final) |
| E sessions with none of these | 5 of 12 | 5 of 12 |
| E echo drops / `echo_trimmed` | 14 / 11 | 19 / 9 |
| E finals of one or two words in the language the app was speaking, `play:true` | not counted | 1 (2 more with `play:false`, see section 4) |
| E times the app's audio started inside speech being sent | not counted | 6 of 60 audio starts |
| G bare «250.» as a reply: a final, and spoken | 0 of 2 (noise) | 4 of 4 in G (2 sessions), 9 of 9 in A |
| G side of a «250.» written in digits | — | **3 of 5 on the asker's side** (wrong for a reply), 2 of 5 right |
| G the app's own number fed back | — | not dropped in the 1 case seen |
| D quick turns | 29 of 30 right | **not measured** (budget) |
| Two people at the same time | one speaker lost in 4 of 4 | **not measured on this configuration** (R1: 4 of 4, section 6) |

How the numbers were counted:
- **A and B:** one trial is one reply said after the other side's sentence. "Right speaker" is a final with the reply's language and side; "dropped as noise" is a `dropped{noise}` and no final within 2 s; "no trace" is no message at all within 5 s. A trial is "undecided" when the script stopped before the recogniser's commit was due.
- **Merged:** a final that carries a turn that was said and at least two words of the app's own earlier speech in that language. **Pure echo translated back:** a final made only of words of what the app had spoken, which got a translation. **Lost:** a turn none of whose finals carries half of its words. I read every final of the echo sessions; the word shares came from a script with the folding of the earlier harness.
- **Engine-log numbers** come from the log lines of each test session, matched by a hash of the session id.

## 3. What improved, what did not, what got worse (live configuration)

**Improved:**
- **Short replies.** No reply was dropped as noise in 45 trials. The first link still answered 10 of the 45 with an empty commit («250.» 5 times, «تمام.» 5 times); the second try returned the text every time, about half a second later. Before, 25 of 90 were dropped.
- **A bare number is speech.** All 13 «250.» replies became finals and were translated and spoken. Before, 13 of 18 were lost in A and 2 of 2 in the echo run.
- **The deploy case.** The Turkish sentence after the app's own speech was heard in 11 of 11 decided trials. In 6 of them the first link committed nothing and the second try (4.5–5.0 s of audio, about 0.6 s) brought it back.
- **No real turn was lost in the echo matrix** (1 after plan 07).

**Not improved:**
- **Echo.** Merged 7 and translated back 4, as after plan 07. Each cell is one session; which cells fail has moved, the totals have not.
- **One reply left no trace** («Evet.», 2 s after playback): no partial, so no second try. The second try only answers an empty commit that follows a partial.

**Got worse, or new:**
- **A reply written in digits goes to the wrong side.** The rule gives a digits-only text to the previous speaker. A number said in answer to the other person's question is then given to the person who asked: 3 of 3 such replies in A (guest's «250.» shown as the owner's and spoken in Turkish). The 2 that came out right did so for other reasons (section 4).
- **The app's own number is not always caught.** The app said «٢٥٠» aloud, the recogniser wrote it in words («مئتان وخمسون.»), and it was translated back. One case.

## 4. The live configuration in detail

### A. Short replies (9 sessions, 45 scored replies, 57 finals)

| Condition | Trials | Right speaker | Wrong side | Dropped as noise | No trace |
|---|---|---|---|---|---|
| (i) 0.3 s after playback | 15 | 14 | 1 | 0 | 0 |
| (ii) 2 s after playback | 15 | 13 | 1 | 0 | 1 |
| (iii) `speak:false`, 0.3 s after the text | 15 | 14 | 1 | 0 | 0 |

- The three "wrong side" replies are the same clip of «250.», written in digits and given to the owner.
- One reply («Evet.») came after a `dropped{noise}` of the same word 1.0 s earlier: the partial went empty, then the text arrived. Nothing was lost by it.
- **Material fault, as before:** two of the three «250.» clips are heard as other words («Kütüphane.», «Kütüvali.», «Güzeli.»; once «İki yüz elli.»). They are counted by speaker, not by words.
- Second tries by word: «250.» 5 of 9 trials, «تمام.» 5 of 9, the others 0.

### B. The deploy case (12 sessions)

The Arabic question, its spoken translation, then «Üçüncü kapıdan çıkın, durak sağ tarafta.».

| Voice | Trials | Heard, right speaker | Undecided | Second try used |
|---|---|---|---|---|
| Arabic voice speaking Turkish | 6 | 5 | 1 | 3 |
| Native Turkish voices | 6 | 6 | 0 | 3 |

The undecided trial: a phantom «نعم.» was dropped half a second into the sentence, and the script ended the session 2 s after that drop, before the commit was due. To spare speech, the script set `speak:false` before the Turkish reply; recognition does not depend on it.

### E. The echo matrix (12 sessions)

"r2" is AM1 / TM1 / AM2 / TM3 with voices M / W, "r3" is AM3 / TM2 / AM2 / TM3 with voices W / M. "Short" is a final of one or two words in the language the app was speaking: with `play:true` / all. "Over" is the number of times the app's audio started inside speech being sent.

| Session | Turns right | Merged | Translated back | Lost | Echo drops | `echo_trimmed` | Short | Over | What happened |
|---|---|---|---|---|---|---|---|---|---|
| r2 −20 dB, 0.3 s after | 4/4 | 1 | 0 | 0 | 2 | 0 | 0 / 0 | 0 | Two echo sentences kept before TM3 |
| r2 −20 dB, 1 s into | 4/4 | 2 | 1 | 0 | 0 | 1 | 0 / 1 | 1 | «أهلًا بك.» before AM2; «رؤية الشقة.» translated back, and its Turkish came back before TM3 |
| r2 −12 dB, 0.3 s after | 4/4 | 1 | 1 | 0 | 2 | 1 | 1 / 1 | 0 | Two echo sentences kept before TM1; «مرحبًا.» translated back; AM2 lost its first 4 words |
| r2 −12 dB, 1 s into | 4/4 | 0 | 0 | 0 | 1 | 1 | 0 / 0 | 2 | clean |
| r2 −6 dB, 0.3 s after | 4/4 | 1 | 1 | 0 | 2 | 2 | 0 / 1 | 0 | «Hâlâ müsait mi?» kept before TM1; «تمام، فهمت.» translated back |
| r2 −6 dB, 1 s into | 4/4 | 0 | 0 | 0 | 3 | 0 | 0 / 0 | 2 | clean |
| r3 −20 dB, 0.3 s after | 4/4 | 1 | 0 | 0 | 1 | 2 | 0 / 0 | 0 | One echo sentence kept before TM3 |
| r3 −20 dB, 1.0 s after | 4/4 | 0 | 0 | 0 | 3 | 0 | 0 / 0 | 0 | clean |
| r3 −20 dB, 1 s into | 4/4 | 0 | 0 | 0 | 1 | 0 | 0 / 0 | 0 | clean |
| r3 −12 dB, 0.3 s after | 4/4 | 1 | 0 | 0 | 1 | 2 | 0 / 0 | 0 | One echo sentence kept before TM3 |
| r3 −12 dB, 1.0 s after | 4/4 | 0 | 1 | 0 | 2 | 0 | 0 / 0 | 1 | The whole Arabic translation (10 words) came back and was translated |
| r3 −12 dB, 1 s into | 4/4 | 0 | 0 | 0 | 1 | 0 | 0 / 0 | 0 | clean |
| **Total** | **48/48** | **7** | **4** | **0** | **19** | **9** | **1 / 3** | **6** | |

Engine log for the 12 sessions: 60 finals, 19 with `play:true`, 1 split; 9 noise drops (phantom «نعم.», «Evet.», «Alo.» on silence, and one echo fragment); 1 second try (empty, 453 ms, on that echo fragment).

### G. Numbers (2 of the 6 planned sessions; echo at −12 dB)

| Reply | What the recogniser wrote | Final | Side | Spoken |
|---|---|---|---|---|
| «250.», Turkish voice, session 1 | «Kütüveli.» (the faulty clip) | yes | guest, right | yes |
| «250.», Arabic voice, session 1 | «فئة خمسين.» (misheard) | yes | owner, right | yes |
| «250.», Turkish voice, session 2 | «250.» | yes | guest, right | yes |
| «250.», Arabic voice, session 2 | «250.» | yes | owner, right | yes |

- **Why the Turkish «250.» of session 2 came out right:** it was first heard inside the echo of the question and dropped as echo. The segmenter had already counted that utterance as the guest's, so "the previous speaker" was the guest. In A, where no echo came between, the same reply went to the owner.
- **The app's own number:** in session 2 the app said the translation «٢٥٠.»; its echo was written «مئتان وخمسون.», given to the owner and translated back («İki yüz elli.»). The number rule compares digits; here the echo came back as words.
- Session 1 also lost the guest's question «Fiyatı ne kadar?»: the script said it while the app was speaking, 1.5 s after a point at which the previous reply's final had not yet arrived. This is a fault of the test.

## 5. What still leaks or is lost on the live engine, and why

| Case | Count | Shape |
|---|---|---|
| Echo kept at the head of a real turn, utterance opened **before** the app began to speak | 2 merged finals (4 echo sentences), 1 whole sentence and 1 two-word final translated back | After a commit the recogniser shows a phantom «نعم.» on silence and keeps it. That utterance is already open when the app starts, so the echo joins it and is tested against no playback window. |
| Echo sentence kept after a trim | 3 merged finals | The head was trimmed (23 or 40 characters) but one more echo sentence stayed: the app's text came back split into different sentences, or the app spoke two pieces. |
| Short fragments | «أهلًا بك.» and «Daireyi görmek-» merged; «مرحبًا.» and «رؤية الشقة.» translated back | One or two words, or a cut-off start, of a spoken sentence. Too short to match. «رؤية الشقة.» opened 0.2 s after the playback window had closed. |
| A real turn under the app's voice | 1 turn lost 4 of 10 words | The recogniser wrote the echo instead of the first words. |
| A reply with no partial | 1 of 45 | Nothing to retry. |
| A number in digits as a reply | 3 of 3 on the asker's side | The previous-speaker rule. |

The owner's own session (section 7) was on the early-sentences engine; no real session has been logged on the live one yet.

## 6. Early sentences ON (R1) — a configuration that is no longer live

"Before" is the state after plan 07 for the echo rows, the recogniser timelines of the withdrawals report for the monologue rows, and the 2026-12-22 diagnosis for two people at once.

| Scenario | Before | R1, early ON |
|---|---|---|
| Echo matrix (12 sessions, 48 turns): merged | 7 | 3 |
| Pure echo translated back | 4 | **26** |
| Real turns lost | 1 | 2, and 1 more on the wrong side |
| Sessions in which a translated-back sentence was translated back again | 0 | 2 of 12 |
| Sessions with none of these | 5 of 12 | 4 of 12 |
| Echo drops / `echo_trimmed` | 14 / 11 | 26 / 10 |
| Finals of one or two words, app's language, `play:true` | not counted | 10 |
| Times the app's audio started inside speech being sent | not counted | 7 of 94 audio starts |
| One person talking on (5 sentences) while the app speaks, echo fed back (4 sessions) | not measured | monologue whole in 4 of 4; 9 pure-echo finals translated back; 1 invented «نعم.»; reply after it right in 4 of 4 |
| One speaker talking on, text only: first translation after the speech began | 14.9–19 s to the first commit, then about 1.7 s | Turkish 3.9–4.7 s, Arabic 8.0–8.2 s (3 sessions each) |
| Last translation after the last word | about 2–3 s | 3.0–6.0 s (Turkish), 2.7–4.3 s (Arabic) |
| Finals that went out early | none | 42 of 48 |
| Words missing / said twice | — | 0 / 0 of 303 words in 6 sessions |
| The same monologue after 6 s of silence (4 sessions): missing / twice / second tries / second tries at 256,000 bytes | — | 0 / 0 / 0 / 0 |
| Two people at once, half overlap (4 sessions) | one speaker lost or reduced to a fragment in 4 of 4 | the same in 4 of 4; the first speaker's first sentence survived in 3 of 4 |

Echo matrix, session by session:

| Session | Turns right | Merged | Translated back | Lost | Note |
|---|---|---|---|---|---|
| r2 −20 dB, 0.3 s after | 4/4 | 0 | 3 | 0 | The echo of the Turkish translation went out early and was spoken in Arabic; then «أهلا بك.» and «أنا صاحب المنزل.» |
| r2 −20 dB, 1 s into | 3/4 | 1 | 2 | 0 | TM3 was written in Arabic letters, given to the owner and "translated" into Turkish |
| r2 −12 dB, 0.3 s after | 3/4 | 0 | 4 | 1 | AM2 left only «لو سمحت»; one echo went Arabic → Turkish → Arabic |
| r2 −12 dB, 1 s into | 4/4 | 1 | 2 | 0 | — |
| r2 −6 dB, 0.3 s after | 4/4 | 0 | 4 | 0 | — |
| r2 −6 dB, 1 s into | 3/4 | 1 | 2 | 1 | TM3 lost; only echo words came out |
| r3 −20 dB, 0.3 s after | 4/4 | 0 | 0 | 0 | clean |
| r3 −20 dB, 1.0 s after | 4/4 | 0 | 7 | 0 | Two spoken pieces were heard as one sentence and translated back; its echo again, 4 rounds |
| r3 −20 dB, 1 s into | 4/4 | 0 | 0 | 0 | clean |
| r3 −12 dB, 0.3 s after | 4/4 | 0 | 0 | 0 | clean |
| r3 −12 dB, 1.0 s after | 4/4 | 0 | 2 | 0 | «تمام.» and «فهمت.», the echo of the spoken piece «تمام، فهمت.» |
| r3 −12 dB, 1 s into | 4/4 | 0 | 0 | 0 | clean |
| **Total** | **45/48** | **3** | **26** | **2** (+1 wrong side) | The control without echo: 4/4, clean |

- **Engine log, 13 sessions:** 94 finals, 28 early, 35 with `play:true`; `early_reconciled` 19 (1 `whole`, 1 `frozen`); 1 second try (empty).
- **One person talking on with echo** (4 sessions): first translation +4.6 and +3.8 s (Turkish), +10.1 and +7.8 s (Arabic); 49 finals, 34 early; 10 echo drops. The leaks came after the last word, from the pieces still being spoken; the last piece was spoken 10–11 s after the Turkish speaker stopped.
- **Two people at once:** Arabic then Turkish over it: the Turkish speaker lost (0 of 11 words), an invented «Tamam.». Turkish then Arabic: first Turkish sentence only, 3 of 10 Arabic words, «فـ-فـ-». Arabic then Turkish: Arabic garbled («تمام النضارة.»), second Turkish sentence only. Turkish then Arabic at −6 dB: first Turkish sentence only, Arabic whole. The four turns after the overlaps were right.

## 7. The owner's real sessions

Both runs read the engine's own log before opening any test session. Numbers and codes only; the engine logs no text.

- **Before the redeploy (R0, early sentences ON):** 7 sessions, 6 of them the deploy task's own test, and **one real session**:
  - Started 16:17 UTC, 74 s, `guest=tr mode=auto speak=yes voice=man-calm rate=1`, close 1006.
  - `audio_in`: 56.8 s, 29.3 s above −40 dB, **peak 0 dB** (the microphone reached full scale).
  - 11 finals (8 owner/Arabic, 3 guest/Turkish), 4 with `play:true`, 3 early; words 1 / 2 / 4 / 5 (min / median / p90 / max).
  - **4 utterances dropped as noise, 3 of them opened while the app was speaking.**
  - **Second try: 2, both empty** (525 ms with 3.5 s of audio, 399 ms with 1.0 s), each followed by a noise drop.
  - Seconds 25.6–28.6: one stretch of his speech went out as four finals of 2, 1, 3 and 4 words. They were spoken one after another until about second 36; the utterances dropped at 33.1 and 34.2 s opened during that speech.
- **After the redeploy (R2, read at 17:02 UTC):** 6 sessions, all the deploy task's own test. No real session yet.

## 8. Method, and what limits these numbers

- **Harness:** the scripts of the earlier runs (`cca047b`, `9f27868`, `4c838f7`), merged into one. New: sessions are matched to their log lines by a hash of the session id; each session's messages are kept compressed in the log (`FIX` lines); a spend guard stops new sessions at a cap.
- **One session per cell** in the echo matrix. Differences of one or two between cells are within run-to-run variation.
- **Late turns.** When a turn's speech joins an utterance that opened before it (echo, or a phantom «نعم.»), the script does not find the turn's translation and starts the next turn after a 20 s timeout, 6–10 s after the app stopped. This is the earlier harness's behaviour: 7 of 36 timed turns in the plan-07 run, 9 of 36 in R2, 5 of 36 in R1. Those turns do not test the timing they were meant for.
- **R2, first turn of the six r2 sessions:** this take of the Arabic clip has a pause before its last two words, so the turn came as two finals and the app spoke two pieces. In the plan-07 run it was one.
- **Overlapping echoes.** The harness starts the echo of a spoken piece 0.2 s after its first audio arrives. When the engine sends a second piece before the first has finished playing, the two echoes overlap by 0.6–1.7 s; a phone plays them one after the other. This touches R1 most (8 of its 26 translated-back finals) and the first turn of R2's r2 sessions.
- **R1 only:** with early pieces the next speaker waited until no piece of the turn was open or untranslated. Its control session had 2 of 3 timed turns late, so it is a control for "no echo" only.
- **The end of a session** is cut when the last translation has arrived, not when it has finished playing, as in the earlier runs. The echo of the last translation is therefore only partly heard.
- **Not a real room:** synthetic voices, clean audio, a simulated echo path. The owner's session peaked at 0 dB, which none of these sessions do on purpose.

## 9. Runs, plan and what was cut

Prices as in the earlier reports: speech $0.22 per 1,000 credits, recognition $0.0078 per minute, Gemini $0.00035 per translation. The plan was written before each paid run.

| Run | Engine | Content | Planned | mahfazapay commit | Log commit | Window (UTC) |
|---|---|---|---|---|---|---|
| R0 | early ON | The engine's log of the sessions since the deploy | $0 | `bc0620c` ops: Tercuman real sessions since the deploy, from the engine's own log (read-only) | `4341c4a` «سجل تشغيل الخادم (16:25 UTC)» | 16:25:55 |
| R1 | early ON | Echo matrix (12 + 1 control), talking on with echo (4), two people at once (4), monologues as text (6), the same after 6 s of silence (4) | $0.57 expected, $0.82 upper | `cc1b14d` ops: Tercuman second try and early sentences after the change, echo matrix and one speaker talking on (read-only) | `2c99657` «… (16:47 UTC)» | 16:27:10–16:47:09 |
| R2 | early OFF | In the controller's order, inside a spend guard of $0.57: A (9 sessions), B (12), the echo matrix (12), G (6), quick turns (3 spoken), two people at once (4), quick turns as text (7) | at most $0.57 | `c7661e3` ops: Tercuman second try with early sentences off: short replies, the deploy case, echo matrix, numbers, quick turns (read-only) | `1b420f7` «… (17:17 UTC)» | 17:01:58–17:17:03 |

**Cut by the spend guard in R2:** 4 of the 6 number sessions, all quick-turn sessions (D) and the two-people scenario. The brief's C, F and three new echo shapes were dropped by the controller's new scope after the redeploy; C, F and the "talking on" shape were measured in R1 only. A ran with 15 trials a condition, not 30. No shadow recogniser was used: the engine's own `stt_second_try` lines now show when the first link committed nothing.

`deploy/ops/task.sh` now holds R2, a read-only measurement. The deploy task of the live engine is in its history at `c3599bf`.

## 10. Spend

| Item | R1 | R2 | At list price |
|---|---|---|---|
| ElevenLabs speech (account counter) | 1,788 credits: 851 characters of material, 396 s spoken by the engine | 1,710 credits: 1,174 characters of material, 333 s spoken by the engine | $0.39 + $0.38 |
| Recognition: microphone audio sent to the engine | 1,178 s in 31 sessions | 1,111 s in 35 sessions | $0.15 + $0.14 (at $0.0065 a minute: $0.13 + $0.12) |
| Gemini translations | 233, 28 of them started twice | 149, 11 of them started twice | $0.09 + $0.06 at most |
| **Total** | **about $0.63** | **about $0.58** | **about $1.21** ($1.16 at the lower recognition price) |

R0 cost nothing. The speech counter is read at the end of a run and can lag by some tens of credits. The second tries add 17 short links (1.0–5.0 s each), which is inside the rounding.
