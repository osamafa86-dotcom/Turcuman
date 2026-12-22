# Tercüman: the order of audio that waited for a gap, after the change, 2026-12-22

Read-only measurement of the live engine at Turcuman `315420f` (deployed by mahfazapay `526e7ba`; the engine came up at 19:15:30 UTC). Synthetic speech only, talking to the engine as the app does. The engine did not restart. The comparison is with run R3 of `2026-12-22-overlap-discipline-after.md` (engine `899f910`): the same 10 quick-turn sessions in the same order and the same 4 early-answer sessions. Each run generates its clips again from the same sentences and voices.

Sections 1 to 5 are run R4, which did not meet the case the change was made for. **Section 6 is run R5, made afterwards to produce that case: read it for the change itself.**

## 1. The facts first

1. **The change was not exercised: no audio waited in the quick turns.** In R3 a phantom «Evet.» utterance opened after the commit in 5 of the 10 sessions and held the audio in 4 of them. In R4 no phantom opened in any of the 10, so there were 0 `speech_held` lines (R3: 23). Whether waiting audio is now spoken after one or two translations instead of after all of them is **not measured in R4**; R5 measures it (section 6).
2. **Nothing got worse where no audio waits.** First audio 2.4–4.4 s after the last word in 10 of 10 sessions (R3: 2.6–3.8 s in the 6 sessions without a hold, 5.1–14.7 s in the 4 with one). Audio in the order heard in 10 of 10. All 87 translated sentences were spoken. The app's audio started inside speech 0 times.
3. **Sides:** 93 of 100 turns went to the right side, 7 to the wrong side, 0 were in no final (R3: 86 / 5 / 9). The recogniser's commits kept every turn this time; that is the recogniser, not the engine.
4. **Early answers: the audio waited in 4 of 4 sessions and nobody was spoken over** (R3: spoken over in 3 of 4). The cause is not the engine change. The first talker's translation was ready 1.0–2.1 s after the second talker began (R3: 0.2–0.9 s), so an utterance was already open each time.
5. **The early answers do not test the change either.** Only one translation was pending in them, and R3's one held case had the same order. The waiting audio started 0.2–0.6 s after the second talker's translation was done (R3: 0.2 s). One wait reached 6,074 ms.
6. **No real session** from 19:15:30 to 19:29:53 UTC. The engine's log held 7 sessions, all the deploy check's own.

## 2. Before / after against R3

**Quick turns (10 sessions, 100 turns, spoken, no echo fed):**

| Measure | R3 (`899f910`) | R4 (`315420f`) |
|---|---|---|
| Turns to the right side / wrong side / in no final | 86 / 5 / 9 | 93 / 7 / 0 |
| The same, 0.3 s between speakers (60 turns) | 48 / 3 / 9 | 56 / 4 / 0 |
| The same, 0.6 s between speakers (40 turns) | 38 / 2 / 0 | 37 / 3 / 0 |
| Finals | 73 | 87 |
| Audio in the order heard | 10 of 10 sessions | 10 of 10 |
| Translated sentences spoken | 73 of 73 | 87 of 87 |
| Sessions with a phantom utterance after the commit | 5 of 10 | **0 of 10** |
| Sessions in which audio waited | 4 of 10 | **0 of 10** |
| `speech_held` | 23, all `stale`, 844–11,961 ms; 9 of them 6,000 ms or more | 0 |
| Last word → first audio, median (range) | 3.7 s (2.6–14.7) | 2.8 s (2.4–4.4) |
| Last word → the last audio's start, median (range) | 13.6 s (6.0–20.4) | 15.3 s (14.3–20.2) |
| App audio started inside speech being sent | 0 | 0 |

The last audio starts later in R4 because there were more sentences to translate. In both runs the engine translated one sentence at a time, a median 1.64 s each.

**A talker who answers 1 s after the other's final (4 sessions; A speaks, then B):**

| Measure | R3 | R4 |
|---|---|---|
| A's audio started over B / was held | 3 / 1 | 0 / 4 |
| A's final → A's translation | 1.2–2.0 s | 2.1–3.1 s |
| A's translation ready, after B began | 0.22, 0.44, 0.90, 0.66 s | 1.44, 2.06, 1.04, 1.44 s |
| B's first partial, after B began | 0.78, 0.92, 0.70, 0.94 s | an utterance already open, 0.98, 0.72, 0.60 s |
| End of A's speech → A's audio | 2.4, 3.1, 3.1 s when spoken over B; 7.9 s when held | 9.9, 8.9, 7.6, 9.2 s |
| End of B's speech → B's audio | 3.4, 2.6, 3.4, 5.9 s | 4.1, 3.4, 3.2, 3.4 s |
| `speech_held` | 3: `free` 83, 4,696, 198 ms | 8: `free` ×6 (210–6,074 ms), `stale` ×2 (641 and 4,421 ms); 1 of them 6,000 ms or more |
| A's held audio, after B's translation was done | 0.2 s | 0.2, 0.6, 0.2, 0.2 s |
| A's held audio, after B's final | 2.2 s | 2.6, 2.0, 1.8, 2.1 s |
| Turns to the right side / lost | 8 of 8 / 0 | 8 of 8 / 0 |
| Echo merged into B's final | 1 | 0 |
| App audio started inside speech being sent | 3 of 8 | 0 of 8 |

How the numbers were counted:
- **Sides:** I read the finals of every session against the ten turns said. "Wrong side" is a turn inside a final of the other speaker.
- **Audio times:** from the last voiced sample of the last clip to the first audio frame of a sentence. The engine sends audio faster than real time, so a phone that queues plays the last sentence later than "the last audio's start".
- **Phantom:** an utterance that opened after the first commit and holds none of the words said.
- **Held to the maximum:** a `speech_held` of 6,000 ms or more, whatever its `why`.

## 3. Session by session

**Quick turns, in the order run.** "S2a" is the «مرحبا / Merhaba …» exchange, "S2b" the «السلام عليكم / Selamün aleyküm …» one. "First" and "last" are the first audio and the last audio's start, in seconds after the last word.

| # | Session | R3: finals | R3: phantom after the commit | R3: held | R3: first / last | R4: finals | R4: phantom | R4: held | R4: first / last |
|---|---|---|---|---|---|---|---|---|---|
| 1 | S2a, 0.3 s | 8 | none | 0 | 2.6 / 13.5 | 10 | none | 0 | 2.8 / 17.1 |
| 2 | S2a, 0.6 s | 10 | none | 0 | 2.7 / 19.9 | 10 | none | 0 | 3.2 / 19.1 |
| 3 | S2b, 0.3 s | 6 | «Evet.» 0.64 s after the commit, open 33.5 s, dropped as noise | 0 | 3.7 / 13.6 | 8 | none | 0 | 3.0 / 14.8 |
| 4 | S2b, 0.6 s | 8 | «Evet.» 0.36 s after, open 33.9 s, dropped as noise | 8 (1.7–12.0 s) | **14.7** / 16.4 | 7 | none | 0 | 4.4 / 15.3 |
| 5 | S2a, 0.3 s | 8 | none | 0 | 3.5 / 13.1 | 8 | none | 0 | 3.0 / 14.9 |
| 6 | S2b, 0.3 s | 3 | «Evet.» 0.80 s after, open 33.5 s, dropped as noise | 3 (0.8–2.4 s) | **5.1** / 6.0 | 8 | none | 0 | 2.8 / 15.7 |
| 7 | S2a, 0.6 s | 10 | none | 0 | 3.8 / 20.4 | 10 | none | 0 | 2.4 / 20.2 |
| 8 | S2b, 0.6 s | 8 | «Evet.» 0.80 s after, open 33.4 s, dropped as noise | 8 (1.5–10.1 s) | **13.5** / 15.1 | 8 | none | 0 | 2.6 / 14.3 |
| 9 | S2a, 0.3 s | 8 | none | 0 | 3.3 / 15.8 | 10 | none | 0 | 2.4 / 15.3 |
| 10 | S2b, 0.3 s | 4 | «Evet.» 0.76 s after, open 33.4 s, dropped as noise | 4 (1.1–6.3 s) | **9.8** / 10.8 | 8 | none | 0 | 3.6 / 16.1 |

- **R3's phantoms** all ended the same way. The recogniser kept «Evet.» unchanged until its own limit, then committed nothing (`stt_empty_commit no_speech`), and the engine dropped it as noise. None became a final. The waiting audio was released as `stale`.
- **Why session 3 of R3 had a phantom and no hold:** its first translation was ready 1.6 s after the phantom opened, past the 1.5 s after which an unchanged utterance counts as stale. In the four sessions with a hold it was ready 0.6–1.2 s after.
- **R4:** the engine's log of the 10 sessions has no `dropped`, no `speech_held` and no `stt_empty_commit` line.
- **R4, the last word:** in sessions 3, 6, 8 and 10 the last word «Hayır.» was an utterance of its own. It opened 0.36–0.40 s after the commit and was final 0.04–0.08 s later, before any translation was ready. R3 had the same in sessions 6, 8 and 10, with the phantom opening right after it.
- **The phantom likely belongs to the take of the last clip, not to chance per session.** A run generates each clip once and uses it in every session. In R3 the phantom followed the «Hayır.» clip that ends S2b in 5 of 5 sessions, and never the clip that ends S2a (0 of 5). In R4 neither take produced it. I did not test this.
- **R4, sides:** the five S2a sessions gave 49 of 50 right. In session 5 the first final was «مرحبا. مرحبا. أنا جاي …», the shape R3 had in sessions 1, 5 and 9: the guest's «Merhaba.» is inside the owner's sentence. The five S2b sessions gave 44 of 50 right. The owner's «ألو» was inside the guest's «Selamünaleyküm. Alo. Alo.» in all five, and in session 4 the guest's «Hayır.» was written «حير» inside the owner's «لا.».

**Early answers:**

| Session | R3 | R4 |
|---|---|---|
| Arabic then Turkish, no echo | No phantom. A's audio began 0.38 s after B began: spoken over B | «نعم.» opened 0.44 s after A's final, before B spoke, and became B's turn (the word is not in B's final). A's audio held 6,074 ms (`free`) |
| Turkish then Arabic, no echo | «Evet.» opened 0.36 s after A's final, dropped as noise after 1.2 s. A's audio then began 0.72 s after B began: spoken over B | «Evet.» opened 0.36 s after B's final, open 34.1 s, dropped as noise (`stt_empty_commit no_speech`). A's audio held 4,421 ms and B's 641 ms, both released as `stale` |
| Arabic then Turkish, echo −20 dB | No phantom. A's audio held 4,696 ms (`free`) | No phantom. A's audio held 4,280 ms (`free`) |
| Turkish then Arabic, echo −20 dB | No phantom. A's audio began 0.86 s after B began: spoken over B, and its echo merged into B's final | No phantom. A's audio held 5,353 ms (`free`) |

In all four R4 sessions B's own audio followed A's by 0.2–0.3 s.

## 4. What this run does and does not show

- **Shown:** where no audio waits, quick exchanges are spoken as before, in order and complete. With one translation pending, waiting audio keeps its order and comes right after that translation, also behind a stale phantom.
- **Not shown:** the release of waiting audio when several translations are pending, which is the change. It needs an utterance that is open and not yet stale when the first translation of a multi-turn commit is ready. In R3 the recogniser's phantom did that in 4 of 10 sessions; in R4 in none.
- **The price of waiting, seen in the early answers:** when the audio waits, the first talker's translation is heard 7.6–9.9 s after they stopped speaking. When the app spoke at once in R3 it was 2.4–3.1 s, over the second talker.
- **A test that does not depend on the phantom** (not run in R4, where it would have passed the limit; run afterwards as R5, section 6): the same quick exchange, then a real sentence of 3–4 s that starts about 0.5 s after the commit, so that an utterance is open while 7–9 translations are pending. If the change works, the first audio comes one or two translations after that sentence's final (about 2–4 s), not after all of them (about 13–16 s). Four sessions cost about $0.12.

## 5. Run and spend

Prices as in the earlier reports: speech $0.22 per 1,000 credits, recognition $0.0078 per minute, Gemini $0.00035 per translation. Limit: about $0.30. The plan was written here before the push: quick turns $0.23, early answers $0.08, with a guard in the run at $0.30. The guard was not reached and all 14 sessions ran.

| Run | Content | mahfazapay commit | Log commit | Window (UTC) |
|---|---|---|---|---|
| R4 | The real-sessions section; the 10 quick-turn sessions of R3; its 4 early-answer sessions | `53c42f9` ops: Tercuman the order of audio that waited for a gap: quick turns and early answers again (read-only) | `12118a7` «سجل تشغيل الخادم (19:29 UTC)» | 19:22:37–19:29:53 |

| Item | Amount | At list price |
|---|---|---|
| ElevenLabs speech (counter 24,501 → 25,288): 732 characters of material (54 s) and 197 s spoken by the engine | 787 credits | $0.17 |
| Recognition: 405 s of microphone audio in 14 sessions | 6.8 min | $0.05 |
| Gemini: 95 translations, 4 of them started twice (`translation_fallback slow`, as in R3) | 99 requests | at most $0.04 |
| **Total** | | **about $0.26** |

The engine's log also has 5 `ip_limited` lines outside sessions, before the run began, as R3's log had after its deploy.

`deploy/ops/task.sh` in mahfazapay held R4 until R5 replaced it. The deploy task of this engine is in its history at `526e7ba`.

## 6. R5: the release order with several translations pending

Same engine (`315420f`, nothing redeployed). Four spoken sessions without echo. Each is the quick exchange with 0.6 s between speakers (10 turns), then one more real sentence whose voice starts 0.5 s after the commit. An utterance is then open and changing while the exchange's translations are pending. The plan was written here before the push: the same 20 clips ($0.04) and four sessions at about $0.02 each, about $0.12, with a guard in the run at $0.15.

### 6.1 The facts first

1. **The change is exercised and it holds: waiting audio is no longer spoken after all the pending translations.** In 4 of 4 sessions the first audio parked with 7 translations pending and started with 3 or 4 still pending.
2. **The count in the claim is 3, not "at most two", in 4 of 4 sessions.** 3 `translated` came between the end of the added sentence and the first audio's start. One of the three comes before the engine can know the sentence ended: its final arrives 1.10–1.16 s after its last sound. Counted from that final it is 2, 2, 2 and 3.
3. **The one session with 3 after the final had a phantom.** «نعم.» opened 0.36 s after the added sentence's final. The audio's turn came 1.32 s after the phantom opened, before the 1.5 s at which an unchanged utterance counts as stale, so the audio waited for one more translation and was released as `stale`.
4. **First audio 3.0–4.7 s after the end of the added sentence** (1.9–3.6 s after its final). After every pending translation it would have been 9.4–10.9 s: that is when the last translation was done in these sessions.
5. **Then one audio per translation.** Each next audio started right after one more translation, 1.4–2.6 s apart, until the translations ran out: four audios in sessions 1 to 3, three in session 4. The rest followed 0.1–0.2 s apart. The last audio started 10.1–11.6 s after the end of the added sentence.
6. **No audio started while the added sentence was being sent** (4 of 4). Audio was in the order heard in 4 of 4. Nothing was lost: 36 finals, 36 translated, 36 spoken, no `speech_dropped`.
7. **Every sentence waited:** 36 `speech_held` lines, 27 `free` and 9 `stale`, 535–8,998 ms. 14 of them are 6,000 ms or more, the longest 8,998 ms. No release was `max`: the long waits are the added sentence itself, then the two or three translations before the first audio, then one more translation for each audio ahead.
8. **No real session** from 19:15:30 to 19:49:18 UTC. The engine's log held the deploy check's 7 sessions and R4's 14.

### 6.2 Session by session

Times are in seconds. "END" is the last voiced sample of the added sentence.

| | 1: S2a + an Arabic sentence | 2: S2b + a Turkish sentence | 3: S2a + a Turkish sentence | 4: S2b + an Arabic sentence |
|---|---|---|---|---|
| Finals in the commit (10 turns said) | 8 | 8 | 8 | 8 |
| Added sentence: length | 3.80 | 3.32 | 3.22 | 3.94 |
| Its utterance opened, after its voice began | 0.66 | 0.46 | 0.46 | 0.86 |
| First translation ready, after its voice began | 0.98 | 0.70 | 0.86 | 1.10 |
| **Translations pending when the first audio parked** | 7 | 7 | 7 | 7 |
| The added sentence's final, after END | 1.10 | 1.14 | 1.12 | 1.16 |
| **`translated` between END and the first audio's start** | 3 | 3 | 3 | 3 |
| Of them after the added sentence's final | 2 | 2 | 2 | 3 |
| Translations still pending when the first audio started | 4 | 4 | 4 | 3 |
| **END → first audio** (after the final) | 3.90 (2.80) | 3.30 (2.16) | 3.04 (1.92) | 4.72 (3.56) |
| END → each next audio's start | 6.38, 8.14, 9.58, 11.06, 11.22, 11.34, 11.50, 11.62 | 4.86, 6.66, 8.46, 10.14, 10.26, 10.42, 10.54, 10.70 | 4.80, 6.20, 7.84, 9.56, 9.72, 9.84, 9.96, 10.12 | 6.36, 8.04, 10.64, 10.88, 11.00, 11.12, 11.28, 11.40 |
| END → the last translation done | 10.90 | 10.02 | 9.40 | 10.40 |
| `speech_held`: why | 9 `free` | 9 `free` | 9 `free` | 9 `stale` |
| `speech_held`: ms, in the order spoken | 6559, 7486, 7002, 6939, 7180, 4829, 3210, 1909, 573 | 5751, 5662, 5860, 6508, 6885, 5418, 3743, 2096, 535 | 5231, 5671, 5646, 5780, 6528, 4879, 3665, 2403, 576 | 7376, 7628, 8004, 8998, 7902, 6329, 4798, 3219, 889 |
| Of them 6,000 ms or more | 5 | 2 | 1 | 6 |
| Audio started while the added sentence was being sent | no | no | no | no |
| Audio in the order heard | yes | yes | yes | yes |
| Finals / translated / spoken | 9 / 9 / 9 | 9 / 9 / 9 | 9 / 9 / 9 | 9 / 9 / 9 |
| Phantom | «نعم.» 0.36 s after the commit, dropped as noise after 0.6 s, before any translation | none | none | «نعم.» 0.36 s after the added sentence's final, open 33.9 s, dropped as noise (`stt_empty_commit no_speech`) |

- **The order the engine worked in, session 1, in seconds after END:** translation 1 ready and parked −2.82 · translation 2 −1.26 · translation 3 +1.02 · the added sentence's final +1.10 · translation 4 +2.50 · translation 5 +3.74 · **audio 1 +3.90** · translation 6 +6.22 · audio 2 +6.38 · translation 7 +8.02 · audio 3 +8.14 · translation 8 +9.46 · audio 4 +9.58 · translation 9 (the added sentence) +10.90 · audios 5 to 9 +11.06 to +11.62. Sessions 2 and 3 have the same order.
- **Session 4:** translations 4, 5 and 6 came at +1.40, +2.84 and +4.56, then audio 1 at +4.72. The phantom opened at +1.52. No log line says the audio was put back when its turn came at +2.84; I read that from the engine's code and the times.
- **Translations** took 1.0–2.3 s each (median 1.4 s), one at a time. The engine sent each sentence's audio in 0.1–0.4 s.
- **Sides:** of the 44 turns said, 40 went to the right side, 4 to the wrong side, none was lost. The 4 are the two shapes of R4: the guest's «Merhaba.» inside the owner's first sentence (sessions 1 and 3), and the owner's «ألو» inside the guest's «Selamünaleyküm. Alo. Alo.» (sessions 2 and 4). The added sentence was complete and on the right side in 4 of 4.
- In sessions 2 and 3 the added sentence's utterance opened with one word that was not said («نعم.», «Yes.») and the sentence replaced it; the final holds only the sentence.

### 6.3 Limits

- Four sessions of one shape: 0.6 s between speakers, one added sentence, no echo.
- **No run of this scenario on the engine before the change.** "After every pending translation" (fact 4) is this run's translation times applied to the old rule, not a measurement of `899f910`. That engine sent no audio between the translations, so it would have got there up to about 1 s sooner.
- The first translation was ready 0.24–0.40 s after the added utterance opened. Had it been ready before, the first audio would have started over the new sentence, as in R3's early answers. That case did not occur and is not tested.
- The added sentence is a long sentence of the other exchange, a clip the run makes anyway, so it is in the voice the session uses for the other language.

### 6.4 Run and spend

| Run | Content | mahfazapay commit | Log commit | Window (UTC) |
|---|---|---|---|---|
| R5 | The real-sessions section (R4's own sessions left out); the four sessions above | `9e46176` ops: Tercuman release order of waiting audio with several translations pending (read-only) | `e4bec18` «سجل تشغيل الخادم (19:49 UTC)» | 19:46:24–19:49:18 |

| Item | Amount | At list price |
|---|---|---|
| ElevenLabs speech (counter 25,319 → 25,624): 346 characters of material (28 s) and 79 s spoken by the engine | 305 credits | $0.07 |
| Recognition: 158 s of microphone audio in 4 sessions | 2.6 min | $0.02 |
| Gemini: 36 translations, none started twice | 36 requests | $0.01 |
| **Total** | | **about $0.10** of the $0.15 limit |

The engine did not restart and stayed healthy. Its memory read 104.9 MiB three seconds after the run, against 59.9 MiB before it (limit 384 MiB); the earlier runs ended between 62 and 94 MiB. I did not look further.

`deploy/ops/task.sh` in mahfazapay now holds R5, a read-only measurement. The deploy task of this engine is in its history at `526e7ba`.
