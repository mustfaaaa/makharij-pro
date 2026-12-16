"""Noorani Qaida: which Qari recordings exist, and how close a take is to one.

No auth, like the Rattil router: a reference recording is nobody's personal
data, and the comparison keeps nothing -- the take is compared in memory and
dropped. The app keeps the learner's lesson progress itself.
"""
import io

import librosa
import numpy as np
from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from fastapi.concurrency import run_in_threadpool

from .. import letter_names, voice_compare
from ..audio_quality import assess, decode_audio

router = APIRouter()

# A letter, a syllable, a word or a Muqatta'aat (the Qari takes about nine
# seconds over Kaaf Haa Yaa Ain Saad): a take longer than this is not one.
MAX_TAKE_SEC = 15.0
MAX_UPLOAD_BYTES = 4 * 1024 * 1024

# The Qari whose recitations the Tajweed lessons' words are cut from.
WORD_QARI = "abdurrahmaan_as_sudais"

_REASON_MESSAGES = {
    "no_speech": "Nothing was heard. Say it clearly, close to the phone, then tap when done.",
    "too_quiet": "That was too quiet to compare. Hold the phone closer and try again.",
    "too_long": "That take was longer than one letter or word. Say just this one, then tap when done.",
    "clipped": "That take was too loud and distorted. Hold the phone a little further away.",
}


def _qaida_audio(request: Request):
    return request.app.state.qaida_audio


@router.get("/qaida/audio")
async def list_qaida_audio(request: Request):
    """Which lesson items have a Qari recording, with a playable URL for each.

    Items not listed have no recording yet: the app shows that, and does not
    score them.
    """
    base_url = str(request.base_url).rstrip("/")
    available = _qaida_audio(request).available()
    # The Tajweed lessons use words cut from a Qari's recitation. Which ayahs
    # this server holds is listed too, so the app scores only the words it can
    # compare and never locks a lesson behind a recording that is not here.
    words = getattr(request.app.state, "reference_words", None)
    return {
        "items": {item: f"{base_url}/media/qaida/{name}" for item, name in available.items()},
        "pass_mark": voice_compare.PASS_MARK,
        "word_qari": WORD_QARI,
        "word_ayahs": words.available_ayahs(WORD_QARI) if words is not None else [],
    }


def _reference_samples(request: Request, item_id: str | None, surah: int | None, ayah: int | None,
                       word_index: int | None, word_count: int, qari_id: str) -> np.ndarray:
    if item_id:
        samples = _qaida_audio(request).samples(item_id)
        if samples is None:
            raise HTTPException(status_code=404,
                                detail=f"No Qari recording has been added for '{item_id}' yet.")
        return samples
    if surah is None or ayah is None or word_index is None:
        raise HTTPException(status_code=400,
                            detail="Send either item_id, or surah, ayah and word_index.")
    words = getattr(request.app.state, "reference_words", None)
    if words is None:
        raise HTTPException(status_code=503,
                            detail="Reference audio isn't available on this server (phoneme model not loaded).")
    if not words.has(qari_id, surah, ayah):
        raise HTTPException(status_code=404,
                            detail=f"No reference audio for {qari_id} surah {surah} ayah {ayah}.")
    if not 1 <= word_count <= 8:
        raise HTTPException(status_code=400, detail="word_count must be between 1 and 8.")
    wav = words.word_wav(qari_id, surah, ayah, word_index, word_count)
    if wav is None:
        raise HTTPException(status_code=404,
                            detail=f"Word {word_index} could not be located in surah {surah} ayah {ayah}.")
    samples, _ = librosa.load(io.BytesIO(wav), sr=voice_compare.SAMPLE_RATE, mono=True)
    return samples


# A take is brought to this peak before the recogniser hears it.
_DECODE_PEAK = 0.6


def _heard_letters(service, letters: tuple[str, ...], take: np.ndarray) -> letter_names.LetterCheck:
    tokens, _ = service.decode_samples(take * (_DECODE_PEAK / max(float(np.max(np.abs(take))), 1e-6)))
    return letter_names.check(letters, "".join(tokens))


def _not_compared(reason: str) -> dict:
    return {"compared": False, "reason": reason, "message": _REASON_MESSAGES[reason],
            "similarity": None, "passed": False, "pass_mark": voice_compare.PASS_MARK}


@router.post("/qaida/compare")
async def compare_take(
    request: Request,
    audio: UploadFile = File(...),
    item_id: str | None = Form(None),
    surah: int | None = Form(None),
    ayah: int | None = Form(None),
    word_index: int | None = Form(None),
    word_count: int = Form(1),
    qari_id: str = Form(WORD_QARI),
):
    """How similar a take sounds to the Qari's recording of the same item.

    The reference is a Qaida recording (item_id) or words of a reference
    recitation (surah, ayah, word_index -- 0-based, as /rattil/word takes it --
    and word_count for a run of words).
    The answer is a similarity, 0..1, and whether it reaches the pass mark. It
    compares sound with sound; it does not recognise which letter was said.

    The Muqatta'aat are the exception: the recitation recogniser is asked which
    letters it heard (see letter_names), and `letters` says how many of the
    item's were. Without the recogniser they are compared like the rest, and
    `letters` is null.
    """
    # FLOW-QAIDA 05 [Backend]: Server usi harf ki Qari wali recording nikalta hai.
    #   Agla: 06, qaida.py
    reference = _reference_samples(request, item_id, surah, ayah, word_index, word_count, qari_id)

    body = await audio.read()
    if len(body) > MAX_UPLOAD_BYTES:
        return _not_compared("too_long")
    try:
        take = decode_audio(body)
    except Exception:
        raise HTTPException(status_code=400, detail="That recording could not be read.")

    if take.size > MAX_TAKE_SEC * voice_compare.SAMPLE_RATE:
        return _not_compared("too_long")
    # FLOW-QAIDA 06 [Backend]: Check: awaz aayi bhi ya nahi, aur kati hui to nahi?
    #   Agla: 07, voice_compare.py
    quality = assess(take)
    if "no_audible_speech" in quality.reasons or "empty_audio" in quality.reasons:
        return _not_compared("no_speech")
    if "severe_clipping" in quality.reasons:
        return _not_compared("clipped")

    try:
        result = voice_compare.compare(reference, take)
    except voice_compare.NoSpeechError as error:
        if str(error) == "reference":
            raise HTTPException(status_code=500, detail="The Qari's recording for this item is silent.")
        return _not_compared("too_quiet" if "very_quiet" in quality.reasons else "no_speech")

    similarity, letters = result.similarity, None
    # FLOW-QAIDA 10 [AI]: Sirf Muqatta'aat (jaise Alif Laam Meem) ke liye AI model se huroof gine
    #   jate hain.
    #   Baqi items mein AI model nahi, sirf upar wala comparison chalta hai.
    #   Agla: 11, qaida.py
    names = letter_names.MUQATTAAT.get(item_id or "")
    recogniser = getattr(request.app.state, "phoneme_analysis_service", None)
    if names and recogniser is not None:
        check = await run_in_threadpool(_heard_letters, recogniser, names, take)
        similarity, letters = check.similarity, {"heard": check.heard, "expected": check.expected}

    return {
        "compared": True,
        "reason": None,
        "message": None,
        "similarity": round(similarity, 3),
        # FLOW-QAIDA 11 [Backend]: Pass ya fail: 70% ya zyada match ho to pass.
        #   Agla: 12, qaida_service.dart
        "passed": similarity >= voice_compare.PASS_MARK,
        "pass_mark": voice_compare.PASS_MARK,
        "letters": letters,
        # The real loudness shapes of both recordings, for drawing them side by side.
        "envelopes": {
            "reference": voice_compare.envelope(reference),
            "attempt": voice_compare.envelope(take),
        },
    }
