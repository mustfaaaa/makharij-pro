"""Rattil's teacher and examiner.

Both answer from the project's own models; nothing here is sent to Gemini. A take
is judged in memory and dropped. The one thing kept is that a word was put right
with the teacher, so that it is not asked for again.
"""
import random

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile
from fastapi.concurrency import run_in_threadpool

from .. import examiner, firestore_service, one_word, teacher
from ..audio_quality import SAMPLE_RATE, assess, decode_audio
from ..auth import get_current_uid
from ..letter_evidence import CONSONANTS
from ..limits import recording_allowed
from ..quran_metadata import SURAH_NAMES

router = APIRouter()

MAX_UPLOAD_BYTES = 4 * 1024 * 1024
MAX_WORD_SEC = 12.0

_NOT_HEARD = {
    "no_speech": "Nothing was heard. Say it clearly, close to the phone, then tap when done.",
    "clipped": "That was too loud and distorted. Hold the phone a little further away.",
    "too_long": "That was longer than what was asked for. Say just that, then tap when done.",
}


def _service(request: Request):
    service = getattr(request.app.state, "phoneme_analysis_service", None)
    if service is None:
        raise HTTPException(status_code=503, detail="Recitation can't be checked on this server right now.")
    return service


async def _take(audio: UploadFile, longest: float):
    """(samples, None), or (None, why it can't be judged)."""
    body = await audio.read()
    if len(body) > MAX_UPLOAD_BYTES:
        return None, "too_long"
    try:
        samples = await run_in_threadpool(decode_audio, body)
    except Exception:
        raise HTTPException(status_code=400, detail="That recording could not be read.")
    if samples.size > longest * SAMPLE_RATE:
        return None, "too_long"
    reasons = assess(samples).reasons
    if "no_audible_speech" in reasons or "empty_audio" in reasons:
        return None, "no_speech"
    return (None, "clipped") if "severe_clipping" in reasons else (samples, None)


@router.get("/rattil/teacher/lesson")
def get_lesson(request: Request, letter: str = "", uid: str = Depends(get_current_uid)):
    """The words to practise now, from the learner's own recitations (see teacher.lesson).

    `letter` is the consonant a word is practised for, and `said` what was heard
    for it; either can be empty. `times` is how often the word was flagged. With a
    `letter`, one word that has it (kind "letter")."""
    service, sessions = _service(request), firestore_service.fetch_sessions(uid, limit=teacher.HISTORY)
    put_right = firestore_service.words_put_right(uid)
    if not letter:
        return teacher.lesson(service, sessions, put_right, random.Random())
    if letter not in CONSONANTS:
        raise HTTPException(status_code=404, detail="That is not one of the letters.")
    word = teacher.word_with(service, letter, sessions, put_right, random.Random())
    return {"kind": "letter", "left": 0, "rule": None, "rule_count": 0, "words": [word] if word else []}


@router.post("/rattil/teacher/word", dependencies=[Depends(recording_allowed)])
async def check_word(request: Request, audio: UploadFile = File(...), surah: int = Form(...), ayah: int = Form(...),
                     word_index: int = Form(...), again: bool = Form(False), uid: str = Depends(get_current_uid)):
    """One word said to the teacher. `outcome` is right, not_yet, unsure, another (a
    different word was said) or not_heard. Only not_yet says that something was
    wrong. An unsure with a `rule` is a hint about how long a sound is held: send the
    next take of that word with `again`. word_index counts the words the app shows."""
    service = _service(request)
    judge = getattr(request.app.state, "one_word", None)
    if judge is None:
        raise HTTPException(status_code=503, detail="Words can't be checked on this server right now.")
    if not 1 <= ayah <= service.ayah_count(surah):
        raise HTTPException(status_code=404, detail=f"There is no ayah {surah}:{ayah}.")
    samples, reason = await _take(audio, MAX_WORD_SEC)
    if samples is None:
        return {"outcome": "not_heard", "message": _NOT_HEARD[reason], "rule": None, "sound": "", "said": ""}
    try:
        judged = await run_in_threadpool(judge, surah, ayah, word_index, samples, again)
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc))
    if judged.outcome == one_word.RIGHT:
        await run_in_threadpool(firestore_service.put_word_right, uid, teacher.key(surah, ayah, word_index))
    return {"outcome": judged.outcome, "message": judged.explanation, "rule": judged.rule,
            "sound": judged.sound, "said": judged.said}


def _part(part: examiner.Part) -> dict:
    return {"ayah": part.ayah, "first": part.first, "words": list(part.words)}


@router.get("/rattil/examiner/question")
def get_question(request: Request, surah: int, asked: str = "", uid: str = Depends(get_current_uid)):
    """Words for the Qari to recite (`cue`) and those the learner goes on with (`rest`).

    `asked` holds the ayat already gone on with, separated by commas; `question` is
    null when none is left. `first` counts an ayah's words without the Basmala, as
    /rattil/word does by default."""
    service = _service(request)
    if surah not in SURAH_NAMES:
        raise HTTPException(status_code=404, detail=f"There is no surah {surah}.")
    done = {int(a) for a in asked.split(",") if a.strip().isdigit()}
    every = examiner.questions(service, surah)
    question = examiner.ask(service, surah, done, random.Random())
    return {
        "surah": surah,
        "total": len({q.rest.ayah for q in every}),
        "question": None if question is None else {"cue": _part(question.cue), "rest": _part(question.rest)},
    }


@router.post("/rattil/examiner/answer", dependencies=[Depends(recording_allowed)])
async def check_answer(request: Request, audio: UploadFile = File(...), surah: int = Form(...), ayah: int = Form(...),
                       first: int = Form(...), count: int = Form(...), uid: str = Depends(get_current_uid)):
    """Which of the words from `first` on were said: said, missed or unclear for each.
    How well they were said is not judged. Nothing is stored."""
    service, listener = _service(request), getattr(request.app.state, "second_listener", None)
    if listener is None:
        raise HTTPException(status_code=503, detail="Memorisation can't be checked on this server right now.")
    words = examiner.ayah_words(service, surah, ayah)[first:first + count] if first >= 0 and count > 0 else []
    if not words or len(words) != count:
        raise HTTPException(status_code=404, detail=f"There are no such words in {surah}:{ayah}.")
    samples, reason = await _take(audio, examiner.MAX_TAKE_SEC)
    if samples is None:
        return {"heard": False, "message": _NOT_HEARD[reason], "words": []}
    outcomes = await run_in_threadpool(examiner.heard, listener, [p for _, p in words], samples)
    return {"heard": True, "message": "",
            "words": [{"word": w, "outcome": o} for (w, _), o in zip(words, outcomes)]}
