# Tercüman: early sentences and withdrawn hypotheses, measurement, 2026-12-22

Read-only measurement on the live engine (Turcuman `b7a6008`) and on its recogniser alone. Synthetic TTS speech only. The engine was not restarted and nothing was written on the server.

## 1. Conclusion

1. **Early sentences: supported.** Rule: `after=2, stable=900 ms, wait=0`. The first sentence is ready 2.9 s (median, max 8.6) after the first word. Today's first commit comes at 14.9 s in quick turns and 19.0 s in a monologue (medians). Translation time (about 1.7 s) comes on top of both.
2. It emits 157 of 190 non-last sentences early, 1.5 s after their last word (median; p90 3.7, max 7.6). 9 of 162 emissions differ from the commit: 4 only in punctuation, 1 in a word ending, and 4 are real errors.
3. **What goes wrong:** the real errors are all one-word turns in quick exchanges. Turkish «Merhaba» goes out as Arabic «مرحبًا» (3 of 10 quick-turn timelines), and an extra «Alo.» made the stripping swallow one real word. Monologues had no real error. Longer waits do not remove these errors.
4. It also changes ordinary two-sentence speech: every P3 timeline emitted 1–3 pieces before the commit (all correct words).
5. **Second opinion: supported, and the bigger win.** The vendor does not take the words back. It sends a correct partial and then an **empty commit**. The same audio on a new link gave the right words in all 37 recogniser-only cases (148 of 148 tries), and text in 87 of 88 tries on short spans from the live engine. Median 0.45–0.48 s extra.
6. **The span must be short.** Spans of 6.6–10 s, mostly silence before the words, returned text in only 5 of 28 tries. Start at most 1.5 s before the speech, not before the utterance's first partial, and never before the link's start.
7. Swapping the languages changes nothing. Retry with the live settings.
8. **«250.» has a second cause, in our own code:** the segmenter drops any text without a letter (`hasLetters`), so a correct «250.» commit is thrown away as noise. A retry does not help until that is fixed.
9. Playback is not the cause: losses also happen with speech off (5 of 30), and never on a session's first link after 3 s (0 of 30).

## 2. What was run

| Run | mahfazapay commit | Log commit | Window (UTC) | Content |
|---|---|---|---|---|
| 1 | `3d45f75` | `3c9b014` | 12:13:01–12:20:40 | Part P (32 timelines), W2, W3 |
| 2 | `4c838f7` | `14b2ce6` | 12:35:05–12:52:11 | W1 through the live engine, W3 on its lost words, controls at the recogniser |

- Engine start time and restart count were the same before and after both runs. Two runs were used of the three allowed; a third would have passed the spend limit.
- `deploy/ops/task.sh` now holds run 2 (read-only). The deploy task is in its history at `0afc4d1`.
- The log channel keeps only the last 200 KB, so each `FIX|` line is the timeline's JSON after `scrub()`, compressed with brotli and written in base64.
- In W1, a "shadow" recogniser (my copy of the engine's link logic: rotation, replay, 2 s ring) got the same microphone audio, so the raw vendor messages could be seen.

## 3. Part P: early sentences

Method: one link per timeline, live settings, 40 ms frames in real time. P3 was run three times instead of once. Emission is evaluated every 50 ms between partials. Words are compared lower-cased, without punctuation or Arabic diacritics.

### All rules, all 32 timelines

"Early" is out of 190 sentences that are not the last of their commit (the last one can never be early). Times in seconds. "Differs" columns: word changed / word added or dropped / boundary moved / script changed / text not in the commit. One emission can count in two columns.

| after / stable / wait | Emitted | Early | Delay after last word: median / p90 / max | First emission after first word: median / max | Differ | word / add-drop / boundary / script / absent |
|---|---|---|---|---|---|---|
| 1 / 300 / 0 | 176 | 170 | 1.2 / 2.1 / 7.0 | 2.5 / 6.0 | 16 | 6 / 1 / 4 / 2 / 3 |
| 1 / 300 / 2000 | 163 | 158 | 1.5 / 2.8 / 7.1 | 2.7 / 7.1 | 12 | 4 / 0 / 4 / 4 / 0 |
| 1 / 300 / 4000 | 146 | 141 | 3.2 / 4.7 / 10.1 | 4.5 / 9.1 | 14 | 4 / 0 / 4 / 3 / 3 |
| 1 / 600 / 0 | 171 | 166 | 1.2 / 3.0 / 7.3 | 2.5 / 8.3 | 10 | 2 / 0 / 4 / 4 / 0 |
| 1 / 600 / 2000 | 163 | 158 | 1.6 / 3.5 / 8.1 | 2.7 / 8.3 | 11 | 2 / 0 / 4 / 3 / 2 |
| 1 / 600 / 4000 | 145 | 140 | 3.2 / 4.7 / 10.1 | 4.5 / 9.1 | 11 | 2 / 0 / 4 / 3 / 2 |
| 1 / 900 / 0 | 165 | 160 | 1.4 / 3.3 / 7.6 | 2.7 / 8.6 | 9 | 1 / 0 / 4 / 4 / 0 |
| 1 / 900 / 2000 | 160 | 155 | 1.6 / 3.8 / 8.1 | 2.8 / 8.6 | 10 | 1 / 0 / 4 / 3 / 2 |
| 1 / 900 / 4000 | 144 | 139 | 3.3 / 4.8 / 10.1 | 4.5 / 9.1 | 10 | 1 / 0 / 4 / 3 / 2 |
| 2 / 300 / 0 | 166 | 161 | 1.4 / 2.7 / 7.0 | 2.9 / 6.5 | 15 | 5 / 2 / 4 / 4 / 0 |
| 2 / 300 / 2000 | 161 | 156 | 1.8 / 3.2 / 8.1 | 2.9 / 7.1 | 12 | 4 / 0 / 4 / 4 / 0 |
| 2 / 300 / 4000 | 144 | 139 | 3.2 / 4.8 / 10.1 | 4.5 / 9.1 | 13 | 4 / 0 / 4 / 3 / 2 |
| 2 / 600 / 0 | 166 | 161 | 1.4 / 3.4 / 7.3 | 2.9 / 8.3 | 10 | 2 / 0 / 4 / 4 / 0 |
| 2 / 600 / 2000 | 161 | 156 | 1.8 / 3.7 / 8.1 | 2.9 / 8.3 | 11 | 2 / 0 / 4 / 3 / 2 |
| 2 / 600 / 4000 | 144 | 139 | 3.2 / 4.8 / 10.1 | 4.5 / 9.1 | 11 | 2 / 0 / 4 / 3 / 2 |
| **2 / 900 / 0** | **162** | **157** | **1.5 / 3.7 / 7.6** | **2.9 / 8.6** | **9** | **1 / 0 / 4 / 4 / 0** |
| 2 / 900 / 2000 | 160 | 155 | 1.8 / 3.8 / 8.1 | 2.9 / 8.6 | 10 | 1 / 0 / 4 / 3 / 2 |
| 2 / 900 / 4000 | 144 | 139 | 3.3 / 4.8 / 10.1 | 4.5 / 9.1 | 10 | 1 / 0 / 4 / 3 / 2 |
| 3 / 300 / 0 | 161 | 156 | 1.7 / 3.5 / 7.0 | 3.1 / 7.0 | 13 | 3 / 2 / 4 / 4 / 0 |
| 3 / 300 / 2000 | 158 | 153 | 2.0 / 3.5 / 8.1 | 3.1 / 7.1 | 11 | 3 / 0 / 4 / 4 / 0 |
| 3 / 300 / 4000 | 143 | 138 | 3.2 / 4.8 / 10.1 | 4.5 / 9.1 | 12 | 3 / 0 / 4 / 3 / 2 |
| 3 / 600 / 0 | 160 | 155 | 1.7 / 3.9 / 7.8 | 3.1 / 8.3 | 11 | 2 / 0 / 4 / 3 / 2 |
| 3 / 600 / 2000 | 157 | 152 | 2.0 / 4.1 / 8.1 | 3.1 / 8.3 | 11 | 2 / 0 / 4 / 3 / 2 |
| 3 / 600 / 4000 | 143 | 138 | 3.2 / 4.8 / 10.1 | 4.5 / 9.1 | 11 | 2 / 0 / 4 / 3 / 2 |
| 3 / 900 / 0 | 157 | 152 | 1.7 / 4.2 / 8.1 | 3.1 / 8.6 | 10 | 1 / 0 / 4 / 3 / 2 |
| 3 / 900 / 2000 | 156 | 151 | 2.0 / 4.3 / 8.1 | 3.1 / 8.6 | 10 | 1 / 0 / 4 / 3 / 2 |
| 3 / 900 / 4000 | 143 | 138 | 3.3 / 4.8 / 10.1 | 4.5 / 9.1 | 10 | 1 / 0 / 4 / 3 / 2 |

What the grid says:
- `wait` only adds delay. It removes no error.
- `stable` matters: 300 ms gives 11–16 differences, 900 ms gives 9–10.
- `after` hardly changes the errors. 2 instead of 1 removed one extra and one missing word.
- **The rules at 600 and 900 ms cannot be told apart** by differences of one or two events. The rule was also chosen on the same recordings it is scored on; there is no held-out test.

### The chosen rule (2 / 900 / 0) by group

| Group | Early / non-last | Delay: median / p90 / max | First emission: median / max | First commit today: median / max | Differ |
|---|---|---|---|---|---|
| P1 quick turns (8) | 39/65 | 2.3 / 4.8 / 7.2 | 3.0 / 4.7 | 14.9 / 17.6 | 5 |
| P2 one person talking on (8) | 63/63 | 1.4 / 1.8 / 3.4 | 2.8 / 7.2 | 19.0 / 22.2 | 2 |
| P3 two sentences (12) | 26/26 | 1.5 / 1.8 / 3.2 | 2.5 / 5.3 | 6.7 / 8.1 | 1 |
| P4 phone loudspeaker (4) | 29/36 | 2.1 / 6.2 / 7.6 | 2.8 / 8.6 | 14.1 / 20.2 | 1 |

- In quick turns the first turns come early, but 26 of 65 still wait for the commit. In one 300 ms run only 2 of 10 were early, because the partials stopped showing the later turns.
- Arabic monologues start later (first emission 5.3–7.2 s) because the first sentence is itself 4–5 s long.

### The 9 differences

| Case | Count | Effect for the user |
|---|---|---|
| Boundary: the partial had a full stop where the commit has a comma | 4 | None in the words; one sentence becomes two pieces |
| «جاي» / «جاية» (gender ending) | 1 | None in Turkish |
| «Merhaba.» emitted as «مرحبًا.» | 3 (3 timelines) | Guest's greeting attributed to the owner and translated the wrong way |
| Extra «Alo.» that the commit does not have | 1 | One extra «Alo.» |

Holding one-word sentences until stable for 2 s did not help (still 3 script errors); 3 s left 2.

### Stripping the emitted words from the commit

| Rule | Timelines with an extra or a missing word (of 32) | Extra words | Missing words |
|---|---|---|---|
| 1 / 300 / 0 | 4 | 4 | 4 |
| 1 / 900 / 0 | 1 | 2 | 2 («Buyurun.» swallowed) |
| 2 / 600 / 0 and 2 / 900 / 0 | 1 | 1 | 1 («ما») |
| 2 / 900 / 2000, 3 / 900 / 0 | 1 | 1 | 0 |

- All the 600 and 900 ms cases are one timeline, `p1-S2b-300ms-r1`. There the **commit itself** lost words: the partial ended «… تفضل. لا.» and the commit said «… Buyurun.» instead. Early emission can therefore also save words the commit drops.
- In 2 timelines the remainder starts after a comma, mid-sentence. No word is lost.
- The «Merhaba» cases strip correctly and are not counted here.

### How the partials behave

- **Pace:** one about every 0.39 s (p90 0.41 s).
- **They are re-decoded, not extended.** Only about 30 % of steps just add words. The last word changed in about 27 % of steps, 2–3 words in about 15 %, more than 3 in about 7 %.
- **Rewritten from the first word:** 0 times in clean audio, 8 of 232 steps in phone audio.
- **They shrink:** about 13 % of steps have fewer words than the step before, by up to 9 words. In mixed-language quick turns the text swings between a long and a short version for seconds, and later turns stay invisible until the commit. This is why "unchanged for `stable` ms" is needed.
- **The script flips** in 68 of 375 steps in P1, 25 of 232 in P4, 2 of 517 in P2 and 0 in P3.
- **Full stops come early, not late.** In 135 of 174 sentences the stop was there before any next word, about 0.3–0.5 s after the last word. But a stop at the very end of a partial is a guess: 261 of 432 distinct ones were not real sentence ends. Once words follow it, 23 of 198 were wrong. So `after ≥ 1` is essential.
- **Spurious first partial:** none in clean P timelines. In phone audio 5 («بس.», «مع السلامة.», «نعم.», «بسم», «مع»), always replaced. After a commit, a phantom «نعم.» on silence is common (3 of the 8 P1 timelines).

## 4. Part W: withdrawals

### W1. Through the live engine

| Condition | Trials | Heard, right speaker | Dropped as noise | No trace |
|---|---|---|---|---|
| (i) 0.3 s after playback, no echo | 30 | 22 | 8 | 0 |
| (ii) 2 s after playback | 30 | 17 | 12 | 1 |
| (iii) `speak:false`, 0.3 s after the text | 30 | 25 | 5 | 0 |
| (iv) first words of a session, after 3 s | 30 | **30** | 0 | 0 |
| Deploy case, Arabic voice speaking Turkish | 6 | **0** | 6 | 0 |
| Deploy case, native Turkish voices | 5 (+1 undecided) | 2 | 3 | 0 |

By word, conditions i–iii together (18 trials each):

| Word | Lost |
|---|---|
| «250.» | 13 |
| «Tamam.» | 9 |
| «Evet.» | 2 |
| «تمام.» | 2 |
| «نعم.» | 0 |

- No reply was given to the wrong speaker, and none was dropped as echo.
- Every one of these drops had `play:false`, except one deploy-case drop. The drop comes 0.7–1.2 s after the word ends, when the commit is due.
- The engine log agrees in total: 146 finals and 38 noise drops for the 60 sessions. Its per-scenario table in the log is not reliable, because two sessions ran at once and the time windows overlap.
- **Same audio, different result:** 7 words the engine lost were committed correctly by the shadow link, and others the other way round. The loss is partly chance.
- The accent is not the main cause: native Turkish voices were lost too, and the shadow lost the sentence in 11 of 11 decided trials.
- One trial is undecided because my script stopped before the commit.
- Material fault: one voice's «250.» clips are heard as «Yüz elli» or «Gözde». They are counted by speaker, not by words.

### W2. The recogniser alone

Outcome classes: **words**; **digits** (the commit is «250.», which the engine then drops itself); **empty** (a partial with the words, then an empty commit).

| Condition | Trials | Words | Digits | Empty | No message |
|---|---|---|---|---|---|
| Fresh link, 0.5 s silence | 20 | 17 | 3 | 0 | 0 |
| Fresh, 3 s zeros (with «250 lira.») | 24 | 23 | 1 | 0 | 0 |
| Fresh, 3 s faint noise | 20 | 17 | 3 | 0 | 0 |
| Fresh, 8 s zeros | 20 | 16 | 1 | 3 | 0 |
| Rotated after an Arabic commit, 2–4 s later | 20 | 14 | 0 | **6** | 0 |
| Turkish sentence, Arabic voice, fresh 3 s | 6 | 6 | 0 | 0 | 0 |
| Same, after an Arabic commit, 4.5–5.5 s | 9 | 2 | 0 | **7** | 0 |
| Native voices, after an Arabic commit, 5 s | 4 | 2 | 0 | **2** | 0 |

So the withdrawals **do** reproduce at the recogniser alone. In every case a partial appeared (usually the full, correct words) and the commit came back empty. No partial simply "went empty" and stayed so.

Controls (run 2; 5 trials each of the Turkish sentence, «تمام.» and «Tamam.»):

| Control | Empty: sentence | Empty: «تمام.» | Empty: «Tamam.» | Total |
|---|---|---|---|---|
| A. Fresh, 5.5 s zeros | 0 | 0 | 4 | 4/15 |
| B. Fresh, 1 s sent at once, then 4.5 s | 0 | 0 | 4 | 4/15 |
| C. After a commit, as the engine does | 3 | 1 | 1 | 5/15 |
| D. As C, without the replayed audio | 0 | 0 | 2 | 2/15 |
| E. As C, with faint noise | 0 | 1 | 2 | 3/15 |
| F. As C, silent link renewed every 2.5 s | 0 | 1 | 0 (+1 no message) | 1/15 (2 lost) |

**What sets it off:**
- **Silence on the link before the word is the clearest factor.** On fresh links: 0 empty of 70 with up to 3 s of silence, 11 of 50 with 5.5–8 s. The retry results in W3 show the same.
- For the Turkish sentence, rotation matters too: 12 of 18 empty on rotated links (native and Arabic voices) against 0 of 16 on fresh ones, up to 6 s of silence. Dropping the replayed audio gave 0 of 5.
- A–F are too small (15 each) to choose a prevention. Renewing a silent link looks worth a test, but 2 lost of 15 against 5 of 15 proves nothing.

### W3. The second try

Each lost span was sent as one burst on a new link, then 1.5 s of paced silence, twice with the live settings and twice with the languages swapped. Time runs from the decision to retry until the commit, and includes opening the link (about 0.16 s).

| Lost words from | Trials | Tries | Text returned | Right words | Time: median / p90 |
|---|---|---|---|---|---|
| Recogniser alone, live settings | 37 | 74 | 74 | 74 | 0.45 / 0.56 s |
| Same, languages swapped | 37 | 74 | 74 | 74 | 0.46 / 0.58 s |
| Live engine, span 1.9–5.3 s, live settings | 22 | 44 | 43 | see below | 0.47 / 0.60 s |
| Same, swapped | 22 | 44 | 44 | see below | 0.48 / 0.60 s |
| Live engine, span 6.6–10 s, both | 7 | 28 | **5** | 5 | 0.6–0.9 s |

- **Right words, engine spans of 1.9–5.3 s:** 68 of 68 without the faulty «250.» clips. The other 20 tries used those clips, and their text matches what the clip sounds like.
- **Slow cases:** 8 tries took 2.2–4.8 s, because opening the link took 1.4–4.0 s.
- **Why long spans fail:** a phantom «نعم.» had opened the utterance seconds before the real word, so "1.5 s before the first partial" took in 4–8 s of silence, and the retry came back empty too.
- **Excluded, 7 trials:** my script cut the word out of 5 spans (1.0–1.2 s) and ended 2 before the word was complete. All 28 tries came back empty. This is a fault of the test.
- One recogniser-only case that had sent no message at all was also recovered (4 of 4 tries, 3.5 s span).

**Does a retry invent words from silence?** 4 phantom «نعم.» partials (from 20 trials of a sentence followed by 7 s of silence) were retried 16 times: 0 returned text. That is reassuring but few.

**A cheaper option: use the last partial instead of a retry.** It held exactly the right words in 32 of 37 recogniser-only cases. The other 5 were a shortened sentence (3) or «Tamam.» in Arabic script (2). It would also turn phantom «نعم.» partials into finals, which the retry does not. The retry is better; the last partial could be the fallback if the retry fails.

### If it is built

- **Trigger:** an empty commit after a non-empty partial. Also consider an empty commit with clear speech energy and no partial: 3 of the 90 shadow results in conditions i–iii were like that, and one engine loss left no trace.
- **Span:** from the start of the speech energy minus at most 1.5 s, up to the empty commit. Not before the link's own start, or already committed words come back.
- **Digits:** let a text made only of digits through the segmenter's `hasLetters` check, or «250.» stays lost.
- **Order:** the retry takes about 0.5 s, sometimes several seconds. New speech can arrive first, so the recovered utterance must keep its place.

## 5. What the evidence rules out

- **"The vendor withdraws the words."** It keeps them in the partial and returns an empty commit.
- **Playback, or the time after it, as the cause.** Losses occur with speech off, and are higher at 2 s after playback than at 0.3 s.
- **Echo as the cause.** No echo was fed in any trial.
- **A too-short word as the only cause.** «نعم.» and «Evet.» were almost never lost; a 2–3 s sentence was lost most.
- **Swapping the languages as a remedy.** Same result as the live settings.
- **`wait` as a safety measure,** and long stability for one-word turns as a cure for the «Merhaba» error.

Not shown: how much of the 22–44 % "noise" in the owner's real sessions is lost speech. In this test nearly all drops were lost words (35 of 38), but the test had no real room noise. TTS voices in clean audio are also easier than real speech.

## 6. Fixtures

32 files in `engine/test/fixtures/stt-timelines/`, pretty-printed UTF-8:
- `p1-{S2a,S2b}-{300,600}ms-r{1,2}.json` (8)
- `p2-{tr,ar}-{W,M}-r{1,2}.json` (8)
- `p3-{tr,ar}-{W,M}-r{1,2,3}.json` (12)
- `p4-phone-{p1-S2a-300ms,p1-S2b-600ms,p2-tr-W,p2-ar-M}-r1.json` (4)

Fields: `name, group, rep, channel, gapMs, query, audioMs, tailMs, error, plan[{sid, lang, voice, text, startMs, endMs}], messages[{t, type, text, words[{text, start, end, type}]}]`. `t` is ms since the first audio byte. `committed_transcript` messages carry only `t` and `type`, because they repeat the commit. The Arabic man-voice timelines contain a first commit of «مرحبًا.» alone (a pause inside the clip).

## 7. Spend

| Item | Amount | At list price |
|---|---|---|
| ElevenLabs speech (counter 13,094→14,051 and 14,190→16,569) | 3,336 credits | about $0.73 (inside the plan's quota) |
| Recogniser audio: 100.1 min from the script, 18.4 min through the engine | 118.5 min | $0.77–0.92 |
| Gemini, about 146 translations | | at most $0.05 |
| **Total** | | **about $1.55–1.70** |

This is slightly over the $1.5 limit. Run 2 cost more than estimated, mainly the engine's own spoken translations and the retries. No third run was made for that reason.
