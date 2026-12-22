"""The examiner asks each ayah once and counts the words that were said."""
import random
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import examiner, letter_evidence  # noqa: E402


class Service:
    """Surah 2: ayah 1 is the Basmala and three words, 2 has six, 3 forty, 4 two."""
    counts = {1: 3, 2: 6, 3: 40, 4: 2}

    def ayah_count(self, surah):
        return 4

    def _range_words(self, surah, from_ayah, to_ayah):
        words = [(from_ayah, i, f"{from_ayah}.{i}", "قُل") for i in range(self.counts[from_ayah])]
        return [(1, i, "basmala", "بِس") for i in range(4)] * (from_ayah == 1) + words


def test_half_an_ayah_is_asked_for_the_other_half_and_a_short_one_for_the_next():
    asked = examiner.questions(Service(), 2)
    assert [(q.cue.ayah, q.rest.ayah, q.rest.first) for q in asked] == [(1, 2, 0), (2, 2, 3)]
    assert asked[0].cue.words == ("1.0", "1.1", "1.2")          # the Basmala is not part of it
    assert asked[1].cue.words + asked[1].rest.words == tuple(f"2.{i}" for i in range(6))


def test_an_ayah_already_gone_on_with_is_not_asked_again():
    assert examiner.ask(Service(), 2, {2}, random.Random(1)) is None
    assert examiner.ask(Service(), 2, set(), random.Random(1)).rest.ayah == 2


class Listener:
    """Hears exactly the sounds it is given, two frames each with a blank between."""
    def __init__(self, sounds):
        units, _ = letter_evidence.sounds([sounds])
        rows = [u for unit in units for u in (unit, unit, 0)]
        self.probs = np.full((len(rows), len(letter_evidence.UNITS) + 1), 0.001)
        self.probs[np.arange(len(rows)), rows] = 0.95

    def listen(self, _samples):
        return self.probs


WORDS = ["قُل", "هُوَ", "", "ءَحَد", "سَمَد"]


def heard(sounds):
    return examiner.heard(Listener(sounds), WORDS, np.ones(16000, np.float32))


def test_every_word_said():
    assert heard("قُلهُوَءَحَدسَمَد") == [examiner.SAID] * 5


def test_a_word_left_out_is_the_one_missed():
    assert heard("قُلءَحَدسَمَد") == ["said", "missed", "said", "said", "said"]


def test_words_after_a_stop_are_missed():
    assert heard("قُلهُوَ") == ["said", "said", "said", "missed", "missed"]
