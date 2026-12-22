<div align="center">

# MakharijPro AI

**Recite the Quran. Get told which word you got wrong, which Tajweed rule it broke, and why.**

Word-by-word Tajweed feedback for all **6,236 ayahs** — live as you recite, and in detail when you stop.

[![Flutter](https://img.shields.io/badge/Flutter-Android%20%7C%20Web%20%7C%20Windows-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![FastAPI](https://img.shields.io/badge/FastAPI-backend-009688?logo=fastapi&logoColor=white)](https://fastapi.tiangolo.com)
[![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white)](https://python.org)
[![Model](https://img.shields.io/badge/ASR-streaming%20zipformer-orange)](https://huggingface.co/Quran-Lab/zipformer_p-arabic-v3)
[![License](https://img.shields.io/badge/license-NPL--1.2%20(no--profit)-red)](#honest-limitations)

</div>

---

## What it does

Open the mushaf-style reading page and start reciting. **Words light up as you say them** — driven by the recogniser hearing you, not by a timer guessing.

When you stop, every word you actually recited gets a verdict:

- ✅ **Correct**, or
- ⚠️ **A named mistake** — `madd` · `ghunnah` · `ikhfa` · `idgham` · `shaddah` · `makhraj` · `harakat` · `skipped`, each with its own colour — with an explanation and **playback of the exact slice of your own recording** it was judged on.

Words you never recited stay grey. They are never counted against you.

### Beyond the verdict

| Feature | What it gives you |
|---|---|
| 📖 **Per-word Tajweed reference** | Tap any word: which **makhraj** it is articulated from, which rules it carries, how many counts its madd should be held — **77,429 words**, model-free, always correct |
| 🎧 **Hear a Qari** | Reference recitation from **Sudais, Alafasy, or Yasser ad-Dussary** |
| 📊 **Progress tracking** | Accuracy trend, per-rule mastery, practice-activity heatmap, streaks |
| 🎯 **Practice plan** | Built from the rules *you* actually break, not a fixed syllabus |
| 🙋 **"I said it right"** | Disagree with any flag. The app records it instead of arguing (see [limitations](#honest-limitations)) |

---

## How the analysis actually works

This is the part worth reading.

The recogniser transcribes recitation into a **phoneme stream whose alphabet encodes Tajweed directly**:

| Rule | How it appears in the phoneme stream |
|---|---|
| **Madd** (elongation) | a run of repeated `ا` / `ۥ` / `ۦ` |
| **Ghunnah** (nasalisation) | a run of `م` / `ن` |
| **Shaddah** (doubling) | a doubled consonant |

So **diffing** that stream against the ayah's canonical sequence doesn't just say *something differed* — it recovers **which rule was broken**. No separate Tajweed classifier, no hand-written rule engine.

> **The hard part wasn't the model — it was the mapping.**
> The recogniser's *phonetic units* and the *written words* on screen only line up for **2,121 of 6,236 ayahs**. Tajweed fuses words across boundaries; the muqatta'at split the other way. See [`backend/app/word_mapping.py`](backend/app/word_mapping.py).

---

## Quick start

> **Everything heavy is already in this repository** — the 69 MB recogniser, the 77,429-word Tajweed table, and 258 reference recitations. No model download, no Hugging Face account.

### 1 · Backend

```bash
cd backend
python -m venv .venv
.venv/Scripts/pip install -r requirements.txt
```

You need **one** file this repo deliberately does not contain: a Firebase service account key at `backend/serviceAccountKey.json`.
Generate it from **Firebase Console → Project Settings → Service Accounts → Generate new private key**. Without it, every authenticated endpoint returns 503.

```bash
.venv/Scripts/python -m uvicorn app.main:app --port 8000
```

A healthy startup logs its parts loading:

```
INFO:app.firebase_admin_setup:Firebase Admin initialized
INFO:root:Phoneme analysis service loaded -- word-level analysis available
```

### 2 · App

```bash
cd frontend
flutter pub get
flutter run
```

Point the app at your backend in [`lib/services/api_config.dart`](frontend/lib/services/api_config.dart):

| Running on | Use |
|---|---|
| Windows / web, same machine | `127.0.0.1:8000` *(default)* |
| Android emulator | `10.0.2.2:8000` |
| Physical phone, same Wi-Fi | start the backend with `--host 0.0.0.0` and build with `--dart-define=API_BASE_URL=http://<laptop IP>:8000`. If the router gives the laptop another address, a debug or profile build finds it again by itself; on another network, tap *Settings → Developer → Backend address → Find it for me* |
| Physical phone, cable | run `adb reverse tcp:8000 tcp:8000` and keep the default |

> `adb reverse` does **not** survive a disconnect — re-run it after replugging.

Debug and profile builds allow cleartext to a dev backend. Release builds do not, and must reach it over https/wss.

To test or show the app on a phone, build with `flutter build apk --profile`: a debug build runs the app's code without optimising it, so it is slower there.

### 3 · If you are not the original owner

`firebase_options.dart` and `google-services.json` are committed and point at the original Firebase project, which you cannot authenticate against. Replace both with `flutterfire configure` and generate your own service account key.

---

## Repository layout

```
frontend/   Flutter app (Android, web, Windows)
backend/    FastAPI — recitation analysis, live streaming socket, session history
ml/         training (Track A), evaluation harnesses, and the Tajweed table extractor
```

### API surface

```
POST  /api/v1/sessions/analyze_word_level     word-by-word verdicts for a recording, from any ayah, across surahs, any length
WS    /api/v1/sessions/stream                 live cursor while reciting; "finish" judges the recitation on the socket
POST  /api/v1/sessions/{id}/word-feedback     "I said it right"
GET   /api/v1/tajweed/word/{s}/{a}/{i}        makhraj + rules for one word
GET   /api/v1/tajweed/ayah/{s}/{a}            the whole ayah
GET   /api/v1/tajweed/examples/{rule}         real Quranic words carrying a rule
GET   /api/v1/progress · /achievements · /practice-plan · /rattil/*
```

---


### Recently measured and fixed

| Fix | Before | After | Guard |
|---|---|---|---|
| Live cursor stopping for good, 30 ayat of Al-Baqarah, ordinary people | after 10–11 ayat | **follows to the end** | 0 of 990 updates ahead of the voice |
| Waiting for the result of a 7–8 minute recitation | 59–101 s, or refused | **under 6 s** | the same analysis as an upload |
| Result showing words never recited, 213 stops | 88 words, then 27 | **0** | none of the recited words missing |
| Last word recited shown as not recited, 699 stops | 264 | **3** | no word added |
| "Ameen", talking, an ayah repeated | counted against a word | **left out** | 28 → 28–29 false flags in 2,250 words |

What was wrong and how it was measured: [`ml/eval/README.md`](ml/eval/README.md#reciting-on-and-on-the-cursor-and-where-the-result-ends).
Harnesses: [`live_recitation.py`](ml/eval/live_recitation.py) · [`measure_recited_spill.py`](ml/eval/crossmodel/measure_recited_spill.py) · [`measure_live_overrun.py`](ml/eval/crossmodel/measure_live_overrun.py)

---

## Reliability safeguards

The app does not treat every recogniser difference as equally certain:

- near-silent or severely clipped audio is rejected with an actionable retry;
- the quiet/noisy tail of real learner recordings is decoded twice (original
  plus conservative enhancement), and disagreement lowers certainty rather
  than inventing a confirmed error;
- a single generic Makhraj difference is `needs_review`; multiple independent
  findings can be confirmed, while every flagged word remains available for
  playback and re-attempt;
- Madd/Ghunnah findings persist token-timestamp duration evidence for later
  teacher-label calibration; that evidence is not presented as exact 2/4/6
  count measurement before it is validated;
- every session stores the acoustic model id, analysis-pipeline version, audio
  quality metrics and enhancement version.

The quality thresholds are measured against all 773 labelled learner clips,
not chosen from professional Qari audio. Current policy sends 67/773 clips to
the dual-decode path and hard-rejects none of that corpus. Reproduce it with
[`measure_audio_quality.py`](ml/eval/measure_audio_quality.py); the
review/confirmed trade-off is reported by
[`measure_quality_consensus.py`](ml/eval/measure_quality_consensus.py).

## Training MakharijPro's verifier

`I said it right` feedback now snapshots the exact word features, analysis
version and recording-quality context. [`ml/verifier/`](ml/verifier/) converts
an owner-exported Firestore session dump into anonymous JSONL and trains a
small, inspectable flag verifier with a learner-disjoint validation split.

The trainer refuses to export from fewer than 200 verified word labels or 20
learners and excludes unverified self-reports by default. No verifier trained
from the app's own feedback is enabled yet: that needs teacher-reviewed labels.

What is enabled is narrower. A second, small recogniser hears every word again. A
letter mistake it does not back is withdrawn; every madd, ghunnah, ikhfa, idgham
and shaddah is timed, and so is a noon or meem that must have no ghunnah (izhar);
and another zabar, zer or pesh is reported. What only it
noticed is shown as "listen again" and lowers no score. With one mistake planted in
every ayah of 2:1–10, four Qaris' voices not used while working on it, the app
noticed 34 of 40 (17 at first). Of learners' clips labelled right, 11% lose score and
32.5% have something to listen to again. Method, full figures and where it does less
well (another *letter* is noticed only about one time in three):
[`ml/eval/README.md`](ml/eval/README.md#route-5--mistakes-made-on-purpose-tried-it-is-in-the-app).

## Honest limitations

- The base recogniser is Quran-Lab's zipformer; MakharijPro owns the alignment,
  quality, verification and feedback layers around it, not those base weights.
- The learner corpus has clip-level correctness labels, so it measures false
  accusations and whether a bad clip was noticed, not whether the exact right
  word/rule was found.
- Timestamp duration evidence is collected for Madd/Ghunnah, but exact count
  verification stays inactive until teacher-labelled word durations calibrate
  it.
- Denoising cannot recover overlapping speech or a clipped microphone. The app
  asks for another recording instead of pretending those signals were repaired.
- The bundled phoneme model uses NPL-1.2 (non-profit); commercial deployment
  needs an appropriately licensed recogniser.

---
