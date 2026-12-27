"""Noorani Qaida: which Qari recordings exist, and whether a take says the same.

No auth, like the Rattil router: a reference recording is nobody's personal
data, and the comparison keeps nothing -- the take is compared in memory and
dropped. The app keeps the learner's lesson progress itself.
"""
import io

import librosa
import numpy as np
from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile

from .. import letter_names, qaida_letters, voice_compare
from ..audio_quality import assess, decode_audio
from ..limits import take_allowed

router = APIRouter()

# A letter, a syllable, a word or a Muqatta'aat (the Qari takes about nine
# seconds over Kaaf Haa Yaa Ain Saad): a take longer than this is not one.
MAX_TAKE_SEC = 22.0        # the longest item takes the Qari 14
MAX_UPLOAD_BYTES = 4 * 1024 * 1024

# The Qari whose words an app from before 2026-12-22 asks for in the Tajweed
# lessons, by surah and ayah. Later ones ask for every item by its id.
WORD_QARI = "abdurrahmaan_as_sudais"

_REASON_MESSAGES = {
    "no_speech": "Nothing was heard. Say it clearly, close to the phone, then tap when done.",
    "too_quiet": "That was too quiet to compare. Hold the phone closer and try again.",
    "too_long": "That take was longer than one letter or word. Say just this one, then tap when done.",
    "more": "More than this was heard. Say just this one, then tap when done.",
    "clipped": "That take was too loud and distorted. Hold the phone a little further away.",
}


def _qaida_audio(request: Request):
    return request.app.state.qaida_audio


@router.get("/qaida/audio")
def list_qaida_audio(request: Request):
    """Which lesson items have a Qari recording, with a playable URL for each.

    Items not listed have no recording yet: the app shows that, and does not
    score them.
    """
    base_url = str(request.base_url).rstrip("/")
    available = _qaida_audio(request).available()
    # Which ayahs WORD_QARI's words can be cut from, for those older apps.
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


def _by_sound(verdict: qaida_letters.Verdict, reference: np.ndarray, take: np.ndarray) -> dict:
    if verdict.outcome == "more":
        return _not_compared("more")
    if verdict.outcome == "unsure":
        return _not_compared("unsure", f"Not sure about {qaida_letters.named(verdict.sound, 'the')}. Say it once more, clearly.")
    right = verdict.outcome == "right"
    # The app keeps an item's best share and opens lessons by it, so one that
    # is not right must stay under the pass mark however long it is.
    share = 1.0 if right else min(verdict.heard / verdict.expected, voice_compare.PASS_MARK - 0.01)
    return _compared(reference, take, share, {"heard": verdict.heard, "expected": verdict.expected, "of": "sounds"},
                     message=None if right else qaida_letters.in_words(verdict),
                     mistake=None if right else {"kind": verdict.outcome, "sound": verdict.sound,
                                                 "said": verdict.said or None})


def _compared(reference: np.ndarray, take: np.ndarray, similarity: float, letters: dict | None,
              message: str | None = None, mistake: dict | None = None) -> dict:
    return {
        "compared": True,
        "reason": None,
        "message": message,
        "similarity": round(similarity, 3),
        # FLOW-QAIDA 11 [Backend]: Pass ya fail: har awaz sahi ho to pass. Ek bhi ghalat ho to
        #   score 70% se neeche rehta hai.
        #   Agla: 12, qaida_service.dart
        "passed": similarity >= voice_compare.PASS_MARK,
        "pass_mark": voice_compare.PASS_MARK,
        "letters": letters,
        "mistake": mistake,
        # The real loudness shapes of both recordings, for drawing them side by side.
        "envelopes": {
            "reference": voice_compare.envelope(reference),
            "attempt": voice_compare.envelope(take),
        },
    }


def _not_compared(reason: str, message: str | None = None) -> dict:
    return {"compared": False, "reason": reason, "message": message or _REASON_MESSAGES[reason],
            "similarity": None, "passed": False, "pass_mark": voice_compare.PASS_MARK}


@router.get("/qaida/sounds")
def get_qaida_sound_times(request: Request, item_id: str):
    """When each sound is said in the Qari's recording of an item (see sound_times),
    for the makhraj drawing to move with. Empty where it is not known."""
    # FLOW-RATTIL Q2 [Backend]: Qaida ki recording mein har harf kis waqt bola gaya, woh nikalna,
    #   taake tasveer ka munh usi waqt chale.
    #   Agla: Q3, makhraj_head.dart
    timer, check = (getattr(request.app.state, name, None) for name in ("sound_times", "qaida_check"))
    if timer is None or check is None or not check.knows(item_id):
        return {"sounds": []}
    return {"sounds": timer(("qaida", item_id), lambda: _qaida_audio(request).samples(item_id),
                            [check.sounds(item_id)])}


# Not async: finding the letters takes a second, and on the event loop everyone
# else's live recitation waited for it.
@router.post("/qaida/compare", dependencies=[Depends(take_allowed)])
def compare_take(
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

    A lesson item is checked by the sounds said (qaida_letters): `letters` is how
    many of the item's were heard, and `mistake`, when one was not, which and
    what was heard instead. When a sound cannot be told the take is not scored
    (`compared` false, reason "unsure") rather than called wrong. For the
    Muqatta'aat the recitation recogniser, which knows them from the Quran, is
    also asked for letters that do not belong (see letter_names).

    Without the second recogniser the Muqatta'aat are checked by letter_names
    alone. Everything else, and words asked for by surah and ayah, is then
    compared with the Qari's sound: `similarity`, 0..1, is how alike the two
    are, and `letters` is null.
    """
    # FLOW-QAIDA 05 [Backend]: Server usi harf ki Qari wali recording nikalta hai.
    #   Agla: 06, qaida.py
    reference = _reference_samples(request, item_id, surah, ayah, word_index, word_count, qari_id)

    body = audio.file.read()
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

    # FLOW-QAIDA 10 [AI]: Item ki har awaz alag check hoti hai (qaida_letters.py): sahi, ghalat ya
    #   shak. Shak ho to ghalat nahi kaha jata, dobara bolne ko kaha jata hai.
    #   Muqatta'aat (jaise Alif Laam Meem) mein Quran wala AI model bhi sunta hai. Model na ho to
    #   upar wala comparison (07 se 09) chalta hai.
    #   Agla: 11, qaida.py
    names = letter_names.MUQATTAAT.get(item_id or "")
    recogniser = getattr(request.app.state, "phoneme_analysis_service", None)
    in_quran = _heard_letters(recogniser, names, take) if names and recogniser else None
    by_sound = getattr(request.app.state, "qaida_check", None)
    if item_id and by_sound is not None and by_sound.knows(item_id):
        verdict = by_sound(item_id, take)
        # Not where the item has an ain: this Qari says its name with an "ee",
        # which that check counts as a letter more.
        if verdict.outcome == "right" and in_quran and in_quran.extra and "ain" not in names:
            return _not_compared("more")
        return _by_sound(verdict, reference, take)
    if in_quran:
        return _compared(reference, take, in_quran.similarity,
                         {"heard": in_quran.heard, "expected": in_quran.expected, "of": "letters"})
    return _compared(reference, take, result.similarity, None)
