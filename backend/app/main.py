import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles

from .firebase_admin_setup import init_firebase
from .phoneme_analysis_service import PhonemeAnalysisService
from .qaida_audio import QaidaAudio
from .reference_words import SOURCE_FOLDERS, ReferenceWordAudio
from .sound_times import SoundTimes
from .tajweed_reference import TajweedReference
from . import config
from .request_log import RequestLog
from .analysis_metadata import ANALYSIS_VERSION, AUDIO_QUALITY_VERSION, PHONEME_MODEL_ID
from .rattil_assistant import AssistantUnavailable, FirestoreAssistantData, GeminiClient, RattilAssistant
from . import one_word, qaida_letters, second_listener
from .routers import account, assistant, coach, live, qaida, rattil, sessions, tajweed

logging.basicConfig(level=logging.INFO)


@asynccontextmanager
async def lifespan(app: FastAPI):
    try:
        # FLOW-START S2 [Backend]: Server start: Firebase (login + database) se connection.
        #   Server chalte waqt sirf ek dafa hota hai. Key na mile to server phir bhi chalta hai,
        #   login wale kaam 503 dete hain.
        #   Agla: S3, main.py
        init_firebase()
    except FileNotFoundError as exc:
        # Non-fatal: the public endpoints (Rattil, the Tajweed reference) must keep
        # working before the service account key is set up. Auth/Firestore-dependent
        # endpoints will 503 until it's added -- see backend/README.md.
        logging.warning(f"Firebase not initialized, auth/session endpoints will 503: {exc}")

    # Gate 1+2 (approved, see makharij_audit): word-level phoneme recognition
    # via the Quran-Lab zipformer model, verified against 8 real Rattil clips
    # (6/8 exact, 4.1% aggregate char error). Supersedes the earlier
    # wav2vec2-forced-alignment + DTW approach -- this single model gives
    # both phoneme content and per-token timestamps directly, and its
    # checkpoint is a completed 72MB int8 ONNX file rather than a 1.2GB
    # download that never finished. Non-fatal like Firebase above.
    try:
        # FLOW-START S3 [Backend]: Server start: AI model memory mein load.
        #   Ek dafa load, phir har tilawat isi ko use karti hai.
        app.state.phoneme_analysis_service = PhonemeAnalysisService()
        # Locating a word inside a Qari's recitation uses the same recognizer,
        # so this rides on the analysis service and is unavailable without it.
        app.state.reference_words = ReferenceWordAudio(app.state.phoneme_analysis_service)
        logging.info("Phoneme analysis service loaded -- word-level analysis available")
    except Exception as exc:
        app.state.phoneme_analysis_service = None
        app.state.reference_words = None
        logging.warning(f"Phoneme analysis service not available, word-level analysis will 503: {exc}")

    # Checks the first recogniser's flags before a learner sees them. None (and
    # every flag stands, as before) if its model or onnxruntime is missing.
    app.state.second_listener = (
        second_listener.load() if app.state.phoneme_analysis_service else None)
    if app.state.second_listener:
        logging.info("Second recogniser loaded -- flags are checked before they are shown")

    # Checks a Qaida take by the letters said. It listens through the second
    # recogniser; without it, takes are compared with the Qari's by sound.
    app.state.qaida_check = qaida_letters.load(app.state.second_listener)

    # Times each sound of a Qari's clip, for the makhraj drawing to move with.
    app.state.sound_times = SoundTimes(app.state.second_listener) if app.state.second_listener else None

    # Judges one word of an ayah said on its own, for Rattil's teacher.
    app.state.one_word = one_word.load(app.state.phoneme_analysis_service, app.state.reference_words,
                                       app.state.second_listener)

    # Per-word Tajweed reference. Loaded before the phoneme model and kept
    # independent of it on purpose: this is text data, not a prediction, so it
    # must stay available on a server where the gated recogniser is missing.
    app.state.tajweed_reference = TajweedReference()
    if app.state.tajweed_reference.available:
        logging.info("Tajweed reference loaded -- per-word rule lookup available")
    else:
        logging.warning(
            "Tajweed reference table missing, /api/v1/tajweed/* will 503 "
            "(generate it with ml/tools/extract_tajweed_reference.py)")

    # Rattil AI's assistant (Google Gemini). Optional: without a key the app
    # keeps reading requests with its own rule-based parser, and only the
    # open-ended questions go unanswered.
    try:
        app.state.rattil_assistant = RattilAssistant(
            GeminiClient(config.GEMINI_API_KEY, config.GEMINI_MODEL,
                         fallback_model=config.GEMINI_FALLBACK_MODEL), FirestoreAssistantData())
        logging.info(f"Rattil assistant ready ({config.GEMINI_MODEL})")
    except AssistantUnavailable as exc:
        app.state.rattil_assistant = None
        logging.warning(f"Rattil assistant off: {exc} -- set it in backend/.env (see .env.example)")

    yield


app = FastAPI(title="MakharijPro AI Backend", lifespan=lifespan)

# The Noorani Qaida's Qari recordings (static/qaida/, added by hand). Plain files,
# no model: set here rather than in lifespan so it is there in every app instance.
app.state.qaida_audio = QaidaAudio()

app.add_middleware(RequestLog)

# The Flutter web build runs on localhost/127.0.0.1 at whatever port `flutter run`
# happens to pick, which differs from the backend's own origin (127.0.0.1:8000) --
# without this, the browser blocks every request before it reaches the server at
# all, surfacing as a generic "could not reach the server" error client-side.
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"http://(localhost|127\.0\.0\.1)(:\d+)?",
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# FLOW-START S1 [Backend]: Server start: saare endpoints (API ke darwaze) jorna.
#   Har router ek feature hai: sessions, account, rattil, assistant, tajweed, qaida, live.
#   Agla: S2, main.py (upar lifespan mein)
app.include_router(sessions.router, prefix="/api/v1")
app.include_router(account.router, prefix="/api/v1")
app.include_router(rattil.router, prefix="/api/v1")
app.include_router(assistant.router, prefix="/api/v1")
app.include_router(coach.router, prefix="/api/v1")
app.include_router(tajweed.router, prefix="/api/v1")
app.include_router(qaida.router, prefix="/api/v1")
# Live word-position streaming (WebSocket) for highlighting words as the
# user recites -- see routers/live.py for the protocol.
app.include_router(live.router, prefix="/api/v1")

# Rattil AI recitation repository, served locally -- not Firebase Cloud Storage, since that now
# requires a linked billing account even for trivial usage. See backend/README.md for the tradeoff
# and the migration path. Files under app/static/recitations/{qari_id}/{surah}{ayah}.mp3.
# Only 15 surahs are in git. The others are fetched when they are asked for, and kept
# in reference_cache/.
@app.get("/media/recitations/{qari_id}/{name}.mp3", include_in_schema=False)
def recitation(qari_id: str, name: str):
    if qari_id not in SOURCE_FOLDERS or len(name) != 6 or not name.isdecimal():
        raise HTTPException(status_code=404, detail="There is no such recitation.")
    recitations = getattr(app.state, "reference_words", None) or ReferenceWordAudio(None)
    place = qari_id, int(name[:3]), int(name[3:])
    if not recitations.fetch(*place):
        raise HTTPException(status_code=404, detail="This recitation is not on the server, and could not be fetched.")
    return FileResponse(recitations.clip_path(*place), media_type="audio/mpeg")


_static_dir = Path(__file__).resolve().parent / "static"
_static_dir.mkdir(exist_ok=True)
app.mount("/media", StaticFiles(directory=str(_static_dir)), name="media")


@app.get("/health")
async def health():
    return {
        "status": "ok",
        "model_id": PHONEME_MODEL_ID,
        "analysis_version": ANALYSIS_VERSION,
        "audio_quality_version": AUDIO_QUALITY_VERSION,
        "second_opinion": getattr(app.state, "second_listener", None) is not None,
        "qaida_letters": getattr(app.state, "qaida_check", None) is not None,
    }
