# Tercüman: speaking in the gaps and echo fragments after the change, 2026-12-22

Read-only measurement of the live engine at Turcuman `899f910` (deployed 17:52 UTC by mahfazapay `b480fa9`; the engine came up at 17:48:23): early sentences OFF, second try ON, `SPEAK_IN_GAPS` on, `ECHO_FRAGMENTS` on. Synthetic speech only, talking to the engine as the app does. The engine did not restart during the run.

The comparison is with run R2 of `2026-12-22-second-try-early-sentences-after.md` (engine `5ef24f2`, the same harness and the same 12 echo sessions). Quick turns and early answers were not run in R2, so they have no R2 figure.

## 1. The facts first

1. **No real session yet.** The engine's log held 7 sessions when the run began (18:00 UTC), all the deploy check's own.
2. **In the echo matrix the app's audio never started inside someone's speech:** 0 of 52 audio starts, against 6 of 60 in R2. Five of R2's six came from turns the recogniser had cut in two, which did not happen in this run (section 8). What the new rule itself did is visible in three holds: a sentence that would have been spoken over a talker waited 2.3, 3.7 and 4.5 s.
3. **It does not answer later for that.** From the end of a turn to the first audio of its translation: median 3.02 s, against 2.94 s. Turn by turn the difference is +0.04 to +0.10 s (median). 9 of 47 turns had their audio 0.3–0.6 s after their text; in R2 none was over 0.3 s.
4. **Echo totals** (12 sessions, 48 turns): merged 7 → 2, pure echo translated back 4 → 4, real turns lost 0 → 1, sessions with nothing wrong 5 → 6. One translated-back sentence was translated back a second time (R2: none). Part of the fall in "merged" is the material, not the engine (section 8).
5. **The fragment rule dropped nothing.** No `dropped{echo}` had one or two words in any of the 26 sessions. The rule acted once, as a trim: the app's first word «مرحبًا.» was cut off the head of a real turn. The short fragment that still leaked («رؤية الشقة.») opened 0.44 s after its playback window had closed.
6. **Two limits of speaking in the gaps:**
   - **The first second of a talker is invisible.** The engine knows someone is talking only from the recogniser's first partial, 0.70–0.94 s after they start. A talker who began 1 s after the other's final was spoken over in 3 of 4 sessions; in the fourth the audio waited 4.7 s and came after their turn.
   - **A phantom utterance can hold every answer of a quick exchange.** When the recogniser shows a phantom «Evet.» on silence after a commit, and the commit carried several turns, no audio is spoken until every turn has been translated. First audio 5.1–14.7 s after the last word in 4 of 10 quick-turn sessions, against 2.6–3.8 s in the other 6.
7. **Quick turns:** 86 of 100 turns to the right side, 5 on the wrong side, 9 in no final. The audio came in the order heard in 10 of 10 sessions.

## 2. Before / after against R2

| Measure | R2 (`5ef24f2`) | R3 (`899f910`) |
|---|---|---|
| Echo matrix (12 sessions, 48 turns): finals with echo merged in | 7 | **2** |
| Pure echo translated back | 4 | 4 |
| Real turns lost | 0 (one turn lost 4 of 10 words) | 1 |
| A translated-back sentence translated back again | 0 | 1 session, 2 rounds |
| Sessions with none of these | 5 of 12 | 6 of 12 |
| Turns to the right speaker | 48 of 48 | 47 of 48 |
| Echo drops / `echo_trimmed` | 19 / 9 | 14 / 12 |
| Finals of one or two words in the language the app was speaking, `play:true` | 1 | **0** |
| The same, whatever `play` says | 3 (all echo) | 2 (1 echo, 1 real) |
| `dropped{echo}` with one or two words | (no such field) | **0** |
| Times the app's audio started inside speech being sent | 6 of 60 | **0 of 52** |
| `speech_held` | (did not exist) | 10: `stale` ×5 (108–435 ms), `free` ×5 (200–4,516 ms) |
| End of a turn's speech → first audio of its translation, median (min–max) | 2.94 s (−0.12 to 7.14) | 3.02 s (2.28 to 4.20) |
| Translated text → first audio, median / max | 0.16 / 0.28 s | 0.16 / 0.60 s |
| Turns whose audio came more than 0.3 s after their text | 0 of 47 | 9 of 47 |
| Quick turns (10 sessions, 100 turns): right side / wrong side / in no final | not measured | 86 / 5 / 9 |
| Quick turns: first audio after the last word | not measured | 2.6–3.8 s (6 sessions), 5.1–14.7 s (4 sessions) |
| A talker who answers 1 s after the other's final (4 sessions): spoken over / audio held | not measured | 3 / 1; nothing lost in 8 turns |

How the numbers were counted:
- **Merged, translated back, lost:** as in the earlier report. A merged final carries a turn that was said and at least two words of the app's own earlier speech; a translated-back final is made only of the app's words and got a translation; a lost turn has no final with half of its words. I read every final.
- **Audio start inside speech:** the first audio frame of a translation arrived while a clip was being sent to the microphone.
- **End of speech → first audio:** from the last voiced sample of the clip to the first audio frame of the final that carries it. 47 of 48 turns in each run (one turn had no final of its own).
- **Paired difference:** the same session and turn in R2 and R3.
- **Quick turns:** each turn against the finals in order; "wrong side" is a turn inside a final of the other speaker.

## 3. What improved, what did not, what got worse

**Improved:**
- **The app does not start speaking over a talker it has heard.** Three times a sentence was ready while someone was talking; it waited 2.3, 3.7 and 4.5 s and came after the talker's own translation. In R2 the one such case started over the talker. The matrix as a whole had 0 audio starts inside speech (R2: 6, five of them for another reason, section 8).
- **A one-word echo at the head of a real turn** was trimmed («مرحبًا.» before the owner's sentence). In R2 the same shape stayed in the final («أهلًا بك.» before the sentence). One case.
- **Echo merged into a real turn** fell from 7 to 2 (from 5 to 2 without the two that R2's material caused). Both that remain are one echo sentence kept after a trim of 23 characters.

**Not improved:**
- **Pure echo translated back: 4, as before.** Two are the whole translation coming back (9 and 11 words) into an utterance that was open before the app spoke. One is a second round of the first. One is the tail fragment «رؤية الشقة.».
- **The answer time for an ordinary turn** is the same (+0.04 to +0.10 s).
- **Quick turns** still lose what the recogniser's commit leaves out (9 of 100 turns), and one-word turns still land inside the other speaker's sentence (5 of 100).

**Got worse:**
- **Quick exchanges are spoken later when a phantom utterance is open.** In 4 of 10 sessions nothing was spoken until all 3–8 pieces had been translated: the first audio came 5.1, 9.8, 13.5 and 14.7 s after the last word.
- **One real turn was lost** in the matrix (R2: none): a Turkish reply said while the app was speaking Turkish. The recogniser wrote the app's sentence and only the reply's last two words («Tekrar ararım.»). One session; R2's same cell kept the turn.
- **A translated-back sentence came back a second time** in one session (R2: none).

## 4. The echo matrix in detail

"r2" is AM1 / TM1 / AM2 / TM3 with voices M / W, "r3" is AM3 / TM2 / AM2 / TM3 with voices W / M. "Held" lists `speech_held` as why and milliseconds.

| Session | Turns right | Merged | Translated back | Lost | Echo drops | `echo_trimmed` | Held | What happened |
|---|---|---|---|---|---|---|---|---|
| r2 −20 dB, 0.3 s after | 4/4 | 0 | 0 | 0 | 1 | 2 | — | clean |
| r2 −20 dB, 1 s into | 4/4 | 0 | 0 | 0 | 1 | 0 | — | clean |
| r2 −12 dB, 0.3 s after | 4/4 | 0 | 0 | 0 | 1 | 2 | — | clean |
| r2 −12 dB, 1 s into | 4/4 | 0 | 1 | 0 | 1 | 1 | free 2,290 | «مرحبًا.» trimmed off the head of AM2; «رؤية الشقة.» translated back |
| r2 −6 dB, 0.3 s after | 4/4 | 1 | 0 | 0 | 1 | 2 | — | One echo sentence kept before TM3 |
| r2 −6 dB, 1 s into | 3/4 | 0 | 0 | 1 | 2 | 0 | stale 398 | TM3 lost under the app's Turkish; only «Tekrar ararım.» came out |
| r3 −20 dB, 0.3 s after | 4/4 | 0 | 0 | 0 | 1 | 2 | — | clean |
| r3 −20 dB, 1.0 s after | 4/4 | 0 | 2 | 0 | 1 | 1 | stale 108; free 4,516, 200, 3,682, 204 | The whole Arabic translation (11 words) came back and was translated; its Turkish came back once more («Yoksa ekmeğiniz kesilir.») |
| r3 −20 dB, 1 s into | 4/4 | 0 | 0 | 0 | 1 | 0 | stale 216 | clean |
| r3 −12 dB, 0.3 s after | 4/4 | 1 | 0 | 0 | 1 | 2 | — | One echo sentence kept before TM3 |
| r3 −12 dB, 1.0 s after | 4/4 | 0 | 0 | 0 | 3 | 0 | stale 166 | clean |
| r3 −12 dB, 1 s into | 4/4 | 0 | 1 | 0 | 0 | 0 | stale 435 | The whole Arabic translation (9 words) came back and was translated |
| **Total** | **47/48** | **2** | **4** | **1** | **14** | **12** | **10** | |

- **Engine log, 12 sessions:** 52 finals, 22 with `play:true`; 3 noise drops (a phantom «Evet.» each); no second try. Every echo drop had 6 to 12 words.
- **The holds.** Seven were on the translation of a real turn: 108–435 ms (`stale`, a phantom utterance was open) and 200–204 ms (`free`). Three were on a translated-back sentence, which waited 2.3–4.5 s for the real talker to finish.
- **Answer time by turn** (median, R2 → R3): turn 2: 3.16 → 3.26 s; turn 3: 2.82 → 2.72 s; turn 4: 2.90 → 3.04 s. Turn 1 is not comparable (section 8).
- **Fragments.** No utterance of one or two words was dropped as echo. The rule trimmed one head fragment. The tail fragment «رؤية الشقة.» was heard while the app spoke, but its utterance opened 24.08 s into the session; playback had ended at 22.8 s and the window closed 0.6 s later.

## 5. Quick turns (10 sessions, 100 turns, spoken, no echo fed)

"S2a" is «مرحبا / Merhaba / [long] / [long] / تمام / Tamam / شكراً / Teşekkürler / نعم / Evet», "S2b" is «السلام عليكم / Selamün aleyküm / ألو / Alo / [long] / [long] / تفضل / Buyurun / لا / Hayır».

| Sessions | Turns | Right side | Wrong side | In no final | Finals | First audio after the last word |
|---|---|---|---|---|---|---|
| S2a, 0.3 s between speakers (3) | 30 | 27 | 3 | 0 | 8, 8, 8 | 2.6, 3.5, 3.3 s |
| S2a, 0.6 s (2) | 20 | 20 | 0 | 0 | 10, 10 | 2.7, 3.8 s |
| S2b, 0.3 s (3) | 30 | 21 | 0 | 9 | 6, 3, 4 | 3.7, **5.1, 9.8** s |
| S2b, 0.6 s (2) | 20 | 18 | 2 | 0 | 8, 8 | **14.7, 13.5** s |
| **Total** | **100** | **86** | **5** | **9** | **73** | |

- **Wrong side (5):** the guest's «Merhaba.» written in Arabic letters inside the owner's sentence (3 of 3 S2a sessions at 0.3 s, the same clips); the owner's «ألو» inside the guest's «Selamünaleyküm. Alo. Alo.» (2 of 2 S2b sessions at 0.6 s).
- **In no final (9):** the guest repeating the owner's word («Selamün aleyküm» 3 times, «Alo» 3 times), and the one-word Arabic replies «تفضل.» twice and «لا.» once. In the session I checked, the engine's own partials showed «… kesilecek. تفضل. Buyurun. لأ» and the commit 0.4 s later had «… kesilecek. Buyurun.». The recogniser left them out; early sentences are off, so the engine takes the commit as it is.
- **The earlier trio** (S2a 0.3 s, S2a 0.6 s, S2b 0.3 s): 27 of 30 right now, 29 of 30 after plan 07. First translation 15.9, 18.8 and 17.5 s after the first word (then 18–20 s).
- **Order:** the audio came in the order heard in 10 of 10 sessions, and every translated sentence was spoken (73 of 73).
- **How long it takes.** The pieces are translated one by one, about 1.2–2.9 s each, and each is 0.6–6 s of speech. On a phone that plays them one after the other, the last one ends 16–21 s after the last word in the 6 sessions without a hold, and 17–30 s in the 4 with one.
- **The hold.** In those 4 sessions a phantom «Evet.» opened 0.4 s after the commit and stayed open (33.9 s in one). The first translation was ready while that utterance was less than 1.5 s old, so its audio was parked, and so was every later one behind it. When the phantom went stale the audio was released behind the translations still waiting. `speech_held`: 23 lines, all `stale`, 0.8–12.0 s. In the other 6 sessions no utterance was open and each sentence was spoken as soon as it was translated.

## 6. A talker who answers before the app has spoken (4 sessions)

B starts 1.0 s after A's final. "First partial" is when the engine first showed B's words.

| Session | A's translation ready | B's first partial after B began | A's audio | B's turn | Lost |
|---|---|---|---|---|---|
| Arabic then Turkish, no echo | 0.22 s after B began | 0.78 s | started 0.38 s after B began: **over B** for 2.9 s | right | nothing |
| Turkish then Arabic, no echo | 0.44 s | 0.92 s | held 83 ms (`free`), started 0.72 s after B began: **over B** for 3.0 s | right | nothing |
| Arabic then Turkish, echo −20 dB | 0.90 s | 0.70 s | **held 4,696 ms** (`free`); spoken after B's turn was translated | right | nothing |
| Turkish then Arabic, echo −20 dB | 0.66 s | 0.94 s | started 0.86 s after B began: **over B** for 3.2 s | right, with the echo's last sentence (6 words) merged in | nothing |

The audio waits only if B's first partial has arrived before A's translation is ready. That took 0.70–0.94 s; the translation was ready 0.22–0.90 s after B began.

## 7. What still leaks or is lost, and why

| Case | Count in R3 | Shape |
|---|---|---|
| The whole translation comes back and is translated | 2 sentences (9 and 11 words), and 1 second round | After a commit the recogniser shows a phantom «نعم.» or «Evet.» and keeps it. The audio waits 0.1–0.4 s for that utterance to go stale, then starts; the echo joins the same utterance, which opened before the app spoke and is tested against no playback window. |
| A tail fragment after the window | 1 («رؤية الشقة.») | The words were heard during playback, but the recogniser's new link showed them 0.44 s after the window closed. |
| An echo sentence kept after a trim | 2 merged finals | The head was trimmed by 23 characters; the next echo sentence stayed. |
| A real turn under the app's voice in the same language | 1 turn lost | The recogniser wrote the app's sentence; the utterance (9 words, all the app's) was dropped as echo, rightly. |
| The app speaking over a talker's first second | 3 of 4 early answers | No partial yet, so nobody is "talking". |
| A quick exchange held by a phantom utterance | 4 of 10 sessions | Section 5. |
| Turns the recogniser's commit leaves out | 9 of 100 quick turns | Shown in a partial, absent from the commit. |

**Not tested here:** whether the fragment rule drops a talker's real short word. That needs a real one- or two-word reply that equals the app's last or first words, said within 2.5 s of the app finishing; the matrix replies are long sentences and no such case arose.

## 8. Method, and what limits these numbers

- **Harness:** the R2 script (`c7661e3`) with the same rule for when the next speaker starts, the same echo path and the same 12 sessions. New: a step that starts 1 s after the previous clip's final; the log readers show `speech_held`, `speech_dropped`, `playback` and the `words` of a drop.
- **One session per cell.** A difference of one between R2 and R3 in "lost" or "translated back" is within run-to-run variation.
- **R2 had turns cut in two; R3 had none.** In R2 the first Arabic clip of the six r2 sessions had a pause, came as two finals and was spoken as two pieces, and so did the third clip in two sessions. Here every turn of the matrix is one final. Two of R2's seven merged finals and five of its six audio starts inside speech followed from those second pieces. Without them the comparison is merged 5 → 2 and audio starts inside speech 1 → 0. This run therefore has no case of a second piece that becomes ready while the next person talks, other than the three holds of section 4.
- **Late turns.** 8 of 36 timed turns started 7–9 s after the app stopped, after the harness's 20 s timeout (R2: 9 of 36). They do not test the timing they were meant for.
- **"Audio start"** is when the engine begins to send a sentence's audio. It sends faster than real time, so a phone that queues plays later sentences after the earlier ones; the "ends after the last word" figures in section 5 assume that.
- **The end of a session** is cut when the last translation has arrived, as in the earlier runs.
- **Not a real room:** synthetic voices, clean audio, a simulated echo path.

## 9. Runs and spend

Prices as in the earlier reports: speech $0.22 per 1,000 credits, recognition $0.0078 per minute, Gemini $0.00035 per translation. Limit for this measurement: about $0.60. The plan (matrix $0.33, quick turns $0.21, early answers $0.04) was written here before the push; a guard inside the run would have cut from the end at $0.60 and was not needed.

| Run | Content | mahfazapay commit | Log commit | Window (UTC) |
|---|---|---|---|---|
| R3 | The real-sessions section; the 12 sessions of the echo matrix; 10 quick-turn sessions; 4 early-answer sessions | `bb80271` ops: Tercuman speaking in the gaps and echo fragments after the change: echo matrix, quick turns, early answers (read-only) | `0ed15b6` «سجل تشغيل الخادم (18:17 UTC)» | 17:59:59–18:17:52 |

| Item | Amount | At list price |
|---|---|---|
| ElevenLabs speech (counter 22,127 → 23,784): 732 characters of material (54 s) and 404 s spoken by the engine | 1,657 credits | $0.36 |
| Recognition: 1,013 s of microphone audio in 26 sessions | 16.9 min | $0.13 ($0.11 at $0.0065 a minute) |
| Gemini: 133 translations, 4 of them started twice | 137 requests | at most $0.05 |
| **Total** | | **about $0.55** |

`deploy/ops/task.sh` now holds R3, a read-only measurement. The deploy task of this engine is in its history at `b480fa9`.
