<div align="center">

<img src="frontend/assets/icons/app_icon.png" width="110" alt="MakharijPro AI">

# MakharijPro AI

**Recite the Quran. Hear which word needs work, which Tajweed rule it is about, and why.**

Word-by-word Tajweed feedback for all **114 surahs** and **6,236 ayahs**:<br>live while you recite, and in detail when you stop.

[![Flutter](https://img.shields.io/badge/Flutter-Android%20%7C%20iOS%20%7C%20Web%20%7C%20Windows-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![FastAPI](https://img.shields.io/badge/FastAPI-backend-009688?logo=fastapi&logoColor=white)](https://fastapi.tiangolo.com)
[![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white)](https://python.org)
[![Firebase](https://img.shields.io/badge/Firebase-sign--in%20%26%20data-DD2C00?logo=firebase&logoColor=white)](https://firebase.google.com)
[![Free](https://img.shields.io/badge/free-no%20ads-1F4D3A)](#credits-and-licences)

[Features](#features) · [How it works](#how-the-check-works) · [Accuracy](#how-good-is-it) · [Run it](#run-it) · [API](#api) · [Team](#team)

</div>

<table>
<tr>
<td align="center" width="33%">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/home-dark.webp">
<img src="docs/screenshots/home-light.webp" width="230" alt="Home: go on from where you stopped">
</picture>
<br><b>Home</b>
</td>
<td align="center" width="33%">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/reader-dark.webp">
<img src="docs/screenshots/reader-light.webp" width="230" alt="A surah on the reading page, with the microphone below">
</picture>
<br><b>Read and recite</b>
</td>
<td align="center" width="33%">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/qaida-dark.webp">
<img src="docs/screenshots/qaida-light.webp" width="230" alt="A Qaida lesson with the drawing of the mouth">
</picture>
<br><b>Noorani Qaida</b>
</td>
</tr>
<tr>
<td align="center" width="33%">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/rattil-dark.webp">
<img src="docs/screenshots/rattil-light.webp" width="230" alt="Rattil: Qari, Ustad and Mumtahin">
</picture>
<br><b>Rattil AI</b>
</td>
<td align="center" width="33%">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/ustad-dark.webp">
<img src="docs/screenshots/ustad-light.webp" width="230" alt="The Ustad practising one word">
</picture>
<br><b>Ustad</b>
</td>
<td align="center" width="33%">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/progress-dark.webp">
<img src="docs/screenshots/progress-light.webp" width="230" alt="Progress, with a map of the surahs recited">
</picture>
<br><b>Progress</b>
</td>
</tr>
</table>

## Features

### Recite and be checked
- **Live following.** Words light up as you say them, because the app hears you, not because of a timer.
- **Any length.** Start at any ayah of any surah or juz, and read on into the next surah.
- **A verdict for each word you recited.** Words you did not reach are not counted.
- **The mistake has a name:** makhraj, harakat, madd, ghunnah, ikhfa, idgham, shaddah, or a skipped word. It is explained, and you can hear that moment of your own recording.
- **Try the word again** on the spot, or say "I said it right" and it is recorded and left out of your practice plan.

### Read and listen
- Uthmani or IndoPak script, adjustable text size, translation and transliteration.
- Hold any of **77,429 words** for its makhraj and the rules it carries.
- Listen to Sudais, Alafasy or Yasser Al-Dosari.
- A Tajweed rules library with examples, saved surahs and rules, and search.

### Noorani Qaida
- **24 lessons in five stages**, from single letters to the Tajweed rules, in the order of the book.
- One Qari reads all **347 items**.
- An animated drawing shows where in the mouth each letter is made.
- What you say is checked sound by sound. Passing 80% of a lesson opens the next.

### Rattil AI, three companions
| | |
|---|---|
| **Qari** | Ask for a recitation in your own words, ask about Tajweed, or recite after the Qari word by word. |
| **Ustad** | Takes the words you got wrong before and practises them with you, one at a time, down to the single letter. |
| **Mumtahin** | The Qari begins an ayah and you finish it from memory. |

### See yourself improve
- Streak, words matched over time, the rules you are flagged on most, milestones, and a map of the surahs you have recited.
- A practice plan built from your own mistakes, with the words themselves.
- Light and dark themes. Sign in with Google or email, and delete your account and its data from inside the app.

## How the check works

```mermaid
flowchart LR
    A[Your voice] -->|live stream| B[Main recogniser<br>writes the sounds]
    B --> C[Compared with how<br>the ayah should sound]
    C --> D[Second recogniser<br>hears every word again<br>and times held sounds]
    D --> E[A verdict for each word:<br>right, a named mistake,<br>or listen again]
    B -.->|where you are| F[Words light up]
```

1. The phone streams your voice to the server.
2. A speech recogniser writes it down as **sounds**, not words. Its alphabet carries Tajweed: a madd is a
   repeated vowel, a ghunnah a repeated م or ن, a shaddah a doubled letter.
3. Those sounds are compared with what the ayah should sound like, so a difference says which rule it is about.
4. A second, smaller recogniser hears every word again. A letter mistake it does not back is withdrawn, and
   held sounds (madd, ghunnah, ikhfa, idgham, shaddah) are timed.
5. What only the second one noticed is shown as "listen again" and does not lower the score.

[`FLOW.md`](FLOW.md) walks through this in the code, step by step (in Roman Urdu).

## How good is it

| Measured on | Result |
|---|---|
| Seven Qaris' recitation of 2:1–10 with one mistake planted in every ayah; the four voices not used while working on it | 34 of 40 mistakes noticed |
| 333 learners' clips with a trustworthy label, before the last step was added | 77.2% judged correctly |
| Learners' clips labelled right | 11% lose score, 32.5% have something to listen to again |

**Known limits**

- Wrong *letters* are the weak point: only about one in three is noticed.
- Clips are labelled right or wrong as a whole, so they do not show whether the exact word was found.
- Reciting over other voices, or into a clipping microphone, cannot be repaired. The app asks for another recording.

Methods, full tables and what was tried and dropped: [`ml/eval/README.md`](ml/eval/README.md).

## Built with

| Part | With |
|---|---|
| App | Flutter, Bloc, go_router |
| Server | FastAPI, WebSocket for the live recitation, Docker, Caddy |
| Speech | sherpa-onnx and ONNX Runtime, on an ordinary processor (no GPU) |
| Accounts and data | Firebase Authentication, Cloud Firestore |
| Rattil's chat | The app's own reader first, Google Gemini for what it does not understand. Quran text that Gemini writes itself is taken out. |
| iPhone build | Codemagic |

The Android app talks to a server on AWS. The iPhone app builds and opens in the simulator; it has not been
tried on a real iPhone yet.

## Run it

The models, the Tajweed table and the Qaida audio are in this repository, so there is no model to download.
On Windows, once steps 1 and 2 are set up, `run-on-laptop.bat` starts everything and opens the app in the browser.

**1. Backend**

```bash
cd backend
python -m venv .venv
.venv/Scripts/pip install -r requirements.txt
.venv/Scripts/python -m uvicorn app.main:app --port 8000
```

- Sign-in, history and recitation checking need a Firebase service account key at
  `backend/serviceAccountKey.json` (Firebase Console → Project settings → Service accounts). Never commit it.
- Rattil's chat uses Gemini when `backend/.env` has a key. Copy [`backend/.env.example`](backend/.env.example).

**2. App**

```bash
cd frontend
flutter pub get
flutter run
```

| Running on | Backend address |
|---|---|
| Windows or web, same machine | nothing to set |
| Android emulator | nothing to set |
| Phone on a cable | `adb reverse tcp:8000 tcp:8000`, again after each replugging |
| Phone on the same Wi-Fi | start the backend with `--host 0.0.0.0`, and build with `--dart-define=API_BASE_URL=http://<laptop IP>:8000` |

A release build only talks to the `https` address it was built with:

```bash
flutter build apk --release --dart-define=API_BASE_URL=https://<server>
```

**Tests**

```bash
cd backend && .venv/Scripts/pip install pytest && .venv/Scripts/python -m pytest
cd frontend && flutter test
```

Another Firebase project: run `flutterfire configure`, make your own service account key, and put the new
web client id in [`auth_service.dart`](frontend/lib/services/auth_service.dart).

## What is where

| Folder | |
|---|---|
| [`frontend/`](frontend) | The Flutter app |
| [`backend/`](backend/README.md) | FastAPI: the recitation check, live stream, Qaida, Rattil, progress |
| [`ml/`](ml/README.md) | Training, evaluation and the Tajweed table |
| [`dataset/`](dataset/README.md) | What data was used and where it comes from |
| [`deploy/`](deploy/README.md) | Putting the backend on a server |
| `site/` | Privacy policy, terms and account deletion pages |
| `codemagic.yaml` | The iPhone build |
| [`FLOW.md`](FLOW.md) | Every step of the app, linked to its line of code |
| [`archive/`](archive/README.md) | The project's first model and older scripts, no longer used |
| [`DESIGN.md`](DESIGN.md) | The design rules of the app |

## API

All paths begin with `/api/v1`. With the backend running, the full description is at `http://localhost:8000/docs`.

| | | |
|---|---|---|
| `WS` | `/sessions/stream` | Live recitation: where you are, then the result |
| `POST` | `/sessions/analyze_word_level` | Word-by-word verdicts for a recording |
| `POST` | `/sessions/{id}/reattempt` | One word tried again |
| `POST` | `/sessions/{id}/word-feedback` | "I said it right" |
| `GET` | `/sessions` · `/progress` · `/achievements` · `/practice-plan` | History and progress |
| `GET` | `/tajweed/word/{surah}/{ayah}/{word}` · `/tajweed/examples/{rule}` | Makhraj and rules of a word, and examples |
| `GET` `POST` | `/qaida/audio` · `/qaida/compare` | Hear a Qaida item, and have yours checked |
| `GET` | `/rattil/qaris` · `/rattil/recitation` | Reciters and their recitations |
| `POST` | `/rattil/chat` · `/rattil/teacher/word` · `/rattil/examiner/answer` | Qari, Ustad and Mumtahin |
| `DELETE` | `/account` | Deletes the account and what is kept about it |

## Credits and licences

- Main recogniser: [Quran-Lab zipformer](https://huggingface.co/Quran-Lab/zipformer_p-arabic-v3), NPL-1.2:
  **non-profit use only**. A commercial version would need another recogniser.
- Second recogniser: HisnLabs Tajweed v2, Apache-2.0.
- Qaida recordings: Mufti Mohammed Ghiyas Mohiuddin, *Al Qaida Al Nooraniya* by Qamar Apps, CC BY-SA 4.0.
- Qari recitations: [everyayah.com](https://everyayah.com).
- Photographs, in the app and in the pictures above: [`CREDITS.md`](frontend/assets/images/photos/CREDITS.md).

The recognisers are other people's work. The alignment, the mistake rules, the second check, the timing, the
Qaida's letter model and the app are ours.

## Team

**Hammad Fareed** · **Syed Mustafa** · **Hajra Khan**

Final year project, COMSATS University Islamabad, Abbottabad Campus.
