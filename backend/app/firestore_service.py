"""Firestore persistence for recitation sessions, and the progress/practice-plan
statistics derived from them.

Everything here is keyed on the *word-level* analysis (see
phoneme_analysis_service.py), because that is what the app actually measures:
which word was mispronounced, and which Tajweed rule it broke.

It used to store the whole-clip rule classifier's output instead -- three
QDAT-derived labels for the entire recording. That had two consequences worth
recording, since both were visible to users:

  - the stored accuracy was the fraction of 3 rule verdicts that passed, so it
    could only ever be 0%, 33%, 67% or 100%. The results screen showed the real
    per-word score, so a session displayed as 94% appeared in history as 67%;
  - the practice plan recommended rules from a model measured at 74.8% accuracy
    on its weakest task, while the real per-word mistakes -- correctly typed as
    madd / ghunnah / shaddah / makhraj -- were computed, shown once, and thrown
    away.

Sessions written under the old schema have no `mistakeCounts` and are skipped by
the rule-based statistics rather than being reinterpreted as something they
aren't; they still count towards streaks and session totals.
"""
import re
import threading
import time
from collections import Counter
from datetime import date, datetime, timedelta, timezone, tzinfo

from .firebase_admin_setup import get_firestore_client
from . import verdict_policy
from .tajweed_reference import is_sign

# Error type ids as produced by tajweed_diff.py, with the labels users see.
RULE_LABELS = {
    "madd": "Madd (elongation)",
    "ghunnah": "Ghunnah (nasalization)",
    "ikhfa": "Ikhfa (hidden noon or meem)",
    "idgham": "Idgham (merging into the next word)",
    "harakat": "Harakat (zabar, zer, pesh)",
    "shaddah": "Shaddah (doubling)",
    "makhraj": "Makhraj (articulation point)",
    "skipped": "Skipped words",
}
RULES = tuple(RULE_LABELS)

MIN_HISTORY_FOR_PERSONALIZED_PLAN = 3  # Algorithm 6.5's MIN_HISTORY

# Every derived statistic reads the session history, which is a full Firestore
# read of one user's sessions. That history only changes when this server saves
# a session, records word feedback, or applies a re-attempt, so it is cached per
# user and dropped on exactly those writes. The TTL is the backstop for a change
# made outside this process (a second instance, or the Firebase console): stale
# numbers can last a few seconds, never longer.
_HISTORY_TTL_SECONDS = 30
_history_cache: dict[str, tuple[float, list[dict]]] = {}
# How many times each history was dropped: a read that began before a write must
# not be cached after it, or the new recitation is missing until the TTL runs out.
_history_drops: Counter = Counter()
_history_lock = threading.Lock()

# How far back the statistics that only describe recent practice will read.
# Progress deliberately has no limit: it reports the total number of sessions
# and the day streak, and both are wrong if older sessions are left out.
RULE_MASTERY_HISTORY = 100
PRACTICE_PLAN_HISTORY = 200

# What the statistics and the app's list read of a session. The rest is every word's
# phonemes and what was changed when: up to 100 KB a session, which made reading a
# long history take longer than the app waits for it.
_LISTED_FIELDS = (
    "createdAt", "surahNumber", "fromAyah", "toAyah", "endSurah", "reachedSurah", "reachedAyah",
    "accuracyScore", "totalWords", "wordsRecited", "wordsJudged", "wordsNeedsReview", "wordsCorrect",
    "mistakes", "mistakeCounts", "reviewCounts",
)

# How many rules the app's library explains (frontend/lib/data/tajweed_rules.dart).
RULES_TO_READ = 6

# How many per-word verdicts a session keeps for the label store (below).
# A Firestore document is capped at ~1 MiB; at roughly 150 bytes a verdict this
# leaves a wide margin, while still covering every ordinary practice session
# and all of Juz 30 in full. Only a near-complete recitation of a long surah
# ever exceeds it, and there the flagged words -- the ones a reciter can
# dispute -- are always kept (see word_verdicts_for_storage).
MAX_STORED_WORD_VERDICTS = 400


def _surah_field(result) -> dict:
    """{"surahNumber": n} for a word that knows its surah -- every word the
    analyser produces -- and nothing for one that does not, so a stored word
    never carries a null where older ones carry no field at all."""
    surah = getattr(result, "surah_number", None)
    return {"surahNumber": surah} if surah else {}


def _words(results) -> list:
    """The results that are words. A pause sign or a ۞ has a place in the ayah's
    text, and so a result, but nobody recites it: counted, it made every score
    better than it was."""
    return [r for r in results if not is_sign(r.display_word)]


def word_verdicts_for_storage(results) -> list[dict]:
    """The per-word record a later "I said it right" needs to become a label.

    The feedback endpoint stores only *coordinates* and the reciter's verdict:
    "word 3 of ayah 2, the reciter disagreed". On its own that is unusable. To
    tell a systematic false alarm (many reciters dispute the same word, so the
    model is over-flagging there) from one learner who simply doesn't know the
    rule, the label has to sit next to what the model actually claimed and how
    far off it thought the recitation was. That context is computed once, sent
    to the screen, and -- until now -- thrown away. This keeps it.

    Only *recited* words are stored: a word the reciter never reached carries
    no judgement to capture, and dropping them is what keeps the list bounded
    by what was actually said rather than by surah length.

    When even the recited words exceed [MAX_STORED_WORD_VERDICTS], every flagged
    word is kept -- those are the ones a reciter can press "I said it right" on,
    so losing one would drop a label we can never recover -- and the remaining
    budget is filled with correct words in reading order.
    """
    recited = [r for r in _words(results) if r.recited]
    if len(recited) > MAX_STORED_WORD_VERDICTS:
        flagged_idx = [i for i, r in enumerate(recited) if not r.correct]
        budget = max(MAX_STORED_WORD_VERDICTS - len(flagged_idx), 0)
        correct_idx = [i for i, r in enumerate(recited) if r.correct][:budget]
        keep = sorted(set(flagged_idx) | set(correct_idx))
        recited = [recited[i] for i in keep]

    return [
        {
            **_surah_field(r),
            "ayahNumber": r.ayah_number,
            "wordIndex": r.word_index,
            "word": r.display_word,
            # The features that separate a real mistake from recogniser noise:
            # what the model heard, what it expected, and how far apart it
            # judged them to be.
            "predicted": r.predicted_phonemes,
            "expected": r.expected_phonemes,
            "distance": r.edit_distance,
            "confidence": r.confidence,
            # The model's own claim about this word -- the "claimed" half of a
            # (claimed, reciter-says) label. errorType is None exactly when the
            # model called the word correct.
            "correct": r.correct,
            "errorType": r.error_type,
            "reviewStatus": verdict_policy.status_of(r),
            "countsTowardScore": verdict_policy.counts_toward_score(r),
            "evidenceCount": getattr(r, "evidence_count", 0),
            **({"durationEvidence": r.duration_evidence}
               if getattr(r, "duration_evidence", None) else {}),
        }
        for r in recited
    ]


def summarize_word_results(results) -> dict:
    """Reduce a list of WordPhonemeResult into what a session stores.

    `results` covers the requested ayah range; words the reciter never reached
    are excluded from scoring entirely -- they are not mistakes.
    """
    results = _words(results)
    recited = [r for r in results if r.recited]
    correct = [r for r in recited if verdict_policy.status_of(r) == verdict_policy.CORRECT]
    confirmed = [r for r in recited if verdict_policy.status_of(r) == verdict_policy.CONFIRMED_ERROR]
    review = [r for r in recited if verdict_policy.status_of(r) == verdict_policy.NEEDS_REVIEW]
    judged = correct + confirmed
    mistakes = [
        {
            **_surah_field(r),
            "ayahNumber": r.ayah_number,
            "wordIndex": r.word_index,
            "word": r.display_word,
            "errorType": r.error_type or "makhraj",
            "explanation": r.explanation or "",
            "reviewStatus": verdict_policy.status_of(r),
        }
        for r in recited
        if not r.correct
    ]
    counts = Counter(r.error_type or "makhraj" for r in confirmed)
    review_counts = Counter(r.error_type or "makhraj" for r in review)

    return {
        # Uncertain findings are neither silently passed nor used to punish a
        # learner.  They remain visible in `mistakes` as words to review.
        # None when no word could be judged either way: that is no score, not 0%.
        "accuracyScore": round(len(correct) / len(judged), 4) if judged else None,
        "totalWords": len(results),
        "wordsRecited": len(recited),
        "wordsJudged": len(judged),
        "wordsNeedsReview": len(review),
        "wordsCorrect": len(correct),
        "reachedAyah": recited[-1].ayah_number if recited else None,
        # Which surah that ayah is in: a recitation can run on past the one it
        # began in. Absent from sessions stored before that could happen, where
        # it is the session's own surahNumber.
        "reachedSurah": (getattr(recited[-1], "surah_number", None) or None) if recited else None,
        "mistakes": mistakes,
        # Per-rule tallies, so the practice plan and mastery chart never have to
        # re-read the (much larger) mistake list.
        "mistakeCounts": {rule: counts.get(rule, 0) for rule in RULES},
        "reviewCounts": {rule: review_counts.get(rule, 0) for rule in RULES},
        # The per-word verdict record the feedback loop turns into labels. Kept
        # separate from `mistakes` on purpose: `mistakes` drives the stats and
        # the practice plan and holds only flagged words, while this holds the
        # correct words too (a dispute can land on either) and the phoneme
        # features neither the stats nor the UI need.
        "words": word_verdicts_for_storage(results),
    }


# What the app may name a recording. Anything else is ignored, not refused: it
# becomes part of a Firestore path, and the recitation matters more than its id.
_RECITATION_ID = re.compile(r"[A-Za-z0-9_-]{16,64}")


def save_session(uid: str, model_id: str, surah_number: int, from_ayah: int,
                 to_ayah: int, summary: dict, end_surah: int | None = None,
                 analysis_version: str | None = None,
                 audio_quality: dict | None = None,
                 enhancement: dict | None = None, recitation_id: str | None = None) -> str:
    """Stores one judged recitation and returns its id.

    The same recording can come twice: its result was stored, the connection
    broke before the app heard so, and the app sent it again. With the app's own
    [recitation_id] as the session's id the second takes the first's place, so the
    history has it once, with the verdicts the reciter was shown."""
    sessions = get_firestore_client().collection("users").document(uid).collection("sessions")
    known = recitation_id if recitation_id and _RECITATION_ID.fullmatch(recitation_id) else None
    session_ref = sessions.document(known) if known else sessions.document()
    # FLOW-RECITE 18 [Backend]: Result Firestore database mein save. Awaz save nahi hoti, sirf
    #   nateeja.
    #   Agla: 19, recitation_cubit.dart
    session_ref.set({
        "createdAt": datetime.now(timezone.utc),
        "modelId": model_id,
        **({"analysisVersion": analysis_version} if analysis_version else {}),
        **({"audioQuality": audio_quality} if audio_quality else {}),
        **({"enhancement": enhancement} if enhancement else {}),
        "surahNumber": surah_number,
        "fromAyah": from_ayah,
        # `toAyah` is an ayah of `endSurah`: the surah the passage ends in,
        # which is `surahNumber` unless the recitation ran on past it. Sessions
        # stored before that could happen have no endSurah; read it as
        # surahNumber.
        "endSurah": end_surah if end_surah is not None else surah_number,
        "toAyah": to_ayah,
        **summary,
    })
    invalidate_history(uid)
    return session_ref.id


def record_word_feedback(uid: str, session_id: str, ayah_number: int,
                         word_index: int, agreed: bool, surah_number: int | None = None) -> dict:
    """Records the reciter's own verdict on one flagged word.

    The detector wrongly flags roughly two correct recitations in five
    (ml/eval/README.md), so the reciter disagreeing is expected, not an edge
    case. Storing it does two things: it lets the results screen stop insisting,
    and it accumulates the one kind of data that does not exist anywhere --
    per-word judgements on real learner recitations. Every published corpus is
    either labelled per clip or made of deliberately-produced errors.

    Read it as "the reciter disagreed", never as "the app was wrong": someone
    can reject a correct verdict because they don't know the rule, or don't want
    to be wrong. It is a signal to weigh, not ground truth.
    """
    db = get_firestore_client()
    session_ref = db.collection("users").document(uid).collection("sessions").document(session_id)
    session = session_ref.get()
    if not session.exists:
        raise KeyError(f"Session {session_id} not found for this user")

    data = session.to_dict()
    # A word is (surah, ayah, word): a recitation can span surahs. An entry
    # stored without a surah, and a call that names none, mean the session's
    # own surah -- which every session before that could happen was in.
    session_surah = data.get("surahNumber")
    surah = surah_number if surah_number is not None else session_surah
    feedback = data.get("wordFeedback", [])
    # One verdict per word: pressing it again replaces, rather than stacking up
    # contradictory entries for the same word.
    feedback = [
        f for f in feedback
        if not (f.get("surahNumber", session_surah) == surah
                and f.get("ayahNumber") == ayah_number and f.get("wordIndex") == word_index)
    ]
    feedback.append({
        **({"surahNumber": surah} if surah is not None else {}),
        "ayahNumber": ayah_number,
        "wordIndex": word_index,
        "agreed": agreed,
        # Self-report is valuable signal, but never presented as teacher
        # ground truth.  The snapshot makes an offline label usable even if a
        # later pipeline version changes how the session's words are read.
        "source": "learner_self_report",
        "verified": False,
        "analysisVersion": data.get("analysisVersion"),
        "modelId": data.get("modelId"),
        "audioQuality": data.get("audioQuality"),
        "wordSnapshot": next((w for w in data.get("words", [])
                              if w.get("ayahNumber") == ayah_number
                              and w.get("wordIndex") == word_index
                              and w.get("surahNumber", session_surah) == surah), None),
        "at": datetime.now(timezone.utc),
    })
    session_ref.update({"wordFeedback": feedback})
    invalidate_history(uid)
    return {"session_id": session_id, "word_feedback_count": len(feedback)}


def fetch_sessions(uid: str, limit: int | None = None) -> list[dict]:
    """The session history, newest first, read once and cached briefly.

    Every statistic below is derived from this same list: pass it in rather than
    letting each one re-read Firestore. Opening the progress screen used to cost
    three reads of the whole history, and the notifications feed five.

    `limit` is for what only looks at recent practice; a limited read is never
    cached, since it is not the whole history, and has each session whole, with
    its `words`."""
    if limit is not None:
        return _fetch_all_sessions(uid, limit=limit)

    now = time.monotonic()
    with _history_lock:
        cached = _history_cache.get(uid)
        if cached is not None and now - cached[0] < _HISTORY_TTL_SECONDS:
            return list(cached[1])
        drops = _history_drops[uid]

    sessions = _fetch_all_sessions(uid, fields=(*_LISTED_FIELDS, "wordFeedback"))
    with _history_lock:
        if _history_drops[uid] == drops:
            _history_cache[uid] = (now, sessions)
    return list(sessions)


def invalidate_history(uid: str) -> None:
    """Called after every write that changes what the statistics would say, so
    the next screen shows the new recitation rather than the cached history."""
    with _history_lock:
        _history_cache.pop(uid, None)
        _history_drops[uid] += 1


def delete_everything(uid: str) -> int:
    """Deletes all that is kept about [uid]: the profile and whatever is under it."""
    db = get_firestore_client()

    def gone(reference) -> int:
        count = 0
        for collection in reference.collections():
            inner = list(collection.list_documents())
            count += sum(gone(document) for document in inner)
            for start in range(0, len(inner), 400):    # Firestore takes 500 at once
                batch = db.batch()
                for document in inner[start:start + 400]:
                    batch.delete(document)
                batch.commit()
            count += len(inner)
        return count

    profile = db.collection("users").document(uid)
    count = gone(profile)
    profile.delete()
    invalidate_history(uid)
    return count + 1


def _fetch_all_sessions(uid: str, limit: int | None = None, fields: tuple[str, ...] | None = None) -> list[dict]:
    db = get_firestore_client()
    query = (
        db.collection("users").document(uid).collection("sessions")
        .order_by("createdAt", direction="DESCENDING")
    )
    if limit is not None:
        query = query.limit(limit)
    if fields is not None:
        query = query.select(fields)
    # A recording in which nothing was recited (only noise) is not a recitation.
    # None is stored any more; those that were would count as 0%.
    return [{**data, "session_id": doc.id} for doc in query.stream()
            if (data := doc.to_dict()).get("wordsRecited") != 0]


def fetch_session(uid: str, session_id: str) -> dict:
    """One stored session. KeyError when this user has none by that id."""
    doc = (get_firestore_client().collection("users").document(uid)
           .collection("sessions").document(session_id).get())
    if not doc.exists:
        raise KeyError(f"Session {session_id} not found for this user")
    return {**doc.to_dict(), "session_id": session_id}


def for_the_app(session: dict) -> dict:
    """A stored session as the app's history lists it."""
    out = {k: session[k] for k in ("session_id", *_LISTED_FIELDS) if k in session}
    # Every mistake, `disputed` where the reciter has said that they said it right.
    stands = mistakes_of(session)
    out["mistakes"] = [{**m, "disputed": m not in stands} for m in mistakes_of({**session, "wordFeedback": []})]
    out["surahs"] = surahs_recited(session)
    # Firestore hands back its own datetime type; send an ISO-8601 string so the
    # client can actually parse it. It used to arrive unparseable, so every past
    # session was displayed with the time it was *opened*.
    if session.get("createdAt") is not None:
        out["createdAt"] = session["createdAt"].isoformat()
    return out


def surahs_recited(session: dict) -> list[int]:
    """Every surah the recitation went through, not only the one it began in."""
    first = session.get("surahNumber")
    if first is None:
        return []
    return list(range(first, max(first, session.get("reachedSurah") or first) + 1))


def mistakes_of(session: dict, *, sure: bool = False) -> list[dict]:
    """The words a stored session holds as wrong, each with its own surah and
    without those the reciter said were right. [sure] leaves out the ones the app
    itself only asks to be listened to again."""
    own = session.get("surahNumber")

    def place(entry):
        return entry.get("surahNumber", own), entry.get("ayahNumber"), entry.get("wordIndex")

    disputed = {place(f) for f in session.get("wordFeedback", []) if f.get("agreed") is False}
    return [
        {**m, "surahNumber": m.get("surahNumber", own)}
        for m in session.get("mistakes", [])
        if place(m) not in disputed
        and not (sure and m.get("reviewStatus", verdict_policy.CONFIRMED_ERROR) != verdict_policy.CONFIRMED_ERROR)
    ]


def counted(n: int, thing: str) -> str:
    """'1 word', '6 words'."""
    return f"{n} {thing}" if n == 1 else f"{n} {thing}s"


def _rule_counts(sessions: list[dict]) -> Counter:
    return Counter(m.get("errorType") or "makhraj" for s in sessions for m in mistakes_of(s, sure=True))


def _score(session: dict) -> float | None:
    """The session's score, or None when none of its words could be judged."""
    return None if session.get("wordsJudged") == 0 else session.get("accuracyScore")


def _average(sessions: list[dict]) -> float | None:
    scores = [score for s in sessions if (score := _score(s)) is not None]
    return round(sum(scores) / len(scores), 4) if scores else None


def _by_day(sessions: list[dict], tz: tzinfo) -> dict[date, list[dict]]:
    """Sessions by the reciter's own date: in Karachi a recitation at 2 in the
    morning is today's, and by UTC it was yesterday's."""
    days: dict[date, list[dict]] = {}
    for s in sessions:
        days.setdefault(s["createdAt"].astimezone(tz).date(), []).append(s)
    return days


def _streak_reached(days: dict[date, list[dict]], length: int) -> tuple[int, datetime | None]:
    """(the most days in a row, when a run of [length] was first complete)."""
    best = run = 0
    reached = before = None
    for day in sorted(days):
        run = run + 1 if before == day - timedelta(days=1) else 1
        before = day
        best = max(best, run)
        if run == length and reached is None:
            reached = min(s["createdAt"] for s in days[day])
    return best, reached


def _teacher_doc(uid: str):
    return get_firestore_client().collection("users").document(uid).collection("practice").document("teacher")


def words_put_right(uid: str) -> dict[str, datetime]:
    """When each word was last said right to Rattil's teacher, by teacher.key."""
    doc = _teacher_doc(uid).get()
    return (doc.to_dict() or {}).get("putRight", {}) if doc.exists else {}


def put_word_right(uid: str, key: str) -> None:
    _teacher_doc(uid).set({"putRight": {key: datetime.now(timezone.utc)}}, merge=True)


def _word_level_sessions(sessions: list[dict]) -> list[dict]:
    """Only sessions stored with per-word mistakes. Older rule-granularity rows
    can't be converted into per-word data after the fact, so the rule-based
    statistics ignore them rather than guessing."""
    return [s for s in sessions if "mistakeCounts" in s]


def compute_progress_stats(uid: str, sessions: list[dict] | None = None, tz: tzinfo = timezone.utc) -> dict:
    """FR-13: day streak, average score, and chart-ready history for the progress dashboard."""
    sessions = fetch_sessions(uid) if sessions is None else sessions
    if not sessions:
        return {"total_sessions": 0, "avg_score": 0.0, "day_streak": 0, "daily_scores": []}

    total_sessions = len(sessions)
    avg_score = _average(sessions) or 0.0
    by_date = _by_day(sessions, tz)

    today = datetime.now(tz).date()
    cursor = today if today in by_date else today - timedelta(days=1)
    day_streak = 0
    while cursor in by_date:
        day_streak += 1
        cursor -= timedelta(days=1)

    daily_scores = [
        {"date": d.isoformat(), "avg_score": average, "n_sessions": len(of_day)}
        for d, of_day in sorted(by_date.items()) if (average := _average(of_day)) is not None
    ][-30:]  # last 30 days with activity, chart-ready

    return {
        "total_sessions": total_sessions,
        "avg_score": avg_score,
        "day_streak": day_streak,
        "recited_today": today in by_date,
        "daily_scores": daily_scores,
        # How often each surah was recited, over the whole history.
        "surahs": {str(n): times for n, times in
                   sorted(Counter(n for s in sessions for n in surahs_recited(s)).items())},
    }


def compute_activity_heatmap(uid: str, weeks: int = 10, sessions: list[dict] | None = None,
                             tz: tzinfo = timezone.utc) -> list[list[int]]:
    """Session-count-per-day for the last `weeks` weeks, shaped [week][day] (oldest week
    first, day 0 = the start of that 7-day chunk) to match the dashboard's existing grid.
    Not calendar-aligned to Mon-Sun -- the UI never showed weekday labels, so a simple
    "last N days chunked into 7s" grid is honest without inventing an alignment nobody asked for.
    Counts are capped at 4 to match the existing 5-level color scale."""
    sessions = fetch_sessions(uid) if sessions is None else sessions
    by_date = _by_day(sessions, tz)
    today = datetime.now(tz).date()
    total_days = weeks * 7
    days = [today - timedelta(days=total_days - 1 - i) for i in range(total_days)]
    levels = [min(len(by_date.get(d, [])), 4) for d in days]
    return [levels[w * 7:(w + 1) * 7] for w in range(weeks)]


def compute_rule_mastery(uid: str, window: int = 20, sessions: list[dict] | None = None) -> dict:
    """Share of recited words free of each rule's mistakes, over the last
    `window` sessions, as a 0-100 percentage.

    Deliberately measured against *every* word recited, not against the words
    each rule actually applies to -- knowing which words carry a madd or a
    ghunnah would need the reference's per-phoneme sifat, which this pipeline
    doesn't consume. So these read as "how clean was your recitation of this
    rule", and are comparable between rules and over time, but are not a claim
    about per-rule opportunity.
    """
    sessions = _word_level_sessions(
        fetch_sessions(uid, limit=RULE_MASTERY_HISTORY) if sessions is None else sessions
    )[:window]
    words = sum(s.get("wordsRecited", 0) for s in sessions)
    if words == 0:
        return {}

    totals = _rule_counts(sessions)
    return {
        RULE_LABELS[rule]: round(max(0.0, 1 - totals[rule] / words) * 100, 1)
        for rule in RULES
    }


def rules_read(uid: str) -> int:
    """How many of the library's rules this user has opened (the app keeps their ids)."""
    doc = get_firestore_client().collection("users").document(uid).get()
    return len(set((doc.to_dict() or {}).get("readRuleIds", []))) if doc.exists else 0


def compute_achievements(uid: str, sessions: list[dict] | None = None, tz: tzinfo = timezone.utc,
                         read: int | None = None) -> list[dict]:
    """Every badge here is derived from real session history -- no fabricated
    unlock state -- and one that was earned stays earned: a streak badge goes by
    the longest streak there has been, not by today's. `unlocked_at` is when, where
    the history tells."""
    sessions = fetch_sessions(uid) if sessions is None else sessions
    read = rules_read(uid) if read is None else read
    oldest_first = sorted(sessions, key=lambda s: s["createdAt"])
    days = _by_day(sessions, tz)
    week, week_at = _streak_reached(days, 7)
    month, month_at = _streak_reached(days, 30)
    best_score = max((score for s in sessions if (score := _score(s)) is not None), default=0.0)
    perfect_at = next((s["createdAt"] for s in oldest_first if (_score(s) or 0.0) >= 1.0), None)
    explored: set[int] = set()
    explored_at = None
    for s in oldest_first:
        explored.update(surahs_recited(s))
        if len(explored) >= 10:
            explored_at = s["createdAt"]
            break

    def badge(id_, title, description, icon_key, progress, at):
        return {"id": id_, "title": title, "description": description, "icon_key": icon_key,
                "is_unlocked": progress >= 1, "progress": round(min(progress, 1.0), 4),
                "unlocked_at": at.isoformat() if at and progress >= 1 else None}

    return [
        badge("first_recitation", "First Recitation", "Complete your first recitation session",
              "mic", min(len(sessions), 1), oldest_first[0]["createdAt"] if sessions else None),
        badge("streak_7", "7-Day Streak", "Practice for 7 consecutive days",
              "local_fire_department", week / 7, week_at),
        badge("perfect_score", "Perfect Score", "Score 100% accuracy in a session",
              "star", best_score, perfect_at),
        badge("surah_explorer", "Surah Explorer", "Recite 10 different surahs",
              "menu_book", len(explored) / 10, explored_at),
        badge("tajweed_scholar", "Tajweed Scholar", "Read all Tajweed rule explanations",
              "school", read / RULES_TO_READ, None),
        badge("streak_30", "30-Day Streak", "Practice for 30 consecutive days",
              "whatshot", month / 30, month_at),
    ]


def compute_notifications(uid: str, sessions: list[dict] | None = None, tz: tzinfo = timezone.utc,
                          read: int | None = None) -> list[dict]:
    """A real, derived status feed -- not a stored/triggered notification system (no push
    infrastructure exists). Composed from the same achievement/progress/practice-plan data
    already computed elsewhere, generated fresh on each call. Each says when it came to be
    true; an id is for one such time, so that the app can tell what has been seen."""
    notifications = []

    sessions = fetch_sessions(uid) if sessions is None else sessions
    if not sessions:
        return []
    last = max(s["createdAt"] for s in sessions)
    last_day = last.astimezone(tz).date()
    stats = compute_progress_stats(uid, sessions, tz)
    if stats["day_streak"] >= 1:
        days = f"{stats['day_streak']}-day streak"
        notifications.append({
            "id": f"streak_active_{last_day}", "type": "tip", "dateTime": last.isoformat(),
            "title": "Keep your streak going",
            "message": f"You recited today: a {days}. Come back tomorrow to keep it alive."
            if stats["recited_today"] else f"You're on a {days}. Recite today to keep it alive.",
        })
    else:
        notifications.append({
            "id": f"streak_reset_{last_day}", "type": "reminder", "dateTime": last.isoformat(),
            "title": "Your streak reset",
            "message": "Recite today to start a new streak.",
        })

    for badge in compute_achievements(uid, sessions, tz, read):
        if badge["is_unlocked"]:
            notifications.append({
                "id": f"achievement_{badge['id']}", "type": "achievement",
                "dateTime": badge["unlocked_at"] or last.isoformat(),
                "title": "Achievement unlocked", "message": badge["title"],
            })

    plan = generate_practice_plan(uid, sessions)
    if plan["plan_type"] == "personalized" and plan["recommendations"]:
        top = plan["recommendations"][0]
        notifications.append({
            "id": f"practice_plan_{top['rule']}", "type": "tip", "dateTime": last.isoformat(),
            "title": f"Focus on {top['tajweed_rule']}", "message": top["reason"],
        })

    return notifications


def generate_practice_plan(uid: str, sessions: list[dict] | None = None) -> dict:
    """FR-14 / Algorithm 6.5: rank Tajweed rules by how often the user's own
    recitations actually broke them, and point at the words they broke them on.

    Unlike the previous rule-granularity version, every recommendation here can
    name real evidence -- the specific words that were flagged, from the user's
    own sessions.
    """
    sessions = _word_level_sessions(
        fetch_sessions(uid, limit=PRACTICE_PLAN_HISTORY) if sessions is None else sessions
    )
    if len(sessions) < MIN_HISTORY_FOR_PERSONALIZED_PLAN:
        return {
            "plan_type": "beginner",
            "based_on_sessions": len(sessions),
            "recommendations": [
                {"rule": rule, "tajweed_rule": RULE_LABELS[rule], "error_count": 0, "examples": [],
                 "reason": "Not enough recitation history yet for a personalized plan -- "
                           "practice all rules for now."}
                for rule in RULES
            ],
        }

    error_freq = _rule_counts(sessions)
    examples: dict[str, list[dict]] = {rule: [] for rule in RULES}
    for s in sessions:
        for m in mistakes_of(s, sure=True):
            bucket = examples.setdefault(m.get("errorType") or "makhraj", [])
            if len(bucket) < 3 and all(m.get("word") != e["word"] for e in bucket):
                bucket.append({
                    "surah_number": m["surahNumber"],
                    "ayah_number": m.get("ayahNumber"),
                    "word": m.get("word"),
                    "explanation": m.get("explanation"),
                })

    ranked = [rule for rule, count in error_freq.most_common() if count > 0]
    recommendations = [
        {
            "rule": rule,
            "tajweed_rule": RULE_LABELS.get(rule, rule.capitalize()),
            "error_count": error_freq[rule],
            "examples": examples.get(rule, []),
            "reason": f"{counted(error_freq[rule], 'word')} flagged for this in your "
                      + ("last recitation" if len(sessions) == 1
                         else f"last {len(sessions)} recitations"),
        }
        for rule in ranked
    ]

    if not recommendations:
        return {"plan_type": "no_weak_areas", "based_on_sessions": len(sessions),
                "recommendations": [{"rule": None, "tajweed_rule": None, "error_count": 0,
                                     "examples": [],
                                     "reason": "No recurring errors found -- keep up the good work."}]}

    return {"plan_type": "personalized", "based_on_sessions": len(sessions),
            "recommendations": recommendations}


def apply_reattempt(uid: str, session_id: str, results,
                    scope: tuple[int, int | None] | None = None,
                    surah_number: int | None = None,
                    audio_quality: dict | None = None,
                    enhancement: dict | None = None) -> dict:
    """FR-8/BR-5 self-correction, at word granularity.

    What a re-attempt is allowed to change
    --------------------------------------
    Only words this session already flagged. A word the session called correct
    stays correct even if the new recording scores it worse -- BR-5 is about
    letting a reciter fix what they got wrong, not about putting a second
    recording's mistakes onto the first one's record. Without that rule a user
    who re-recites one bad word and fumbles a neighbouring good one ends up
    with a worse score for having tried, which is the opposite of the
    behaviour the requirement asks for.

    `scope` narrows it further to (ayah_number, word_index) when the reciter
    re-recorded a single word rather than the passage; word_index None means
    the whole ayah. Both are in `surah_number` -- the session's own surah when
    not given, which is where every word of a session is unless the recitation
    ran on past it.

    Why the original per-word record is not overwritten
    ---------------------------------------------------
    `words` is the evidence the correction loop turns into ML labels -- what
    the model claimed and how far off it thought the recitation was. A first
    attempt that was wrongly flagged is exactly the case worth learning from,
    so overwriting it with a later, cleaner take would delete the only record
    of the false alarm. Re-attempts are appended to `reattempts` instead, and
    only the user-facing statistics are recomputed.

    `hadMultipleAttempts` stays true once set, even after a successful
    correction: BR-5 intends such words to keep counting as weak areas for the
    practice plan (FR-14).
    """
    db = get_firestore_client()
    session_ref = (db.collection("users").document(uid)
                   .collection("sessions").document(session_id))
    session = session_ref.get()
    if not session.exists:
        raise KeyError(f"Session {session_id} not found for this user")
    data = session.to_dict()

    # Words are keyed (surah, ayah, word). A stored word without a surah is in
    # the session's own; so is a result that does not say.
    session_surah = data.get("surahNumber")
    surah = surah_number if surah_number is not None else session_surah

    def key_of(m):
        return (m.get("surahNumber", session_surah), m["ayahNumber"], m["wordIndex"])

    def coordinate_of(key):
        # The session's own surah keeps the "ayah:word" every stored session
        # already uses; another surah's word needs its surah in front.
        return f"{key[1]}:{key[2]}" if key[0] == session_surah else f"{key[0]}:{key[1]}:{key[2]}"

    def entry_of(key, **extra):
        return {**({"surahNumber": key[0]} if key[0] != session_surah else {}),
                "ayahNumber": key[1], "wordIndex": key[2], **extra}

    def heard_at(result):
        """Where in this recording the word is, for the app to play it."""
        return {"startSec": getattr(result, "start_sec", 0.0), "endSec": getattr(result, "end_sec", 0.0)}

    was_flagged = {key_of(m) for m in data.get("mistakes", [])}
    if scope is not None:
        ayah, word_index = scope
        was_flagged = {
            key for key in was_flagged
            if key[0] == surah and key[1] == ayah and (word_index is None or key[2] == word_index)
        }
    if not was_flagged:
        raise ValueError(
            "Nothing to re-attempt: this session has no flagged words in that range")

    # New verdicts, keyed the same way, for words the recording actually reached.
    fresh = {(getattr(r, "surah_number", None) or surah, r.ayah_number, r.word_index): r
             for r in results if r.recited}

    attempt_counts = dict(data.get("attemptCounts", {}))
    had_multiple = set(data.get("hadMultipleAttempts", []))
    mistakes = [dict(m) for m in data.get("mistakes", [])]
    by_key = {key_of(m): m for m in mistakes}

    corrected: list[dict] = []
    still_wrong: list[dict] = []
    not_reached: list[dict] = []

    for key in sorted(was_flagged, key=lambda k: (k[0] or 0, k[1], k[2])):
        coordinate = coordinate_of(key)
        result = fresh.get(key)
        if result is None:
            # The re-recording never got to this word; its original verdict
            # stands, and it does not count as an attempt.
            not_reached.append(entry_of(key))
            continue

        attempt_counts[coordinate] = attempt_counts.get(coordinate, 1) + 1
        had_multiple.add(coordinate)
        entry = entry_of(key, word=result.display_word)

        if result.correct:
            mistakes = [m for m in mistakes if key_of(m) != key]
            corrected.append({**entry, **heard_at(result)})
        else:
            # Still wrong, but possibly wrong in a new way -- the explanation
            # the user sees should describe the attempt they just made. How sure
            # the session is of it stays as it was: said wrong again, a word
            # neither stops counting nor begins to, so the score does not move.
            existing = by_key[key]
            existing["errorType"] = result.error_type or "makhraj"
            existing["explanation"] = result.explanation or ""
            still_wrong.append({
                **entry,
                **heard_at(result),
                "errorType": result.error_type,
                "explanation": result.explanation,
                "reviewStatus": existing.get("reviewStatus", verdict_policy.CONFIRMED_ERROR),
            })

    words_recited = data.get("wordsRecited", 0)
    words_correct = max(words_recited - len(mistakes), 0)
    # Old sessions predate uncertainty and treated every entry as confirmed.
    # New ones preserve reviews without letting those reviews drive mastery.
    confirmed_mistakes = [
        m for m in mistakes if m.get("reviewStatus", verdict_policy.CONFIRMED_ERROR)
        == verdict_policy.CONFIRMED_ERROR
    ]
    review_mistakes = [
        m for m in mistakes if m.get("reviewStatus") == verdict_policy.NEEDS_REVIEW
    ]
    words_judged = max(words_recited - len(review_mistakes), 0)
    counts = Counter(m["errorType"] for m in confirmed_mistakes)
    review_counts = Counter(m["errorType"] for m in review_mistakes)

    reattempts = list(data.get("reattempts", []))
    reattempts.append({
        "at": datetime.now(timezone.utc),
        "scope": entry_of((surah, scope[0], scope[1])) if scope else None,
        "corrected": corrected,
        "stillWrong": still_wrong,
        "notReached": not_reached,
        **({"audioQuality": audio_quality} if audio_quality else {}),
        **({"enhancement": enhancement} if enhancement else {}),
    })

    update = {
        "mistakes": mistakes,
        "mistakeCounts": {rule: counts.get(rule, 0) for rule in RULES},
        "reviewCounts": {rule: review_counts.get(rule, 0) for rule in RULES},
        "wordsCorrect": words_correct,
        "wordsJudged": words_judged,
        "wordsNeedsReview": len(review_mistakes),
        "accuracyScore": round(words_correct / words_judged, 4) if words_judged else None,
        "attemptCounts": attempt_counts,
        "hadMultipleAttempts": sorted(had_multiple),
        "reattempts": reattempts,
    }
    session_ref.update(update)
    invalidate_history(uid)

    return {
        "session_id": session_id,
        "corrected": corrected,
        "still_wrong": still_wrong,
        "not_reached": not_reached,
        "words_correct": words_correct,
        "words_recited": words_recited,
        "words_judged": words_judged,
        "accuracy_score": update["accuracyScore"] or 0.0,
        "mistake_counts": update["mistakeCounts"],
        "had_multiple_attempts": update["hadMultipleAttempts"],
    }
