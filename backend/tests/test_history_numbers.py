"""The numbers the app shows from a reciter's stored history: scores, streaks,
badges, notices and the practice plan. Firestore is never reached: sessions are
given as they are stored."""
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import audio_quality, firestore_service as history  # noqa: E402
from app.routers import sessions as routes  # noqa: E402

PKT = timezone(timedelta(hours=5))


def stored(created=None, **over):
    session = {
        "createdAt": created or datetime.now(timezone.utc), "surahNumber": 2, "fromAyah": 1, "toAyah": 5,
        "accuracyScore": 0.9, "wordsRecited": 10, "wordsJudged": 10, "wordsCorrect": 9, "mistakes": [],
        "mistakeCounts": {},
    }
    session.update(over)
    return session


def mistake(word="قُلْ", ayah=1, index=0, rule="makhraj", status="confirmed_error", **over):
    return {"ayahNumber": ayah, "wordIndex": index, "word": word, "errorType": rule, "reviewStatus": status,
            "explanation": "", **over}


def word(text, recited=True, correct=True, status=None):
    return SimpleNamespace(
        surah_number=2, ayah_number=1, word_index=0, display_word=text, recited=recited, correct=correct,
        error_type=None if correct else "makhraj", explanation="", review_status=status, confidence=1.0,
        counts_toward_score=True, predicted_phonemes="", expected_phonemes="", start_sec=0.0, end_sec=1.0, edit_distance=0)


# --- what a recitation scores ----------------------------------------------

def test_pause_signs_are_not_words():
    summary = history.summarize_word_results([word("قُلْ"), word("ۚ"), word("هُوَ", correct=False, status="confirmed_error"), word("۞")])
    assert (summary["totalWords"], summary["wordsRecited"], summary["accuracyScore"]) == (2, 2, 0.5)


def test_a_recording_with_nothing_recited_is_not_stored(monkeypatch):
    monkeypatch.setattr(history, "save_session", lambda *a, **k: pytest.fail("stored"))
    with pytest.raises(audio_quality.UnusableAudioError):
        routes.record_session("me", [word("قُلْ", recited=False)], surah_number=2, from_ayah=1, qari_id="q")


def test_a_session_that_could_not_be_judged_is_no_zero():
    sessions = [stored(accuracyScore=0.8), stored(accuracyScore=0.0, wordsJudged=0)]
    stats = history.compute_progress_stats("me", sessions)
    assert stats["avg_score"] == 0.8 and stats["total_sessions"] == 2


# --- days --------------------------------------------------------------------

def test_a_day_is_the_reciters_own():
    # 21:00 UTC on the 1st is two in the morning of the 2nd in Karachi.
    late, next_day = datetime(2026, 3, 1, 21, tzinfo=timezone.utc), datetime(2026, 3, 2, 10, tzinfo=timezone.utc)
    sessions = [stored(next_day), stored(late)]
    assert len(history.compute_progress_stats("me", sessions)["daily_scores"]) == 2
    assert len(history.compute_progress_stats("me", sessions, PKT)["daily_scores"]) == 1


@pytest.mark.parametrize("minutes, hours", [(300, 5), (-480, -8), (0, 0), (99999, 0)])
def test_the_app_says_what_its_clock_is(minutes, hours):
    assert routes.reciters_timezone(minutes).utcoffset(None) == timedelta(hours=hours)


# --- badges and notices --------------------------------------------------------

def badges(sessions, read=0):
    return {b["id"]: b for b in history.compute_achievements("me", sessions, read=read)}


def test_a_streak_badge_stays_earned():
    start = datetime(2026, 1, 1, 12, tzinfo=timezone.utc)
    badge = badges([stored(start + timedelta(days=n)) for n in range(8)])["streak_7"]
    assert badge["is_unlocked"] and badge["unlocked_at"].startswith("2026-01-07")


def test_a_broken_streak_does_not_add_up():
    start = datetime(2026, 1, 1, 12, tzinfo=timezone.utc)
    badge = badges([stored(start + timedelta(days=n)) for n in (0, 1, 2, 3, 5, 6, 7)])["streak_7"]
    assert not badge["is_unlocked"] and badge["progress"] == round(4 / 7, 4)


def test_every_surah_recited_counts():
    explorer = badges([stored(surahNumber=105, reachedSurah=114)])["surah_explorer"]
    assert explorer["is_unlocked"]
    assert history.compute_progress_stats("me", [stored(surahNumber=113, reachedSurah=114), stored(surahNumber=114)])[
        "surahs"] == {"113": 1, "114": 2}


def test_the_scholar_badge_can_be_earned():
    assert badges([], read=2)["tajweed_scholar"]["progress"] == round(2 / history.RULES_TO_READ, 4)
    assert badges([], read=history.RULES_TO_READ)["tajweed_scholar"]["is_unlocked"]


def test_the_rules_to_read_are_those_the_app_has():
    rules = Path(__file__).resolve().parents[2] / "frontend/lib/data/tajweed_rules.dart"
    assert rules.read_text(encoding="utf-8").count("id: '") == history.RULES_TO_READ


def test_recite_today_is_not_said_to_one_who_has():
    now = datetime.now(timezone.utc)
    today = history.compute_notifications("me", [stored(now)], read=0)[0]
    yesterday = history.compute_notifications("me", [stored(now - timedelta(days=1))], read=0)[0]
    assert "tomorrow" in today["message"] and "Recite today" in yesterday["message"]
    assert today["id"] != yesterday["id"]


def test_a_notice_carries_the_time_it_came_true():
    long_ago = datetime(2026, 1, 1, 12, tzinfo=timezone.utc)
    notices = {n["id"]: n for n in history.compute_notifications("me", [stored(), stored(long_ago)], read=0)}
    assert notices["achievement_first_recitation"]["dateTime"].startswith("2026-01-01")


# --- the practice plan ---------------------------------------------------------

def plan(*sessions):
    return history.generate_practice_plan("me", [*sessions, stored(), stored(), stored()])


def test_a_plan_word_names_its_own_surah():
    recommendation = plan(stored(surahNumber=113, reachedSurah=114, mistakes=[mistake(surahNumber=114)]))[
        "recommendations"][0]
    assert recommendation["examples"][0]["surah_number"] == 114


def test_a_plan_leaves_out_what_was_unsure_or_disputed():
    unsure = mistake("هُوَ", 1, 1, "madd", "needs_review")
    disputed = mistake("ٱللَّهُ", 1, 2, "ghunnah")
    said = plan(stored(mistakes=[mistake(), unsure, disputed],
                       wordFeedback=[{"ayahNumber": 1, "wordIndex": 2, "agreed": False}]))
    assert {r["rule"] for r in said["recommendations"]} == {"makhraj"}


# --- the list the app reads ------------------------------------------------------

def test_the_list_is_light_and_says_what_was_disputed():
    session = stored(session_id="s", words=[{"predicted": "x"}], reattempts=[1], mistakes=[mistake(), mistake(index=1)],
                     wordFeedback=[{"ayahNumber": 1, "wordIndex": 1, "agreed": False}])
    listed = history.for_the_app(session)
    assert not {"words", "reattempts", "wordFeedback"} & set(listed)
    assert [(m["surahNumber"], m["disputed"]) for m in listed["mistakes"]] == [(2, False), (2, True)]
    assert isinstance(listed["createdAt"], str) and listed["surahs"] == [2]


def test_a_read_begun_before_a_write_is_not_kept(monkeypatch):
    def slow_read(uid, limit=None, fields=None):
        history.invalidate_history(uid)                 # a recitation is stored meanwhile
        return [stored()]

    monkeypatch.setattr(history, "_fetch_all_sessions", slow_read)
    history.fetch_sessions("race")
    assert "race" not in history._history_cache


def test_one_word_is_not_words():
    assert history.counted(1, "word") == "1 word"
    assert history.counted(6, "word") == "6 words"
