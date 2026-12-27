import logging
from datetime import timedelta, timezone

import numpy as np

from fastapi import APIRouter, Depends, File, Form, Header, HTTPException, Request, UploadFile
from starlette.concurrency import run_in_threadpool

from .. import firestore_service
from ..auth import get_current_uid
from ..limits import recording_allowed
from ..analysis_metadata import ANALYSIS_VERSION, PHONEME_MODEL_ID
from .. import verdict_policy
from .. import audio_quality
from ..audio_quality import UnusableAudioError
from .. import one_word, second_opinion
from ..phoneme_analysis_service import WordPhonemeResult

router = APIRouter()
logger = logging.getLogger(__name__)

# How many words past the point the reciter stopped are still returned, so the
# results screen can show where they got to in context without shipping every
# remaining word of a 286-ayah surah.
UNRECITED_TAIL_WORDS = 120

# How many sessions the app's history lists.
MOST_LISTED = 300

NOTHING_HEARD = ("We could not hear this passage in the recording. Check that the page shows what you are "
                 "reciting, hold the phone closer, and try again.")
NOT_IN_HISTORY = "That recitation is no longer in your history."
COULD_NOT_CHECK = "This recording could not be checked. Please try again."


def reciters_timezone(x_utc_offset_minutes: int = Header(0)) -> timezone:
    """The reciter's own clock, which the app sends: their day begins at their midnight."""
    return timezone(timedelta(minutes=x_utc_offset_minutes if abs(x_utc_offset_minutes) <= 14 * 60 else 0))


def _analyze(service, audio_bytes, surah_number, from_ayah, to_ayah):
    """Run in a worker thread, so analysing a long recitation does not hold up
    the progress screen, the practice plan or Rattil. One recitation is
    analysed at a time; the recognizer itself enforces that now, because the
    live socket calls it from its own thread too."""
    return service.analyze_range(audio_bytes, surah_number, from_ayah, to_ayah)


# A recording up to this long is decoded again whole for the second pass. In a
# longer one only the ayat with a flag are: the rest have nothing to confirm.
SECOND_PASS_WHOLE_SEC = 60.0


def second_pass(service, samples, results, span) -> dict:
    """Have an unclear recording's flags confirmed by its enhanced copy (see
    verdict_policy.apply_second_pass_consensus). Returns the enhancement record."""
    def analyze(clip, *span):
        if clip.dtype == np.int16:
            clip = clip.astype(np.float32) / 32768.0
        return service.analyze_span(audio_quality.wav_bytes(audio_quality.enhance(clip)), *span)

    rate = audio_quality.SAMPLE_RATE
    if len(samples) <= SECOND_PASS_WHOLE_SEC * rate:
        comparison = analyze(samples, *span)
    else:
        comparison = []
        for words, start, end in second_opinion.passages(results, samples):
            if any(w.recited and not w.correct for w in words):
                surah, ayah = words[0].surah_number, words[0].ayah_number
                heard = {w.word_index for w in words}
                comparison += [r for r in analyze(samples[int(start * rate):int(end * rate)], surah, ayah, surah, ayah)
                               if r.word_index in heard]
    verdict_policy.apply_second_pass_consensus(results, comparison)
    return audio_quality.enhancement_metadata()


def _analyze_with_quality(service, audio_bytes, surah_number, from_ayah,
                          end_surah, to_ayah, listener=None):
    """Quality-gated analysis, with consensus only where audio needs it, and
    [listener]'s say on every flag before the learner sees it."""
    # FLOW-RECITE B3 [Backend]: Awaz ki quality: shor, bohat halki ya kati hui to nahi? Is ke baad
    #   flow 14 se aage wahi hai.
    #   Kharab awaz ho to dobara record karne ka message (422). Darmiyani ho to do dafa suna jata
    #   hai.
    samples, quality = audio_quality.assess_audio(audio_bytes)
    if not quality.usable:
        raise UnusableAudioError(audio_quality.retry_message(quality))

    results = service.analyze_span(
        audio_bytes, surah_number, from_ayah, end_surah, to_ayah)
    enhancement = {"used": False}
    if quality.needs_second_pass:
        enhancement = second_pass(service, samples, results, (surah_number, from_ayah, end_surah, to_ayah))
    second_opinion.review(listener, samples, results)
    return results, quality.to_dict(), enhancement


def _judge_one_word(judge, audio_bytes, surah, ayah, index):
    """The same as _analyze_with_quality for a take of one flagged word. A take
    that could not be told counts as one that never reached the word: it neither
    clears the flag nor confirms it."""
    samples, quality = audio_quality.assess_audio(audio_bytes)
    if not quality.usable:
        raise UnusableAudioError(audio_quality.retry_message(quality))
    judged = judge(surah, ayah, index, samples, again=True)     # flagged once already
    right = judged.outcome == one_word.RIGHT
    result = WordPhonemeResult(
        ayah_number=ayah, word_index=index, display_word=judge.word(surah, ayah, index), predicted_phonemes="",
        expected_phonemes="", start_sec=0.0, end_sec=0.0, correct=right,
        recited=right or judged.outcome == one_word.NOT_YET, edit_distance=0, confidence=0.0,
        error_type=None if right else judged.rule, explanation=judged.explanation or None, surah_number=surah)
    return [result], quality.to_dict(), {"used": False}


def record_session(uid: str, results, *, surah_number: int, from_ayah: int, qari_id: str,
                   audio_quality: dict | None = None,
                   enhancement: dict | None = None, recitation_id: str | None = None) -> dict:
    """Store an analysed recitation and build what the app is sent back.

    One shape whichever way the analysis ran -- on an uploaded recording, or on
    the live socket's own stream when recording stops -- so the app reads both
    the same and the history cannot tell them apart. Blocking (Firestore): run
    it off the event loop. A recording with nothing of the passage in it (noise, or
    another surah) is no session: it raises instead, and nothing is stored.
    """
    if not any(r.recited for r in results):
        raise UnusableAudioError(NOTHING_HEARD)
    # FLOW-RECITE 17 [Backend]: Score ka hisab: sahi lafz / jin lafzon ka faisla hua.
    #   Agla: 18, firestore_service.py
    summary = firestore_service.summarize_word_results(results)
    # The passage analysed ends with the last word listed: the end of the
    # surah the recording stopped in, or of the range asked for.
    final = results[-1] if results else None
    end_surah = (final.surah_number or surah_number) if final else surah_number
    to_ayah = final.ayah_number if final else from_ayah
    session_id = firestore_service.save_session(
        uid=uid,
        model_id=PHONEME_MODEL_ID,
        surah_number=surah_number,
        from_ayah=from_ayah,
        to_ayah=to_ayah,
        end_surah=end_surah,
        summary=summary,
        analysis_version=ANALYSIS_VERSION,
        audio_quality=audio_quality,
        enhancement=enhancement,
        recitation_id=recitation_id,
    )

    recited = [r for r in results if r.recited]
    last = recited[-1] if recited else None

    # Every word of the range comes back with a verdict, which is fine for a
    # short surah and absurd for Al-Baqarah -- 6,000 mostly-"not recited" word
    # objects the client already has the text for locally. Send what was
    # recited plus a short tail (so the UI can show where the reciter stopped
    # in context) and let `total_words` carry the rest of the story.
    cutoff = len(results)
    if last is not None:
        last_index = results.index(last)
        cutoff = min(len(results), last_index + 1 + UNRECITED_TAIL_WORDS)
    elif len(results) > UNRECITED_TAIL_WORDS:
        cutoff = UNRECITED_TAIL_WORDS
    trimmed = results[:cutoff]

    return {
        "session_id": session_id,
        "surah_number": surah_number,
        "from_ayah": from_ayah,
        # Where the passage analysed ends: `to_ayah` is an ayah of `end_surah`,
        # which is `surah_number` unless the recitation ran on into later ones.
        "end_surah": end_surah,
        "to_ayah": to_ayah,
        # How far the recording actually got -- what the UI needs to stop
        # rendering "you recited this" past the point the user stopped.
        "reached_surah": (last.surah_number or surah_number) if last else None,
        "reached_ayah": last.ayah_number if last else None,
        "reached_word_index": last.word_index if last else None,
        "total_words": summary["totalWords"],
        "words_recited": summary["wordsRecited"],
        "words_judged": summary["wordsJudged"],
        "words_needs_review": summary["wordsNeedsReview"],
        "words_correct": summary["wordsCorrect"],
        # Proportion of correctly recited words to words actually recited (BR-3),
        # measured per word rather than per whole-clip rule verdict.
        # With no word judged (`words_judged` 0) there is none, and this says nothing.
        "accuracy_score": summary["accuracyScore"] or 0.0,
        "mistake_counts": summary["mistakeCounts"],
        "qari_id": qari_id,
        "analysis_version": ANALYSIS_VERSION,
        "model_id": PHONEME_MODEL_ID,
        "audio_quality": audio_quality,
        "enhancement": enhancement,
        "words": [
            {
                "surah_number": r.surah_number or surah_number,
                "ayah_number": r.ayah_number,
                "word_index": r.word_index,
                "word": r.display_word,
                "start_sec": r.start_sec,
                "end_sec": r.end_sec,
                "distance": float(r.edit_distance),
                "confidence": r.confidence,
                "recited": r.recited,
                "flagged": r.recited and not r.correct,
                "review_status": verdict_policy.status_of(r),
                "counts_toward_score": verdict_policy.counts_toward_score(r),
                "evidence_count": getattr(r, "evidence_count", 0),
                "duration_evidence": getattr(r, "duration_evidence", None),
                "error_type": r.error_type,
                "explanation": r.explanation,
            }
            for r in trimmed
        ],
    }


@router.post("/sessions/analyze_word_level", dependencies=[Depends(recording_allowed)])
async def analyze_word_level(
    request: Request,
    audio: UploadFile = File(...),
    surah_number: int = Form(...),
    from_ayah: int = Form(1),
    to_ayah: int | None = Form(None),
    end_surah: int | None = Form(None),
    ayah_number: int | None = Form(None),
    qari_id: str = Form("abdurrahmaan_as_sudais"),
    recitation_id: str | None = Form(None),
    uid: str = Depends(get_current_uid),
):
    """Gate 1+2 (approved -- see makharij_audit): real per-word phoneme
    recognition + timing via the Quran-Lab streaming zipformer model,
    compared directly against that model's own documented expected phoneme
    sequence -- not a fabricated preview. qari_id is accepted for API
    compatibility/analytics but not used for comparison, since the phoneme
    model compares against the ayah's canonical phoneme sequence rather than
    a specific reciter's audio.

    Analysis covers an ayah *range* -- the whole surah unless from_ayah/to_ayah
    narrow it. A user recites continuously and stops where they stop, so
    scoring a single ayah made every word past it look like an error. Words
    the recording never reached come back with `recited: false` and no error;
    `reached_ayah`/`reached_word_index` say exactly how far the user got.

    `ayah_number` is the older single-ayah form of this call and still works:
    it pins the range to that one ayah.

    `end_surah` lets the recitation run on past the surah it began in: the
    range is then from_ayah of surah_number to to_ayah of end_surah (to the
    end of end_surah without to_ayah), each surah analysed from its own ayah 1
    with its Basmala optional, and every word says which surah it is in. Left
    out, the range stays inside surah_number, exactly as before. A recording
    too long for one alignment is aligned in windows (see
    PhonemeAnalysisService.analyze_span), so it has no length ceiling.

    `recitation_id` is the app's own id for this recording: sent again, it is
    judged again but stored once (see firestore_service.save_session).

    Covers all 6236 ayat -- see ordered_quran_phonemes.json.
    """
    service = request.app.state.phoneme_analysis_service
    if service is None:
        raise HTTPException(
            status_code=503,
            detail="Word-level analysis isn't available yet on this server (phoneme model not loaded).",
        )

    audio_bytes = await audio.read()
    if not audio_bytes:
        raise HTTPException(status_code=400, detail="Empty audio file")

    if ayah_number is not None:
        from_ayah = to_ayah = ayah_number
        end_surah = None

    try:
        # FLOW-RECITE B2 [Backend]: Server upload ki hui recording leta hai aur alag thread mein
        #   check karta hai.
        #   Agla: B3, sessions.py
        results, quality, enhancement = await run_in_threadpool(
            _analyze_with_quality, service, audio_bytes, surah_number, from_ayah, end_surah, to_ayah,
            getattr(request.app.state, "second_listener", None))
    except UnusableAudioError as exc:
        raise HTTPException(status_code=422, detail=str(exc))
    except ValueError as exc:
        # No phoneme reference for this surah/range -- helpful, not a bare 404.
        raise HTTPException(status_code=404, detail=str(exc))
    except Exception as exc:
        logger.exception("Word-level phoneme analysis failed")
        raise HTTPException(status_code=422, detail=COULD_NOT_CHECK) from exc

    try:
        return await run_in_threadpool(
            record_session, uid, results, surah_number=surah_number, from_ayah=from_ayah,
            qari_id=qari_id, audio_quality=quality, enhancement=enhancement, recitation_id=recitation_id)
    except UnusableAudioError as exc:
        raise HTTPException(status_code=422, detail=str(exc))


@router.post("/sessions/{session_id}/word-feedback")
def word_feedback(
    session_id: str,
    ayah_number: int = Form(...),
    word_index: int = Form(...),
    agreed: bool = Form(False),
    surah_number: int | None = Form(None),
    uid: str = Depends(get_current_uid),
):
    """The reciter's own verdict on a word the app flagged.

    `surah_number` says which surah the word is in, for a recitation that ran
    on past the one it began in; left out, it is the session's own surah.

    `agreed=false` means "I said this correctly" -- the app was wrong here.
    Given the measured false-alarm rate, offering this is honesty rather than a
    courtesy, and what it collects is per-word judgement on real learner
    recitation, which no published dataset holds.
    """
    try:
        return firestore_service.record_word_feedback(
            uid, session_id, ayah_number, word_index, agreed, surah_number=surah_number
        )
    except KeyError:
        raise HTTPException(status_code=404, detail=NOT_IN_HISTORY)


@router.post("/sessions/{session_id}/reattempt", dependencies=[Depends(recording_allowed)])
async def reattempt(
    request: Request,
    session_id: str,
    audio: UploadFile = File(...),
    surah_number: int = Form(...),
    from_ayah: int = Form(1),
    to_ayah: int | None = Form(None),
    end_surah: int | None = Form(None),
    ayah_number: int | None = Form(None),
    word_index: int | None = Form(None),
    uid: str = Depends(get_current_uid),
):
    """FR-8/BR-5: recite a flagged passage again, and fix only what was wrong.

    The reciter re-records either the whole passage or, with `ayah_number`
    (optionally plus `word_index`), the one place they want another go at. Only
    words this session already flagged can change; a word it called correct
    keeps that verdict even if the new take scores it worse, so trying again can
    never cost you a word you had already got right.

    The session's own statistics -- mistakes, per-rule counts, accuracy -- are
    recomputed. Its per-word phoneme record is not: that is what the correction
    loop turns into training labels, and a first attempt that was wrongly
    flagged is the case most worth keeping.
    """
    service = request.app.state.phoneme_analysis_service
    if service is None:
        raise HTTPException(
            status_code=503,
            detail="Word-level analysis isn't available yet on this server "
                   "(phoneme model not loaded).",
        )

    audio_bytes = await audio.read()
    if not audio_bytes:
        raise HTTPException(status_code=400, detail="Empty audio file")

    scope = None
    if ayah_number is not None:
        from_ayah = to_ayah = ayah_number
        end_surah = None
        scope = (ayah_number, word_index)
    elif word_index is not None:
        raise HTTPException(
            status_code=400,
            detail="word_index needs an ayah_number to identify the word.",
        )

    # One word on its own is too little for the recitation check, which mostly did
    # not find it in its ayah (see one_word.py).
    judge = getattr(request.app.state, "one_word", None) if word_index is not None else None
    try:
        if judge is not None:
            results, quality, enhancement = await run_in_threadpool(
                _judge_one_word, judge, audio_bytes, surah_number, ayah_number, word_index)
        else:
            results, quality, enhancement = await run_in_threadpool(
                _analyze_with_quality, service, audio_bytes, surah_number, from_ayah,
                end_surah or surah_number, to_ayah, getattr(request.app.state, "second_listener", None))
    except UnusableAudioError as exc:
        raise HTTPException(status_code=422, detail=str(exc))
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc))
    except Exception as exc:
        logger.exception("Re-attempt analysis failed")
        raise HTTPException(status_code=422, detail=COULD_NOT_CHECK) from exc

    if scope is None and not any(r.recited for r in results):
        raise HTTPException(status_code=422, detail=NOTHING_HEARD)
    try:
        return await run_in_threadpool(
            firestore_service.apply_reattempt, uid, session_id, results, scope, surah_number,
            quality, enhancement)
    except KeyError:
        raise HTTPException(status_code=404, detail=NOT_IN_HISTORY)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))


# These read Firestore through its synchronous client. Declared `async`, that
# read blocked the event loop, so the four calls the home screen makes at once
# were served one after another. Declared `def`, FastAPI runs them in its worker
# threads and they overlap.
@router.get("/progress")
def get_progress(uid: str = Depends(get_current_uid), tz: timezone = Depends(reciters_timezone)):
    """FR-13: day streak, average score, chart-ready daily history, activity heatmap, and
    per-rule mastery for the progress dashboard."""
    sessions = firestore_service.fetch_sessions(uid)
    stats = firestore_service.compute_progress_stats(uid, sessions, tz)
    stats["activity_heatmap"] = firestore_service.compute_activity_heatmap(uid, sessions=sessions, tz=tz)
    stats["rule_mastery"] = firestore_service.compute_rule_mastery(uid, sessions=sessions)
    return stats


@router.get("/achievements")
def get_achievements(uid: str = Depends(get_current_uid), tz: timezone = Depends(reciters_timezone)):
    """Real, session-history-derived badge unlock state -- see firestore_service.py
    for exactly what each badge is computed from."""
    return {"achievements": firestore_service.compute_achievements(uid, tz=tz)}


@router.get("/notifications")
def get_notifications(uid: str = Depends(get_current_uid), tz: timezone = Depends(reciters_timezone)):
    """A real, derived status feed (streak, achievements, top practice-plan focus) --
    not a stored/triggered notification system. See firestore_service.py's docstring."""
    return {"notifications": firestore_service.compute_notifications(uid, tz=tz)}


@router.get("/practice-plan")
def get_practice_plan(uid: str = Depends(get_current_uid)):
    """FR-14/Algorithm 6.5: recommends which rules to practice based on recurring weak areas."""
    return firestore_service.generate_practice_plan(uid)


@router.get("/sessions")
def list_sessions(uid: str = Depends(get_current_uid)):
    """Session history for the progress dashboard (FR-13/UC-5), newest first."""
    return {"sessions": [firestore_service.for_the_app(s) for s in firestore_service.fetch_sessions(uid)[:MOST_LISTED]]}


@router.get("/sessions/{session_id}")
def get_session(session_id: str, uid: str = Depends(get_current_uid)):
    """One session of the history."""
    try:
        return firestore_service.for_the_app(firestore_service.fetch_session(uid, session_id))
    except KeyError:
        raise HTTPException(status_code=404, detail=NOT_IN_HISTORY)
