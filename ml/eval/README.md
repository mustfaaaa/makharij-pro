# Evaluation on real learner recitations

Every number the Tajweed detector had been judged by came from professional Qari
recordings — Sudais, Alafasy, Yasser Ad-Dussary. That answers *"does it agree
with a perfect reciter"*, which is not the question the app has to get right.
The question that matters is *"does it accuse a learner of a mistake they did
not make"*, because an invented mistake costs the user's trust in every other
verdict on the screen.

This directory answers that against labelled recordings of ordinary people.

## The corpus

[RetaSy/quranic_audio_dataset](https://huggingface.co/datasets/RetaSy/quranic_audio_dataset)
— crowd-sourced from non-Arabic speakers
([paper](https://arxiv.org/abs/2405.02675)). 6,828 clips, 11.5 hours, 1,289
reciters, 82 countries, roughly even male/female, including children.

Not committed (~1.2 GB). To fetch it:

```bash
mkdir -p ml/data/quranic_audio_dataset && cd ml/data/quranic_audio_dataset && for i in 0 1 2; do curl -L -O -C - "https://huggingface.co/datasets/RetaSy/quranic_audio_dataset/resolve/main/data/train-0000${i}-of-00003.parquet"; done
```

What the corpus actually yields, measured rather than assumed:

| | clips | |
|---|---|---|
| total | 6,828 | |
| labelled `correct` / `in_correct` | 911 | the only labels that state whether the *recitation* was right |
| … also resolvable to an ayah | **773** | 353 correct + 420 incorrect, 88 reciters, 46 ayahs |
| unlabelled | 5,600 | no ground truth; usable for fine-tuning later, not for scoring |
| not Quran at all | ~900 | Adhan, At-Tahiyyat, Subhanaka, Salawat, du'as |
| other labels | 317 | `multiple_aya`, `not_match_aya`, `in_complete`, `not_related_quran` |

**Resolution was the gate.** The dataset names a clip by the surah's English
name and the ayah's Arabic *text*, never by number, in a different orthography
from the app's Quran asset. Exact matching resolved 18.8%. Three orthographic
differences accounted for nearly all the misses — plain alif vs connecting
hamza (`الدين` / `ٱلدين`), Farsi `ی` `ک` vs Arabic `ي` `ك`, and a superscript
alef written out in one source and not the other (`مَٰلِكِ` / `مَالِكِ`, but
`ٱلرَّحْمَٰنِ` / `الرَّحْمَنِ` goes the other way). Folding alif away entirely on
both sides takes it to 73.1%, and what remains is material that should not
resolve. See `quran_match.py`.

## What can and cannot be measured here

The labels are **per clip**, not per word. So:

- on a clip a human marked `correct`, any flag at all is a false positive — an
  exact measurement;
- on a clip marked `in_correct`, whether the detector noticed anything — a real
  detection rate;
- whether the **right word** was flagged — *not measurable*. Nothing in this
  directory claims it.

## Running it

```bash
python ml/eval/build_manifest.py        # parquet -> 773 clips + manifest.csv
```
```bash
python ml/eval/run_evaluation.py        # runs the app's real pipeline, ~4 min
```
```bash
python ml/eval/calibrate_thresholds.py  # fits the decision thresholds
```

`run_evaluation.py` caches every clip's per-word expected/predicted phonemes to
`results/word_level.jsonl`, so calibration re-scores thousands of candidate
settings without the recogniser ever running again.

## What calibration does — and does not — do

It does **not** retrain anything. The Quran-Lab zipformer is untouched; it is
not the weak part, and 773 clips could not fine-tune it honestly anyway.

What gets fitted is where the line sits between *"the recogniser heard something
different"* and *"the reciter made a mistake"* — the tolerances in
`backend/app/tajweed_diff.py`. Those were chosen by watching what the recogniser
does to Qari audio, because that was the only audio available. Fitting them to
labelled learner data is the one part of this system that labelled data can set
honestly.

Method:

- fits only on clips whose reciter is known, split **by speaker**, so no reciter
  appears on both sides of the split;
- clips with an unknown reciter are never fitted on and are reported separately
  — they cannot be proven disjoint from anyone, so they are held out wholesale;
- the selection rule is fixed before looking at results: **maximise detection
  subject to a clip-level false-positive rate at or below 10%**, the same bar
  Track A's own threshold calibration used (`ml/README.md`, Phase 13).

The fit split chose the setting, so its own improvement is not evidence. The
validation and held-out columns are the ones that count.

## Results

### Baseline — the app when this harness was first run, on 773 labelled learner clips

*(Current numbers, re-measured at HEAD: 41.9% of correct clips flagged, 17.2%
of words, 73.1% of mistakes caught, 12.2% of words wrongly shown as unread.
Run `ml/eval/measure_false_alarms.py` for today's figures — the table below is
the starting point everything since is measured against, not a claim about the
app as it stands.)*

|  | professional Qaris | real learners |
|---|---|---|
| words wrongly flagged | **1.0%** | **19.3%** |
| clips wrongly flagged | — | **42.8%** (151 / 353) |
| mistakes detected | — | 73.8% (310 / 420) |
| balanced accuracy | — | 65.5% |

Nearly one correct recitation in two is accused of something. The gap to the
Qari figure is the whole point of this evaluation: it was invisible until real
learner voices were measured.

False positives are not spread evenly across the rules — 168 of the 249 wrongly
flagged words are blamed on `makhraj`, the catch-all bucket that also absorbs
the recogniser's own error. Detection holds up across genders (male 78%, female
71%) and the false-positive rate does too (38% vs 40%), so this is not a bias
against a particular voice; it is a weak detector for everyone.

### Calibration — fitted, and it did not help

54 settings, speaker-split, cost-asymmetric selection rule fixed in advance. No
setting reached the 10% false-positive budget, and **none beat the shipped
setting on both unseen splits.** The trade-off is close to 1:1:

| `MAKHRAJ_MIN_FINDINGS` | false positives | detection | balanced |
|---|---|---|---|
| 1 (shipped) | 46.6% | 74.6% | **64.0%** |
| 2 | 28.1% | 52.0% | 62.0% |
| 3 | 23.6% | 36.4% | 56.4% |

*(held-out split, 351 clips)*

So the thresholds were already sitting at the best available separation, and
they stay where they are. **Threshold placement is not what limits this
detector.**

### What that actually means

The pipeline compares recognised phonemes against a canonical sequence, so it
cannot tell a mistake apart from a misrecognition. On skilled reciters the
recogniser is accurate enough that almost every difference is a real mistake.
On learner voices — accented, hesitant, often children — its own error rate is
comparable to the signal being measured, and no decision threshold can separate
two things that arrive mixed together.

Two routes forward were proposed here, in cost order. **Both have now been
run.** What follows is what they returned, replacing what this section used to
predict.

### Route 1 — swap the recogniser. Tried. It is worse out of the box.

The proposal was that [`obadx/muaalem-model-v3_2`](https://huggingface.co/obadx/muaalem-model-v3_2)
needs "no training required; just run it through this harness". It was run
(`ml/eval/transcribe_with_muaalem.py`, `ml/eval/compare_recognisers.py`) over
the same clips, scored by the same code, against a character-for-character
identical reference:

| correctly-recited clips | in production | candidate |
|---|---|---|
| median phoneme error rate | **0.069** | 0.154 |
| clips coming back essentially clean | **61.7%** | 31.6% |

Its published 0.16% PER is a number from expert reciters, and it does not
survive learners — the same blind spot the 1.0% Qari column above has. Two
measurement faults were found and fixed along the way, both of which had been
handicapping the candidate: 47 ayah-1 clips were being scored against different
reference strings (the app prepends the basmala, the candidate's phonetiser
does not), and the candidate was given no silence padding while the production
recogniser gets 1.5s.

Worth recording for whoever tries integration: **the two phoneme alphabets are
identical** — 35 symbols, no divergence, both from `quran_transcript`. The
43-vs-251 vocabulary mismatch that looked like the main integration risk does
not exist; 251 is the model's internal token inventory, not the alphabet the
reference is written in.

### Route 2 — adapt to learner voices. Tried. It works.

`ml/train/` does this: speaker-disjoint split, frozen encoder with its output
cached (no GPU on the build machine), and the phoneme head trained on the 353
clips a human marked correctly recited. Across five speaker splits, on
held-out reciters:

| | before | after | in production |
|---|---|---|---|
| median PER | 0.154 | **0.088** | 0.092 |

The honest reading is parity, not victory: the tuned candidate is better on
four splits of five, and the medians differ by less than the spread between
splits. Parity is not yet a reason to ship — the candidate is 0.6B and decodes
4.4s of audio in 6.3s on CPU, against a 69MB int8 ONNX that runs in real time.
What it establishes is that the MIT, trainable path reaches the quality of the
licence-locked one.

**Correction to what this file used to say.** It recommended the 5,600
*unlabelled* clips as "the right material" for that fine-tuning. They are not,
and they were not used. Training a recogniser on audio paired with the
canonical text, without knowing whether the reciter actually said it, teaches
the model to emit the right answer regardless of what it heard — which destroys
the only thing this app does. Only the 353 clips with a human verdict were
used. The unlabelled clips are usable for a recogniser *if* something
establishes what was said in them; nothing here does.

Either way the harness is still the thing that settles it: any change can be
run against the same 773 clips and put next to these numbers.

### Route 3 — ask a second recogniser before accusing anyone. Tried. It is in the app.

Most false flags are the recogniser's own mishearings, and one recogniser cannot
tell those from a mistake. So each word it flags is now heard again by a small,
differently built one (HisnLabs Tajweed v2, 23 MB, Apache-2.0), and
`backend/app/second_opinion.py` withdraws the flag when that one does not back
it. The figures here are of that step alone; what it was later given to add is
under Routes 4 and 5.

Measured on reciters the check was not fitted to:

| | before | after |
|---|---|---|
| **QDAT, 158 learners against experts' transcripts** — told of a mistake the expert did not hear | 47 (29.7%) | **19 (12.0%)** |
| **RetaSy, 333 clips with a trustworthy label** — correct clips flagged | 30.9% | **14.7%** |
| … wrong clips noticed | 77.5% | 63.1% |
| … accuracy | 72.7% | 75.8% |
| **RetaSy, all 655 distinct clips** — correct clips flagged | 36.1% | **19.3%** |
| … wrong clips noticed | 71.1% | 55.5% |
| … accuracy | 67.8% | 67.1% |

What to read from it:

- **False accusations are halved or better. Overall accuracy is not much
  higher.** The app now misses more real mistakes: that is the price, and it was
  chosen, because an invented mistake costs a learner more than a missed one.
- *Trustworthy* means an expert's label, or three or more annotators agreeing.
  On the rest the annotators disagreed among themselves, so no detector can
  score well there. 105 of the 773 clips are repeats of another file; each
  recording is used once, and not at all if its copies were labelled differently.
- The second recogniser was trained on RetaSy audio (not on its right/wrong
  labels), so RetaSy may flatter it. QDAT is the independent check: nothing was
  fitted to it. Two choices were made with its figures in view, though: leaving
  ghunnah alone, and how much the planted mistakes below weigh.
- **A figure that looked fine and was not.** Fitted on clip labels alone, the
  check scored slightly better on RetaSy while withdrawing four in five mistakes
  that both recognisers plainly heard. `planted_mistakes.py` exposed it: correct
  recitations against a text with one letter changed, so the mistake is certain.
  With some of those in the fit, 91% of QDAT's and 81% of RetaSy's (unseen
  reciters) are kept. All of them were flagged before, so roughly one clear
  letter mistake in ten to five is now let through.
- Ghunnah flags are not checked here. Against the experts, 19 of 26 were right.
- It adds about 0.25 s to a 9 s recording, and nothing when no word is flagged.

A 0.6B model (`uabbas79/quran-phoneme-w2v-bert`) was tried as the second
listener too. It did not improve on the 23 MB one and ran about ten times slower.

To repeat it (QDAT's file: see `second_opinion_examples.py`), each script in
four parts, `k` = 0 to 3:

```bash
python ml/eval/second_opinion_examples.py k 4    # what both recognisers say per word
python ml/eval/planted_mistakes.py k 4           # mistakes that are certain
python ml/train/fit_word_verifier.py             # fits, tests on unseen reciters, writes the weights
python ml/eval/measure_second_opinion.py k 4     # the app's whole upload path; then `report`
```

### Route 4 — time the sounds that must be held. Tried. It is in the app.

Route 3 cost real mistakes, so the next question was which ones the app misses.
Against QDAT's experts it noticed 7 of 40 missing ghunnahs and 19 of 93 missing
ikhfas: a recogniser writes the hum the text leads it to expect. So
`backend/app/held_sounds.py` measures the hold from the second recogniser's
timings, in lengths of the reciter's own ordinary letters, and calls it short
below a limit that about one in 200 *right* holds falls under
(`measure_held_sounds.py`; 1,505 QDAT recordings of 161 people, and Qaris from
everyayah.com on about fifty other ayat). No wrong recitation set the limits.

| | missing ghunnah | missing ikhfa | short madd |
|---|---|---|---|
| wrong ones noticed, QDAT's own labels | 82.6% of 281 | 48.4% of 595 | 45.2% of 577 (1) |
| … experts' re-check of 159 recordings | 25 of 40 | 33 of 80 | 29 of 49 (1) |
| right ones stopped, learners | 0.2% | 0.0% | 0.1% |
| … experts' re-check | 0 of 118 | 0 of 65 | 0 of 103 |
| right ones stopped, Qaris | 0.6% | 0.9% | 1.0% |

(1) Measured on QDAT's madd before a hamza in the *next* word: nearly a third of the
Qaris shorten it, and that is valid, so the app only asks the learner to listen
again (Route 5). For the other madds there are no labelled mistakes, only the
Qaris' false alarms and the sounds cut short in Route 5.

The whole app, before any of this / with Route 3 / with both / after the fixes
under "Reciting on and on" below (3):

| | original | Route 3 | Routes 3 + 4 | the same after the fixes, before Route 5 |
|---|---|---|---|---|
| **RetaSy, 333 trustworthy clips** — correct clips flagged | 30.9% | 14.9% | 16.3% | **15.4%** |
| … wrong clips noticed | 77.5% | 63.1% | 68.1% | **67.3%** |
| … accuracy | 72.7% | 75.8% | 77.1% | **77.2%** |
| **QDAT, 158 learners** — told of a mistake the expert did not hear (2) | 46 | 19 | 15 | **12** |
| … missing ghunnah noticed, of 40 | 7 | 7 | 24 | **25** |
| … missing ikhfa noticed, of 93 | 19 | 19 | 39 | **39** |

(2) A flagged hum the expert also found missing no longer counts as a false one, so
the original is 46 here and 47 above; the 19 is by the older count.

(3) The weights of the letter check are still those fitted before the fixes. Fitted
again on the new word boundaries they kept fewer certain mistakes (RetaSy 72%
against 81%, QDAT 84% against 87%; QDAT was 91% before the fixes), so that fit was
not used. In `measure_second_opinion.py`'s joined recordings, ayat with a false flag
went from 84 to 90 of 288: one clip, drawn into 12 of the 48 recordings, has last
words that used to be shown as not recited and are now judged.

- A short hum that only the second recogniser noticed is `needs_review`: shown,
  never counted against the score. Teachers pass some of them (see the exam below).
- Echo and noise down to 8 dB did not raise the Qaris' false alarms; recitation
  sped up 1.5 times did (5 of 61 ghunnahs).
- It adds about 0.5 s to a 9 s recording, since most ayat hold such a sound.
- **Tried and dropped:** a small model over several measurements (caught no more,
  and called a 0.8 s madd short); Qari recordings as a pattern of how each *letter*
  should score; and thresholds per letter pair learned from 3,229 recordings of
  ordinary people. Neither of the last two found more wrong letters. What would
  is recordings of wrong letters with the word named.

### Route 5 — mistakes made on purpose. Tried. It is in the app.

Someone read ten ayat of Al-Baqarah with madds and vowels wrong on purpose and was
told about none of them but the ghunnahs. Three reasons:

- The main recogniser had written the verse as it should be: nothing was flagged.
- Route 3 withdrew nearly every flag for a natural madd or a shaddah. Its model
  knows letters, not lengths, and no measurement above had those mistakes in it.
- Vowels were left to that same first recogniser, which noticed one wrong zabar in
  fifty in a Qari's voice.

So now every word is heard again, all held sounds are timed (`held_sounds.py`:
natural madds, idgham and shaddah too, and the madd before the next word's hamza),
and the second recogniser may report another zabar, zer or pesh, and ع/ء, ح/ه and
ق/ك exchanged, by itself. `spliced_mistakes.py` makes the mistakes, in correct
recitations: it cuts a sound short, or puts the same reciter's other vowel or
letter in its place.

| mistakes noticed | Qaris: at first / Route 3 / **now** | ordinary people: at first / Route 3 / **now** |
|---|---|---|
| natural madd left out | 70 / 1 / **94%** of 171 | 68 / 7 / **92%** of 188 |
| natural madd drawn out | 5 / 4 / **22%** of 171 | 9 / 9 / **22%** of 131 |
| obligatory madd cut short | 14 / 92 / **97%** of 81 | 11 / 85 / **88%** of 42 |
| madd before the next word's hamza | 4 / 1 / **94%** of 71 | 4 / 4 / **95%** of 41 |
| ghunnah | 79 / 92 / **96%** of 152 | 90 / 89 / **89%** of 108 |
| ikhfa | 86 / 91 / **91%** of 138 | 75 / 78 / **78%** of 76 |
| idgham cut short | 85 / 0 / **100%** of 14 | 67 / 8 / **89%** of 46 |
| idgham said with a clear noon | 14 / 52 / **85%** of 48 | 48 / 29 / **82%** of 75 |
| shaddah said once | 35 / 1 / **84%** of 171 | 51 / 2 / **89%** of 147 |
| another zabar, zer or pesh | 2 / 1 / **68%** of 171 | 13 / 8 / **67%** of 151 |
| another letter | 9 / 7 / **34%** of 166 | 33 / 25 / **39%** of 89 |
| *spliced, nothing changed* | 1 / 1 / *2%* of 172 | 5 / 6 / *8%* of 159 |

The limits were chosen with these in view. Seven Qaris' 2:1-10 was then joined with
one mistake in every ayah and given to the whole app; the last four were not used
until everything was settled:

| | first app | Route 3 | now |
|---|---|---|---|
| the three used while working, mistakes noticed of 30 | 9 | 6 | **25** |
| the four new ones, of 40 | 17 | 15 | **34** |
| flags on other words, all seven (686 words) | 6 | 0 | 2 |

What it costs, on recitations that are right:

- 3,903 words of 40 Qaris: 9 flags, and 53 more on the madd before the next word's
  hamza. Qaris may read that one with two counts, so it only asks to listen again.
- 2:1-30 through the live socket, eight Qaris, 3,823 words: 24 flags, 19 of them on
  one Qari (eight for that same madd). Three lower the score.
- RetaSy clips labelled right with any flag: 14.7% before, **32.5%** now; with one
  that lowers the score: 7.3% before, **11.0%** now. Wrong clips with any flag: 66.2%
  before, 77.5% now. Many of the new ones are really there to hear (*maliki* for
  *maaliki*, *rabi* for *rabbi*) in clips a teacher passed as a whole, but that was
  judged from the transcripts, not by a teacher.
- QDAT, 158 learners told of something the expert did not hear: 38 at first, 12
  before this, **28** now, 14 of them with a lower score. The new ones are mostly a
  two-count madd that the second recogniser did not write and the expert did. The
  hums noticed are as in Route 4; of 56 madds the expert heard short before the next
  word's hamza, 34 are noticed and were 0.
- The wait after 2:1-30 at real speed: 3.3 s, no flags, the cursor 1.2 s behind the
  start of an ayah (median).
- So what only the second recogniser noticed is shown as "listen again" and lowers
  no score.

What was tried on the way: without asking that the sounds on both sides be heard as
written, it misheard ط as ت, ص as س and د as ت too often on correct learners; that is
why only three pairs are reported. *Ghishaawatun wa lahum* came out with a zabar for
five Qaris of eight: a vowel whose noon merges into و or ي is not judged.

```bash
python ml/eval/spliced_mistakes.py qari k 4      # or crowd; every kind of mistake
python ml/eval/heard_otherwise.py qari k 4       # or long, retasy, bench, crowd: false hearings
```

### A ghunnah where there is none (izhar). It is in the app.

The same learner drew out the noon of وَلَهُمْ عَذَابٌ أَلِيمٌ on purpose: a tanween before a
throat letter is said clearly. The app said it was right. It only ever asked whether a
hum was too *short*, and the first recogniser had written the verse as it should be.

So a noon, tanween or meem that no rule hums is timed as well (`held_sounds.py`,
"clear"). Over 3.0 ordinary letters it is reported as a ghunnah mistake; 2.2 are enough
where the first recogniser wrote a hum too. The limit comes from the Qaris:
270 of their clear noons last 1.8 letters (median) and 2.6 at most, where their real
ghunnahs last 4.5. `measure_clear_noons.py` tells how many of the right ones are longer.

Meem is harder. A reciter may stop on it and breathe, and in a mosque the echo fills
the pause: with loudness alone, four stops of one Qari on 2:1-30 were called a hum. A long
meem now counts only if the second recogniser wrote it at least twice and the next letter
follows it at once.

| | noon and tanween | meem |
|---|---|---|
| hummed on purpose (spliced), Qaris' voices: noticed by the whole app | **67** of 72 | **94** of 127 |
| … ordinary people's voices | **41** of 51 | **19** of 72 |
| the learner's own words, 2:7 and 2:10, eight Qaris' voices | **9** of 11 | **9** of 12 |
| right recitations, some fifty ayat of the Qaris: flagged | **0** of 280 | **1** of 1,079 |
| right recitations, 2:1-30 and 32:1-30 of eight Qaris: flagged | **0** of 67 | **0** of 408 (1) |
| ordinary people's recordings that nobody has judged: flagged | 5 of 253 | 1 of 418 |

(1) The two rules for meem were made with these recitations in view, so that 0 is not
a test of them. 84 of the ayat are too long to be heard at once and were left out.

The hums are put in by `spliced_mistakes.py`: the reciter's own ghunnah in place of the
clear noon, or the noon drawn out to its length. Nobody has yet judged a real recording of this
mistake; the six in ordinary people's voices are only known to be long.

```bash
python ml/eval/measure_clear_noons.py
python ml/eval/spliced_mistakes.py qari k 4 0 extra_ghunnah,drawn_noon
```

### Reciting on and on: the cursor, and where the result ends

Shown to a teacher, the highlight stopped after 2:2 and never moved again. The
labelled sets above could not show it, because their clips are one ayah each. So:
2:1-30 and 32:1-30 joined from ayah recordings of nine Qaris (everyayah.com) and
of ordinary people (Tarteel's users, a different voice for every ayah), 15
recitations of three to twelve minutes, given to the app's own code. All of them
are correct recitations that end at a known word.

| | before | now |
|---|---|---|
| ayat of 30 the cursor followed: ordinary people (2:26 has no recording) | 10-11 | **28 of 28-29** |
| … the Qaris | 24-30 | **30** |
| stopping after any ayah, 699 Qari stops: last word shown as not recited | 264 | **3** |
| … words never said shown as recited | 272 | **0** |
| … false flags, before the second recogniser is asked | 815 | **378** |
| the same, 213 stops of ordinary people: last word missing / flags | 125 / 1264 | **0 / 1137** |
| wait for the result after 7-8 minutes | 59-101 s, or refused | **5.6 and 5.7 s** (1) |

(1) Through the app's own socket at the speed of the recitation, both at once on
one laptop (`live_recitation.py <who> 2 1 30 1`): ordinary people and Sudais. The
cursor was 2.4 s and 1.8 s behind the start of an ayah (median) and at most 11.7 s
and 6.9 s. The "before" is two Qaris and ordinary people, not timed through the socket.

What was wrong:

- **A waqf mark counted as a word heard.** Marks are written as words and are
  silent. 2:2 has two; one misheard word beside them and the cursor waited for ever.
  A cursor that has lost the reciter now looks for where they are.
- **Sounds were given to the wrong word** (2:2 *fihi*, *hudan*). Over a quarter of
  the Quran, words misfit by two sounds or more: 76 before, 7 now.
- **The last word needed an 85% match**, or it was "not recited". `_where_it_stopped`
  now picks the end whose text explains the whole recording best, and leaves out
  what is not of the text: an ayah said twice, "Ameen", "Sadaqallah", talking.
- **An ayah's last word lit up only when the next ayah began**, if its closing madd
  was held two counts (as right as six): 49 of 60 ayat, and "Alif Laam Meem" however
  long it was held. Now none of the 60.
- **Someone reciting on without pauses was "unclear"**: with less than a fifth of
  the recording silent, their own voice was taken for the noise.
- **Everything was listened to again only after stopping.** The finished ayat are
  now heard while the reciter goes on, and one step that took 26 s and 4 GB for a
  28-second ayah takes 0.2 s (the same answers to 13 digits).
- **"I seek refuge in Allah" at the beginning** sent the cursor from Al-Ikhlas to
  Al-Falaq, which opens with those words, and was then judged as the Basmala. So
  was another word after a very short first ayah. Both formulas are recognised now.
- **A breath inside an ayah was a mistake**: *rahmah* for *rahmatun* when stopping,
  and an ayah joined to the next one's *w* or *y*. Both are the rule; see
  `word_mapping.other_ways`.

The Qaris' 30 ayat again with something else in between; false flags in 2,250 words,
before the second recogniser is asked:

| plain | Ameen after every ayah | talking | every ayah twice | going back | "I seek refuge" first |
|---|---|---|---|---|---|
| 28 | 29 | 28 | 29 (174 before) | 28-29 | 28 |

Asked for one ayah, reciters often read the next one too, and all of that went to
the last word asked for (`measure_reading_on.py`, 160 recordings, 39 Qaris).
Recordings with a false flag: 130 at first, **2** now, the same two as when the
ayah is read alone. With an ayah of another surah after it instead: the same two.

The stop rule's few numbers were set on 2:1-30 and 32:1-30. On the
bundled recitations it had not seen (`measure_recited_spill.py`: Al-Fatihah and
101-114, three Qaris, 213 stops), words shown as recited that were not: 27 before,
**0** now, and none of those recited went missing. The live cursor was ahead of the
voice in 0 of 990 updates (`measure_live_overrun.py`).

```bash
python ml/eval/live_recitation.py crowd 2 1 30 1   # through the real socket at real speed
python ml/eval/measure_reading_on.py k 4           # then `report`
python ml/eval/crossmodel/measure_recited_spill.py
```

### Marks on the live page that the result does not have

A learner began Al-Furqan 4, saw وَقَالَ underlined while still reading, and found
nothing about it on the result, which was right. The live check began where the cursor
had *reported* the ayah, after its first word was said, so the beginning of the
recitation was judged with its first sounds missing. It now begins with the recording, and a
word that a later check opens on is not reported.

| short right recitations through the live socket, at 1.5 times their speed | before | now |
|---|---|---|
| eight Qaris, with a mark on a word the result calls right | 12 of 16 | **0** of 26, Al-Furqan 4-5 among them |
| ordinary people | not measured | 1 of 30 (one word of 174) |

A live mark can still be taken back: it is made with less of the recitation at hand
than the result. The score and the history come from the result alone.

```bash
python ml/eval/live_marks.py qari k 4 26 1.5     # then: live_marks.py report qari
```

### The exam: learners corrected word by word

`measure_reviewed_words.py`, on
[quran-recitation-errors](https://huggingface.co/datasets/sobolev210/quran-recitation-errors):
172 clips of 31 recordings, 46 with a mistake. Nothing was fitted to it.

| | original | Route 3 | Routes 3 + 4 | the same after the fixes, before Route 5 |
|---|---|---|---|---|
| clips the reviewer passed: flagged, of 126 | 30 | 28 | 29 | **24** |
| … score lowered | 15 | 15 | 9 | **1** |
| clips with a mistake: noticed, of 46 | 13 | 9 | 18 | **16** |
| … the very word the reviewer named, of 53 | 4 | 2 | 6 | **5** |

With Route 5 on top: 34 of the 126 passed clips have something to listen to again (24
before) and 1 loses score (1 before); 19 of the 46 are noticed (16 before), with the
very word in 6 of 53 (5 before). Nothing was changed after seeing this. So on real
learners it finds a little more and asks to listen again more often; the large gains
of Route 5 are on mistakes made by cutting and swapping sounds.

- **It is an easier exam than it should be.** It was opened once for a fitted
  length model (46 of 126 flagged, 19 of 46 noticed). Seeing that, the model was
  replaced by the plain limit, short hums were made review-only, and the reading-on
  bug was found and fixed. So the last column is not a first look.
- Route 3 did not halve false flags here (30 to 28): most were the reading-on bug.
- **Wrong letters are the open problem.** 40 of the reviewer's notes are about
  letters, and mostly both recognisers hear the right one. Of the 16 clips noticed,
  only 5 are flagged at the very word the reviewer named.

```bash
python ml/eval/held_sound_timings.py qdat k 4    # also qari, retasy; sources in the file
python ml/eval/measure_held_sounds.py            # the limits, and how they do
python ml/eval/measure_reviewed_words.py k 4     # then `report`
```

### One word at a time, and from memory (Rattil's Ustad and Mumtahin)

**One word of an ayah said alone** (`app/one_word.py`). Sent to the recitation check as it was, a Qari's
own word came back "not heard" 83 times in 137: one word does not say where in the ayah it belongs. Now
the word is heard between the Qari's neighbouring words and, by itself, by the Qaida's letter model.
Words cut from the ayat of As-Sudais and Ad-Dussary, 65 of them, 2026-12-23:

| said | right | again | another word | not yet |
|---|---|---|---|---|
| the word itself | **69%** | 29% | 2% | **0%** |
| a different word of the ayah | 9% | 32% | 54% | 5% |

Judged by the letter model alone, as if one sound had been another: a look-alike letter passes 8% of the
time and another vowel 2%; the rest is named or asked for again. The words are cut out of a recitation, so
their edges are not clean; the Qaida's words, which are said alone, pass more often (`ml/qaida/README.md`).
How learners do is not measured: there is no such recording.

- The rule that the letter model's "right" stands against a wrong letter only the recitation check hears
  was chosen after seeing 88 words drawn before these, of the same two Qaris (64% right, 32% again before it).
- An earlier rule called a held sound short at the first take. It did so for 6 of 120 right words, mostly
  for a hold the cut had shortened; now it is a hint first.

**Going on from memory** (`app/examiner.py`), the same two Qaris, 2026-12-23. Only whether a word was said:

| | said | unclear | missed |
|---|---|---|---|
| every word recited (472) | **95%** | 4% | 1% |
| a word cut out (88) | 14% | 20% | **66%** |
| words after an early stop (306) | 3% | 3% | **94%** |
| another ayah recited (418) | 13% | 24% | 62% |

Words left out are found less often than words never reached, partly because a cut leaves some of the word
behind. Most of what was unclear or missed are the shortest words (مَا، فِى، مِن).

```bash
cd backend
python ../ml/eval/measure_one_word.py yasser_ad_dussary 60 1
python ../ml/eval/measure_examiner.py yasser_ad_dussary 45 1
```

### When each letter is said (the words and the drawing that follow the voice)

`app/sound_times.py` lays the ayah's known sounds over the second recogniser's frames (20 ms) and takes the
best path. It decides nothing about a learner; it lights the words of an ayah and moves the Qaida's drawing. Nobody has marked these
recordings by hand, so it is checked where loudness alone shows the moment: after ت د ط ق ك a held breath
bursts into the vowel. Forty clips a Qari, 2026-12-23:

| Qari | places looked at | with a clear jump | median error | more than 0.05 s away |
|---|---|---|---|---|
| Alafasy | 71 | 60 | +0.02 s | 0% |
| Ad-Dussary | 71 | 64 | +0.02 s | 6% |
| As-Sudais | 71 | 36 | +0.02 s | 6% |

The jump is looked for within 0.2 s of the time given, so a larger error shows only as a place without a
jump. The first recogniser was tried before and came about 0.26 s late: it gives a syllable when it ends.

```bash
cd backend
python ../ml/eval/measure_sound_times.py yasser_ad_dussary 40
```

### A last word said badly was not there at all (2026-12-24)

Reported from the phone: Al-Fatiha to its end, its last word said twice, and neither the cursor nor the
result had it. A word said badly could lose more points than it earned in `_where_it_stopped`, and then the
reciter had "stopped before it", with no mistake shown. `said_badly` now looks for its consonants in what is
left over. Before and after, on the same input:

| | before | after |
|---|---|---|
| text with a badly said last word, cursor does not reach it (202) | 86 | **5** |
| the same said twice (232) | 62 | **0** |
| ayah 3 of Al-Fatiha begun badly and stopped in, word missing from the result (36) | 27 | **3** |
| text stopped inside a word, or with Ameen or talking after it (780): a word never said is claimed | 8 | 9 |
| recordings marked wrong by teachers (175): last word in the result / reached live | 130 / 89 | **137 / 98** |
| recordings marked right (152): the same / words flagged | 136 / 127 / 81 | 139 / 130 / 84 |
| Qaris, one ayah (269): last word in the result / words flagged | 269 / 12 | 269 / 12 |

The text rows are the text's own sounds with one consonant changed to a near one, shaddah and madd
shortened and up to one sound in ten misheard; the others are recordings (`quranic_audio_dataset`, `qari`),
before the second recogniser's check. The three more flags on right recordings are on last words that were
missing before. What the reciter who reported it said is not known: recordings are not kept.
