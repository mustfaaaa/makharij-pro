"""The Tajweed shown for a word is that word's own, for every word of the Quran."""
import json
from pathlib import Path

import pytest

from app.tajweed_diff import runs
from app.tajweed_reference import MAKHRAJ_LABELS, TajweedReference, basmala_prefix_len, is_sign
from app.word_mapping import QURAN_JSON_PATH, WordMapper

SOUNDS = Path(__file__).resolve().parents[1] / "models_cache" / "quran-lab-zipformer" / "ordered_quran_phonemes.json"
reference = TajweedReference()


@pytest.fixture(scope="module")
def ayat():
    data = json.loads(QURAN_JSON_PATH.read_text(encoding="utf-8"))
    return {(s["number"], a["number"]): a["arabicText"].split() for s in data["surahs"] for a in s["ayahs"]}


def test_every_word_the_app_shows_has_a_row_and_no_sign_does(ayat):
    for (surah, ayah), words in ayat.items():
        prefix = basmala_prefix_len(surah, ayah)
        spoken = tuple(i for i, w in enumerate(words) if i >= prefix and not is_sign(w))
        assert reference.display_indices(surah, ayah) == spoken
        assert len(reference.ayah(surah, ayah)) == len(spoken), (surah, ayah)


@pytest.mark.parametrize("surah, ayah, shown, word", [
    (2, 2, 5, "فِيهِ"), (2, 2, 7, "هُدًى"), (2, 5, 6, "وَأُولَئِكَ"), (112, 1, 4, "قُلْ"), (37, 130, 3, "يَاسِينَ"),
])
def test_a_word_past_a_pause_sign_is_still_itself(surah, ayah, shown, word, ayat):
    found = reference.word_for_display(surah, ayah, shown)
    assert found and found.word_ar == word, ayat[surah, ayah][shown]


def test_a_sign_and_the_basmala_have_none():
    assert reference.word_for_display(2, 2, 4) is None          # ۛ
    assert reference.word_for_display(112, 1, 0) is None        # the Basmala's first word


def test_the_makharij_are_named_as_on_the_drawing():
    drawn = (Path(__file__).resolve().parents[2] / "frontend/lib/data/makharij.dart").read_text(encoding="utf-8")
    for makhraj, label in MAKHRAJ_LABELS.items():
        assert f"Makhraj('{makhraj}', '{label['en']}'" in drawn


def test_a_clear_noon_is_no_ghunnah():
    for surah, ayah, word in ((1, 7, 3), (2, 10, 8), (112, 4, 4)):
        assert "ghunnah" not in reference.word(surah, ayah, word).rules
    assert not reference._connection.execute(
        "SELECT count(*) FROM tajweed_word WHERE ghunnah_type='asl'").fetchone()[0]


@pytest.mark.parametrize("surah, ayah, rules, counts", [
    (2, 1, {"madd", "ghunnah"}, 6), (10, 1, {"madd", "tafkheem"}, 6), (36, 1, {"madd"}, 6), (20, 1, {"madd", "tafkheem"}, 2),
    (38, 1, {"madd", "qalqalah", "tafkheem"}, 6), (40, 1, {"madd"}, 6), (50, 1, {"madd", "tafkheem"}, 6), (68, 1, {"madd"}, 6),
])
def test_the_opening_letters_have_their_madd(surah, ayah, rules, counts):
    word = reference.word(surah, ayah, 1)
    assert set(word.rules) == rules
    assert word.madd_length == counts


def test_the_table_agrees_with_the_sounds_a_recitation_is_judged_by():
    mapper = WordMapper(json.loads(SOUNDS.read_text(encoding="utf-8")))
    total = other = 0
    for key in mapper._table:
        surah, ayah = map(int, key.split(":"))
        words = mapper.words(surah, ayah)
        for shown, row in zip(reference.display_indices(surah, ayah), reference.ayah(surah, ayah)):
            held = max((n for ch, n in runs(words[shown][1]) if ch in "اۥۦ"), default=0)
            total += 1
            other += row.madd_length != (0 if held < 2 else 2 if held < 4 else 4 if held < 6 else 6)
    assert total == 77430
    assert other <= 30                  # لِّلَّهِ, whose sounds leave its long a out
