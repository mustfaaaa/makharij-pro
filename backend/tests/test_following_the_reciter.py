"""The cursor follows a real recitation, and the result ends where it ended.

People mispronounce a word, pause at a waqf mark and go on, say an ayah twice,
leave one out, say Ameen, speak to someone. None of that may leave the highlight
standing where it was, and none of it may be counted against a word.

Shown to a teacher, the highlight stopped after the second ayah of Al-Baqarah and
never moved again: 2:2 has two waqf marks, each written as a word and silent, and
a silent word was taken for one that had been heard.

The sounds here are the text's own, given to the analysis as the recogniser would
write them down. What real recordings of 30 ayat give is in ml/eval/README.md.
"""
import random
import re
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import tajweed_diff  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService, SpanWords  # noqa: E402

AMEEN = "ءَااامِۦۦۦۦن"
SADAQALLAH = "صَدَقَللَااهُلعَظِۦۦۦۦم"
TALKING = "يَاارشُنُۥۥكِتنَااهُوااكَبتَكرُ"
CLOSINGS = {"ameen": AMEEN, "sadaqallah": SADAQALLAH, "talking": TALKING}


@pytest.fixture(scope="module")
def service():
    return PhonemeAnalysisService()


def said(service, surah, ayah, skip=(), garble=()):
    """An ayah's sounds, without the words [skip], and [garble] said as something else."""
    first = service._mapper.basmala_prefix_len(surah, ayah) if ayah == 1 else 0
    out = []
    for i, (_display, sounds) in enumerate(service._mapper.words(surah, ayah)):
        if i >= first and i not in skip:
            out.append("تَسبَشفَ"[:len(sounds)] if i in garble else sounds)
    return "".join(out)


def follow(service, parts, surah=2, first=1):
    """Feed [parts] to the cursor two sounds at a time. Returns, for each part,
    where the cursor was at its end: (surah, ayah, word index) or None."""
    span = SpanWords(service, surah, first, 114, None)
    chars, used, cursor, at, out = [], 0, 0, None, []
    for part in parts:
        for i in range(0, len(part), 2):
            chars += part[i:i + 2]
            step = service.live_advance_span(chars[used:], span, cursor)
            if step is not None:
                *at, index, consumed = step
                assert index >= cursor
                cursor, used = index + 1, used + consumed
        out.append(None if at is None else tuple(at))
    return out


def judge(service, text, surah, first, end=(114, None), breath=None):
    """[breath]: a second of silence before this many-th sound."""
    times = [0.1 * i + (breath is not None and i >= breath) for i in range(len(text))]
    return service.analyze_decoded_span(list(text), times, surah, first, *end)


def reached(results):
    last = [r for r in results if r.recited][-1]
    return last.surah_number, last.ayah_number, last.word_index


def flags(results):
    return [(r.ayah_number, r.word_index) for r in results if r.recited and not r.correct]


# ── The cursor ───────────────────────────────────────────────────────────────

def test_the_cursor_goes_on_after_a_misheard_word_at_a_waqf_mark(service):
    """2:2: "la rayba [mark] fihi [mark] hudan", with fihi and hudan misheard."""
    places = follow(service, [said(service, 2, 1), said(service, 2, 2, garble=(5, 7)),
                              *(said(service, 2, a) for a in range(3, 8))])
    assert [p[1] for p in places[1:]] == [2, 3, 4, 5, 6, 7]


@pytest.mark.parametrize("seed", range(3))
def test_the_cursor_reaches_every_one_of_30_ayat_when_one_sound_in_ten_is_misheard(service, seed):
    rng = random.Random(seed)
    parts = ["".join(rng.choice("بتسدرلمن") if rng.random() < 0.1 else c for c in said(service, 2, a))
             for a in range(1, 31)]
    assert [p and p[1] for p in follow(service, parts)][1:] == list(range(2, 31))


@pytest.mark.parametrize("counts", [2, 4, 6])
def test_the_last_word_of_an_ayah_lights_up_when_it_is_said(service, counts):
    """However long its madd is held: two counts there are as right as six. It used
    to wait for the next ayah to begin, and "Alif Laam Meem" was never lit."""
    for surah, ayat in ((2, range(1, 31)), (36, range(1, 10)), (112, range(1, 5)), (1, range(1, 8))):
        parts = [re.sub(r"([اۥۦ])\1{%d,}" % counts, lambda m: m[1] * counts, said(service, surah, a)) for a in ayat]
        for ayah, place in zip(ayat, follow(service, parts, surah)):
            last = max(i for i, w in enumerate(service._mapper.words(surah, ayah)) if w[1])
            assert place == (surah, ayah, last)


def test_the_cursor_waits_while_an_ayah_is_repeated(service):
    parts = [said(service, 2, a) for a in (8, 9, 9, 10, 10, 11)]
    assert [p[1] for p in follow(service, parts, first=8)] == [8, 9, 9, 10, 10, 11]


@pytest.mark.parametrize("surah, ayah", [(2, 8), (2, 29), (32, 3), (32, 28), (36, 39), (78, 17), (78, 36)])
def test_an_ayah_said_twice_does_not_carry_the_cursor_into_the_next(service, surah, ayah):
    parts = [said(service, surah, a) for a in (ayah - 1, ayah, ayah)]
    assert follow(service, parts, surah, ayah - 1)[-1][1] == ayah


def test_the_cursor_follows_past_an_ayah_left_out(service):
    parts = [said(service, 2, a) for a in (8, 9, 11, 12, 13)]
    assert follow(service, parts, first=8)[-1][1] == 13


@pytest.mark.parametrize("closing", CLOSINGS)
def test_other_words_between_ayat_do_not_stop_the_cursor(service, closing):
    parts = [p for a in range(3, 9) for p in (said(service, 2, a), CLOSINGS[closing])]
    places = follow(service, parts, first=3)
    assert [p[1] for p in places[::2]] == [3, 4, 5, 6, 7, 8]
    assert places[-1][1] == 8


ISTIADHA = "ءَعُۥۥذُبِللَااهِمِنَششَيطَاانِررَجِۦۦۦۦم"
BASMALA = "بِسمِللَااهِررَحمَاانِررَحِۦۦۦۦم"


@pytest.mark.parametrize("opening", [ISTIADHA, ISTIADHA + BASMALA, BASMALA, ""])
@pytest.mark.parametrize("surah, first", [(112, 1), (1, 1), (1, 2), (2, 1), (2, 2), (108, 1), (114, 1), (2, 255)])
def test_what_is_said_before_reciting_is_neither_followed_nor_judged(service, surah, first, opening):
    """"I seek refuge" sent the cursor from Al-Ikhlas to Al-Falaq, which begins
    with those words, and the result called three words of the Basmala wrong."""
    if (surah, first) == (1, 1):
        opening = opening.replace(BASMALA, "")         # there it is the ayah itself
    ayat = [said(service, surah, a) for a in (first, first + 1)]
    before, *places = follow(service, [opening, *ayat], surah, first)
    assert before is None or before[:2] == (surah, first)
    assert [p[:2] for p in places] == [(surah, first), (surah, first + 1)]
    results = judge(service, opening + "".join(ayat), surah, first)
    assert flags(results) == [] and reached(results)[:2] == (surah, first + 1)
    optional = service._mapper.basmala_prefix_len(surah, first) if first == 1 else 0
    assert all(r.recited == (BASMALA in opening) for r in results[:optional])


@pytest.mark.parametrize("closing", CLOSINGS)
def test_a_short_first_ayah_and_other_words_are_not_the_basmala(service, closing):
    for after in (CLOSINGS[closing] * 2, said(service, 1, 3)):          # ar-rahman ar-rahim
        results = judge(service, said(service, 103, 1) + after, 103, 1, (103, 1))
        assert [r.recited for r in results] == [False] * 4 + [True] and flags(results) == []


# ── Where it ended ───────────────────────────────────────────────────────────

@pytest.mark.parametrize("closing", ["", *CLOSINGS])
@pytest.mark.parametrize("last", [2, 5, 7, 16, 20, 30])
def test_the_last_word_is_the_last_one_recited(service, last, closing):
    text = "".join(said(service, 2, a) for a in range(2, last + 1)) + CLOSINGS.get(closing, "")
    for end in ((114, None), (2, last)):              # no end chosen, and this one
        results = judge(service, text, 2, 2, end)
        words = service._mapper.words(2, last)
        assert reached(results) == (2, last, max(i for i, w in enumerate(words) if w[1]))
        assert flags(results) == []


def test_a_last_word_with_its_madd_cut_short_was_still_recited(service):
    text = "".join(said(service, 2, a) for a in (29, 30)).replace("تَعلَمُۥۥۥۥن", "تَعلَمُن")
    results = judge(service, text, 2, 29)
    assert reached(results) == (2, 30, 29)
    assert flags(results) == [(30, 29)]


def test_a_wrong_last_word_stays_wrong_when_ameen_follows(service):
    text = said(service, 1, 7)
    assert "ضضَاااااا" in text
    wrong = text.replace("ضضَاااااا", "دَاااااا")
    for closing in ("", AMEEN):
        results = judge(service, wrong + closing, 1, 7, (1, 7))
        assert flags(results) == [(7, results[-1].word_index)]


def test_what_was_said_after_the_last_word_is_not_part_of_it(service):
    results = judge(service, said(service, 1, 7) + AMEEN, 1, 7, (1, 7))
    assert results[-1].predicted_phonemes == results[-1].expected_phonemes
    assert results[-1].end_sec < results[-1].followed_at_sec


# ── A last word said badly ───────────────────────────────────────────────────
# Reported 2026-12-24: Al-Fatiha read to its end, its last word twice, and neither
# the cursor nor the result had it.

DAALLEEN = "ضضَااااااللِۦۦۦۦن"
SAID_FOR_IT = ["ظَاالِۦۦن", "دَاالِۦۦن", "زَاالِن", "دوَااللِۦۦن", "ددَااللِن", "قَااااااللِۦۦن"]


@pytest.mark.parametrize("closing", ["", AMEEN])
@pytest.mark.parametrize("twice", [False, True])
@pytest.mark.parametrize("sounds", SAID_FOR_IT)
def test_a_last_word_said_badly_was_said(service, sounds, twice, closing):
    whole = said(service, 1, 7)
    assert whole.endswith("وَلَ" + DAALLEEN)
    text = whole[:-len(DAALLEEN)] + sounds + ("وَلَ" + sounds if twice else "") + closing
    results = judge(service, text, 1, 7, (1, 7))
    assert reached(results) == (1, 7, 8)
    assert flags(results) == [(7, 8)]
    assert follow(service, [text], surah=1, first=7) == [(1, 7, 8)]


@pytest.mark.parametrize("after", ["", TALKING, "ضَ", "ضَاا", "ضَاالِ", "عَلَيهِموَلَ"])
def test_a_last_word_not_said_is_not_claimed(service, after):
    text = said(service, 1, 7)[:-len(DAALLEEN)] + after
    assert reached(judge(service, text, 1, 7, (1, 7))) == (1, 7, 7)
    assert follow(service, [text], surah=1, first=7)[0] in ((1, 7, 6), (1, 7, 7))


@pytest.mark.parametrize("ayah, words, last", [
    (3, "ءَلهمَانِررَهِۦۦم", 1),                   # the end of ayah 1 too
    (4, "مَاالِكِيَومِذِۦۦن", 2),                   # two consonants
    (4, "مَاالِكِيَوبِ", 1), (5, "ءِيَااقَنَءبُدُ", 1)])
def test_an_ayah_begun_badly_and_stopped_in_is_shown_as_a_mistake(service, ayah, words, last):
    """It used to come back as if the reciter had stopped at the ayah before, all of it right."""
    results = judge(service, "".join(said(service, 1, a) for a in range(2, ayah)) + words, 1, 2, (1, 7))
    assert reached(results) == (1, ayah, last)
    assert (ayah, last) in flags(results)


def test_a_word_half_said_is_not_said(service):
    words = [sounds for _word, sounds in service._mapper.words(12, 15)]
    assert words[0] == "فَلَممممَاا"
    text = said(service, 12, 14) + "فَلَم"
    assert reached(judge(service, text, 12, 14))[1] == 14


# ── In between ───────────────────────────────────────────────────────────────

def test_an_ayah_said_twice_is_no_mistake_and_not_the_next_one(service):
    text = "".join(said(service, 2, a) for a in (28, 28, 29, 30, 30))
    results = judge(service, text, 2, 28)
    assert flags(results) == [] and reached(results) == (2, 30, 29)
    assert all(r.recited for r in results if r.ayah_number <= 30 and r.expected_phonemes)


def test_going_back_a_few_words_is_no_mistake(service):
    whole = said(service, 2, 25)
    text = whole[:120] + whole[70:] + said(service, 2, 27)
    assert flags(judge(service, text, 2, 25)) == []


def test_an_ayah_left_out_is_not_recited_and_spoils_nothing(service):
    results = judge(service, "".join(said(service, 2, a) for a in (8, 9, 11, 12)), 2, 8)
    assert flags(results) == []
    assert not any(r.recited for r in results if r.ayah_number == 10 and r.expected_phonemes)
    assert all(r.recited for r in results if r.ayah_number in (8, 9, 11, 12) and r.expected_phonemes)


def test_stopping_inside_an_ayah_is_judged_as_stopping(service):
    """2:25 "mutahharah", stopped on: the taa is a haa, and the w after the
    breath has nothing to be merged with. Run on, the same haa is a mistake."""
    words = [sounds for _word, sounds in service._mapper.words(2, 25)]
    before = "".join(words[:35])
    assert before.endswith("رَتُ")
    before, after = before[:-2] + "ه", "".join(words[35:]).replace("ووو", "و", 1)
    assert flags(judge(service, before, 2, 25)) == []
    assert flags(judge(service, before + after, 2, 25, breath=len(before))) == []
    assert (25, 34) in flags(judge(service, before + after, 2, 25))


@pytest.mark.parametrize("ayah, ending, joined", [
    (7, "ۦۦۦۦم", "ۦۦمُوو"), (20, "ۦۦۦۦر", "ۦۦرُيي"), (29, "ۦۦۦۦم", "ۦۦمُںںں"), (2, "ۦۦۦۦن", "ۦۦنَ")])
def test_two_ayat_in_one_breath_are_no_mistake(service, ayah, ending, joined):
    text = said(service, 2, ayah)
    assert text.endswith(ending)
    results = judge(service, text[:-len(ending)] + joined + said(service, 2, ayah + 1), 2, ayah)
    assert flags(results) == []


def test_a_held_letter_is_not_talking(service):
    """A madd held far too long is one letter many times, and belongs to its word."""
    text = said(service, 2, 7).replace("سَمعِهِم", "سَمعِهِ" + "م" * 14, 1)
    results = judge(service, text, 2, 7)
    held = [r for r in results if "م" * 10 in r.predicted_phonemes]
    assert len(held) == 1


def test_long_and_short_alignments_are_the_same(monkeypatch):
    rng = random.Random(4)
    for _ in range(20):
        a = [rng.randrange(6) for _ in range(rng.randrange(1, 90))]
        b = [rng.randrange(6) for _ in range(rng.randrange(1, 90))]
        monkeypatch.setattr(tajweed_diff, "_MANY_CELLS", 10 ** 9)
        plain = tajweed_diff.align(a, b)
        monkeypatch.setattr(tajweed_diff, "_MANY_CELLS", 0)
        assert tajweed_diff.align(a, b) == plain
