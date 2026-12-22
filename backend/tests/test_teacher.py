"""The teacher's lesson is the learner's own mistakes, the most frequent first."""
import random
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import teacher  # noqa: E402

NOW = datetime(2026, 12, 23, tzinfo=timezone.utc)


class Service:
    def ayah_count(self, surah):
        return 2

    def _range_words(self, surah, from_ayah, to_ayah):
        return [(a, i, f"w{surah}{a}{i}", p) for a in (1, 2) for i, p in enumerate(["قُل", "صِرَااط", "عَلَ", "حَم", "غَي"])]


def session(days_ago, *mistakes, surah=1, words=()):
    return {"createdAt": NOW - timedelta(days=days_ago), "surahNumber": surah, "words": list(words), "mistakes": [
        {"ayahNumber": a, "wordIndex": i, "word": w, "errorType": rule, "explanation": f"{w} {days_ago}", **more}
        for a, i, w, rule, more in mistakes]}


def lesson(sessions, put_right=None):
    return teacher.lesson(Service(), sessions, put_right or {}, random.Random(1))


def test_the_word_flagged_most_often_comes_first_and_its_latest_mistake_is_told():
    out = lesson([session(0, (1, 0, "one", "madd", {})),
                  session(1, (2, 3, "two", "makhraj", {})),
                  session(2, (2, 3, "two", "makhraj", {}))])
    assert out["kind"] == "mistakes" and out["left"] == 2
    assert [(w["word"], w["times"]) for w in out["words"]] == [("two", 2), ("one", 1)]
    assert out["words"][0]["explanation"] == "two 1"
    assert "weight" not in out["words"][0]


def test_a_mistake_the_app_was_not_sure_of_counts_for_less():
    out = lesson([session(0, (1, 0, "maybe", "madd", {"reviewStatus": "needs_review"})),
                  session(1, (1, 1, "surely", "madd", {}))])
    assert [w["word"] for w in out["words"]] == ["surely", "maybe"]


def test_a_word_put_right_stays_away_until_it_is_flagged_again():
    old = session(3, (1, 0, "one", "madd", {}), (1, 1, "two", "madd", {}))
    done = {teacher.key(1, 1, 0): NOW - timedelta(days=2)}
    assert [w["word"] for w in lesson([old], done)["words"]] == ["two"]
    again = session(1, (1, 0, "one", "madd", {}))
    assert {w["word"] for w in lesson([again, old], done)["words"]} == {"one", "two"}


def test_a_learner_with_nothing_to_put_right_gets_hard_letters():
    fresh = lesson([])
    assert fresh["kind"] == "starter" and len(fresh["words"]) == teacher.WORDS_IN_A_LESSON
    assert len({w["letter"] for w in fresh["words"]}) == teacher.WORDS_IN_A_LESSON
    cleared = lesson([session(3, (1, 0, "one", "madd", {}))], {teacher.key(1, 1, 0): NOW})
    assert cleared["kind"] == "cleared" and cleared["words"]


def test_a_word_in_another_surah_than_the_session_is_found_there():
    out = lesson([session(0, (1, 0, "one", "madd", {"surahNumber": 2}))])
    assert out["words"][0]["surah"] == 2


def test_the_letter_a_word_turned_on():
    assert teacher.letter_of("صِرَااط", "سِرَااط", "makhraj") == ("ص", "س")
    assert teacher.letter_of("قُل", "قَل", "harakat") == ("ق", "")
    assert teacher.letter_of("دِۦۦۦۦن", "دِۦن", "madd") == ("د", "")
    assert teacher.letter_of("رَببِ", "رَبِ", "shaddah") == ("ب", "")
    assert teacher.letter_of("مِںںں", "مِن", "ikhfa") == ("ن", "")
    assert teacher.letter_of("", "", "makhraj") == ("", "")


def test_the_letter_comes_from_what_was_stored_with_the_session():
    word = {"ayahNumber": 1, "wordIndex": 0, "expected": "صِر", "predicted": "سِر"}
    out = lesson([session(0, (1, 0, "one", "makhraj", {}), words=[word])])
    assert (out["words"][0]["letter"], out["words"][0]["said"]) == ("ص", "س")


def word_with(letter, sessions=()):
    return teacher.word_with(Service(), letter, list(sessions), {}, random.Random(1))


def test_a_word_for_a_letter_is_the_learners_own_when_there_is_one():
    stored = {"ayahNumber": 1, "wordIndex": 0, "expected": "صِر", "predicted": "سِر"}
    own = word_with("ص", [session(0, (1, 0, "one", "makhraj", {}), words=[stored])])
    assert (own["word"], own["said"], own["times"]) == ("one", "س", 1) and "weight" not in own


def test_otherwise_a_word_with_the_letter_inside_it():
    # رَ is in the middle of the second word only; ق only begins one.
    assert word_with("ر")["word_index"] == 1 and word_with("ر")["letter"] == "ر"
    assert word_with("ق") is None
