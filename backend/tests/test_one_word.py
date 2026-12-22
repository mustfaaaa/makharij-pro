"""One word said on its own: what is said when the two ways of hearing it differ."""
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import one_word  # noqa: E402
from app.qaida_letters import Verdict  # noqa: E402


def in_ayah(correct=True, rule=None, recited=True):
    return SimpleNamespace(recited=recited, correct=correct, error_type=rule, explanation="why")


def by_letter(outcome, heard=4, expected=5, sound="ق", said="ك"):
    return Verdict(outcome, heard, expected, *(("", "") if outcome == "right" else (sound, said)))


@pytest.mark.parametrize("ayah, letter, outcome", [
    (in_ayah(), by_letter("right", 5), one_word.RIGHT),
    (None, by_letter("right", 5), one_word.RIGHT),
    (in_ayah(recited=False), by_letter("right", 5), one_word.RIGHT),
    (in_ayah(), by_letter("unsure"), one_word.RIGHT),
    # The letter model was made for words said alone, and is believed about letters.
    (in_ayah(False, "makhraj"), by_letter("right", 5), one_word.RIGHT),
    # They do not agree that something is wrong: asked for again, never called wrong.
    (in_ayah(), by_letter("wrong"), one_word.UNSURE),
    (in_ayah(False, "makhraj"), by_letter("unsure"), one_word.UNSURE),
    (in_ayah(False, "madd"), by_letter("unsure"), one_word.UNSURE),
    (in_ayah(False, "makhraj"), by_letter("more"), one_word.UNSURE),
    # They do.
    (in_ayah(False, "makhraj"), by_letter("wrong"), one_word.NOT_YET),
    (in_ayah(recited=False), by_letter("wrong"), one_word.NOT_YET),
    # Most of its sounds are gone.
    (in_ayah(False, "makhraj"), by_letter("wrong", 2, 6), one_word.ANOTHER),
])
def test_the_two_answers_as_one(ayah, letter, outcome):
    assert one_word.decide(ayah, letter).outcome == outcome


def test_a_wrong_sound_is_named_with_its_rule():
    judged = one_word.decide(in_ayah(False, "makhraj"), by_letter("wrong"))
    assert (judged.rule, judged.sound, judged.said) == ("makhraj", "ق", "ك")
    assert judged.explanation == "ق was heard as ك."
    vowel = one_word.decide(in_ayah(False, "harakat"), by_letter("wrong", sound="َ", said="ِ"))
    assert (vowel.rule, vowel.explanation) == ("harakat", "The zabar was heard as a zer.")


def test_how_long_a_sound_is_held_is_a_hint_first_and_a_mistake_the_second_time():
    short = in_ayah(False, "madd"), by_letter("right", 5)
    first, second = one_word.decide(*short), one_word.decide(*short, again=True)
    assert (first.outcome, first.rule, first.explanation) == (one_word.UNSURE, "madd", "why")
    assert (second.outcome, second.rule) == (one_word.NOT_YET, "madd")


def test_without_the_second_recogniser_the_recitation_check_decides():
    assert one_word.decide(in_ayah(), None).outcome == one_word.RIGHT
    assert one_word.decide(in_ayah(False, "makhraj"), None).outcome == one_word.NOT_YET
    assert one_word.decide(None, None).outcome == one_word.UNSURE


def test_a_word_said_alone_may_stop_on_its_last_letter_and_begin_with_a_hamza():
    ways = one_word.said_alone("ٱلنَّاسِ", "ننننَااسِ")
    assert "ننننَااسِ" in ways and "ننننَااس" in ways
    assert "ءَنَااس" in ways or "ءَننننَااس" in ways
    assert not any(way.startswith("ء") for way in one_word.said_alone("قُلْ", "قُل"))
