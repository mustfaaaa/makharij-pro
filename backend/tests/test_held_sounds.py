"""Madd, ghunnah, ikhfa, idgham and shaddah are timed, not read (app/held_sounds.py).

The first tests use made-up timings, so they pin the rules. The last ones take a
Qari's recitation, which must pass, and cut the hum out of it, which must not.
"""
import sys
from itertools import groupby
from pathlib import Path

import librosa
import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import held_sounds, second_listener, second_opinion, verdict_policy  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService, WordPhonemeResult  # noqa: E402

SR = second_opinion.SAMPLE_RATE
RECITATIONS = Path(__file__).resolve().parent.parent / "app" / "static" / "recitations"
INNA = [("إِنَّكَ", "ءِننننَكَ"), ("أَنتَ", "ءَںںںتَ"), ("عَلَّٰمُ", "عَللَاامُ")]
RIGHT = "ءِننننَكَءَںںںتَعَللَاامُ"


def _timed(phonemes, frames=10, held=None):
    """Every count lasts [frames]; the sounds in [held] last what it says instead."""
    out, at = [], 0
    for symbol, group in groupby(phonemes):
        counts = len(list(group))
        length = (held or {}).get(symbol, counts * frames)
        out.append(held_sounds.Run(symbol, counts, at, at + max(0, length - frames)))
        at += length
    return out


class Listener:
    def __init__(self, runs):
        self.runs = runs

    def hear(self, clip):
        return np.full((200, 35), 1 / 35), self.runs


def _results(words=INNA, flagged=None, status=None):
    return [WordPhonemeResult(
        ayah_number=109, word_index=i, display_word=d, predicted_phonemes=p, expected_phonemes=p,
        start_sec=float(i), end_sec=i + 0.8, correct=i != flagged, recited=True, edit_distance=0, confidence=1.0,
        error_type="ghunnah" if i == flagged else None, explanation="listen back" if i == flagged else None,
        surah_number=5, evidence_count=int(i == flagged), review_status=status) for i, (d, p) in enumerate(words)]


def _review(runs, **kw):
    return second_opinion.review(Listener(runs), np.zeros(4 * SR, np.float32), _results(**kw))


def test_sounds_held_long_enough_pass():
    assert all(r.correct for r in _review(_timed(RIGHT, held={"ن": 50, "ں": 50})))


def test_a_ghunnah_passed_over_is_reported_even_if_the_first_recogniser_wrote_it():
    result = _review(_timed("ءِنَكَءَںںںتَعَللَاامُ", held={"ں": 50}))[0]
    assert (result.correct, result.error_type) == (False, "ghunnah")
    assert "إِنَّكَ" in result.explanation
    assert result.duration_evidence["segmentMs"] <= 400 and result.duration_evidence["direction"] == "short"


def test_a_clear_noon_instead_of_an_ikhfa_is_reported():
    held = _timed("ءِننننَكَءَ", held={"ن": 50})
    plain = [held_sounds.Run(r.symbol, r.counts, r.first + 110, r.last + 110) for r in _timed("نتَعَللَاامُ")]
    results = _review(held + plain)
    assert [r.error_type for r in results] == [None, "ikhfa", None]


def test_a_flag_for_a_hum_that_was_held_is_withdrawn():
    assert _review(_timed(RIGHT, held={"ن": 50, "ں": 50}), flagged=0)[0].correct


@pytest.mark.parametrize("status", [None, verdict_policy.CORRECT])
def test_a_short_hum_only_one_recogniser_noticed_lowers_no_score(status):
    result = _review(_timed("ءِنَكَءَںںںتَعَللَاامُ", held={"ں": 50}), status=status)[0]
    assert not result.correct and verdict_policy.status_of(result) == verdict_policy.NEEDS_REVIEW
    assert not verdict_policy.counts_toward_score(result)


def test_a_short_hum_both_noticed_counts():
    result = _review(_timed("ءِنَكَءَںںںتَعَللَاامُ", held={"ں": 50}), flagged=0)[0]
    assert not result.correct and verdict_policy.status_of(result) == verdict_policy.CONFIRMED_ERROR


def _rules(*words):
    return [(symbol, rule) for symbol, _, _, rule in held_sounds._expected(list(words)) if rule]


@pytest.mark.parametrize("words, rules", [
    ([("جَآءَ", "جَااااءَ")], [("ا", "madd")]),                                # hamza in the same word
    ([("ٱلضَّآلِّينَ", "ضضَااااااللِۦۦن")], [("ض", "shaddah"), ("ا", "lazim"), ("ل", "shaddah"), ("ۦ", "natural")]),
    ([("لَنَآ", "لَنَاااا"), ("إِنَّكَ", "ءِننننَكَ")], [("ا", "ahead"), ("ن", "ghunnah")]),   # hamza in the next
    ([("يَٰٓأَيُّهَا", "يَااااءَييُهَ")], [("ا", "ahead"), ("ي", "shaddah")]),       # the same, written as one word
    ([("ٱلرَّحِيمِ", "ررَحِۦۦۦۦم")], [("ر", "shaddah")]),                       # at a stop: two, four or six
    ([("مَٰلِكِ", "مَاالِكِ")], [("ا", "natural")]),
    ([("أَنتَ", "ءَںںںتَ")], [("ں", "ikhfa")]),
    ([("مَن", "مَ"), ("يَقُولُ", "يييَقُۥۥلُ")], [("ي", "idgham"), ("ۥ", "natural")]),
    ([("مَرَضًۭا", "مَرَضَ"), ("وَلَهُمْ", "وووَلَهُم")], [("و", "idgham")]),
    ([("هُدًۭى", "هُدَ"), ("مِّن", "ممممِ")], [("م", "idgham")]),
    ([("مِن", "مِ"), ("رَّبِّهِمْ", "ررَببِهِم")], [("ر", "merged"), ("ب", "shaddah")]),
])
def test_what_each_long_sound_is_judged_as(words, rules):
    assert _rules(*words) == rules


@pytest.mark.parametrize("before, word, takes", [
    (("مَن", "مَ"), ("يَقُولُ", "يييَقُۥۥلُ"), True),
    (("هُدًۭى", "هُدَ"), ("مِّن", "ممممِ"), True),
    (("وَلَهُم", "وَلَهُ"), ("مَّا", "ممممَاا"), False),                       # a meem, not a noon
    (("مِنَ", "مِنَ"), ("ٱلنَّاسِ", "ننننَااسِ"), False),
    (("مَنْ", "مَن"), ("ءَامَنَ", "ءَاامَنَ"), False),                          # said clearly before a hamza
])
def test_where_a_noon_must_merge(before, word, takes):
    assert held_sounds.takes_in_noon([before, word], 1) is takes


AZABUN = [("وَلَهُمْ", "وَلَهُم"), ("عَذَابٌ", "عَذَاابُن"), ("أَلِيمٌ", "ءَلِۦۦم")]
AZAB = "وَلَهُمعَذَاابُنءَلِۦۦم"


def _azab(held=None, quiet=None, wrote=None, flagged=None, counts=2):
    """What the app says of عَذَابٌ أَلِيمٌ, its sounds lasting as [held] says (in frames) and
    written down [counts] times by the second recogniser.

    [quiet]: the sound the reciter stops after. [wrote]: عَذَابٌ as the first recogniser
    wrote it, which flagged it where [flagged]."""
    said = _timed(AZAB, held=held)
    for run in said:
        run.counts = counts if run.symbol in (held or {}) else run.counts
    samples = np.random.default_rng(1).normal(0, 0.1, (said[-1].last + 20) * 320).astype(np.float32)
    for run, after in zip(said, said[1:]):
        if run.symbol == quiet:
            samples[(run.first + 8) * 320:after.first * 320] = 0
    results = _results(AZABUN)
    if wrote:
        results[1].predicted_phonemes = wrote
        results[1].correct, results[1].error_type = False, flagged
    return second_opinion.review(Listener(said), samples, results)


def test_a_noon_before_a_throat_letter_said_clearly_is_right():
    assert all(r.correct for r in _azab())


@pytest.mark.parametrize("symbol, word, before", [("ن", 1, "ء"), ("م", 0, "ع")])
def test_a_ghunnah_where_there_is_none_is_reported_though_the_verse_was_written_right(symbol, word, before):
    result = _azab(held={symbol: 60})[word]
    assert (result.correct, result.error_type) == (False, "ghunnah")
    assert f"before “{before}”" in result.explanation and "no ghunnah (izhar)" in result.explanation
    assert result.duration_evidence["direction"] == "long"
    assert verdict_policy.status_of(result) == verdict_policy.NEEDS_REVIEW       # only one noticed


def test_stopping_after_a_meem_is_no_ghunnah():
    assert _azab(held={"م": 60}, quiet="م")[0].correct
    assert _azab(held={"م": 60}, counts=1)[0].correct                     # nor is the echo of a mosque


def test_a_ghunnah_both_heard_where_there_is_none_counts():
    result = _azab(held={"ن": 40}, wrote="عَذَاابُںںں", flagged="ghunnah")[1]
    assert not result.correct and verdict_policy.status_of(result) == verdict_policy.CONFIRMED_ERROR


def test_a_ghunnah_only_the_first_one_wrote_is_withdrawn_if_the_noon_was_short():
    assert _azab(wrote="عَذَاابُںںں", flagged="ghunnah")[1].correct


def test_a_long_noon_says_nothing_about_a_ghunnah_that_was_too_short():
    """إِنَّكُمْ عَلَىٰ: the ghunnah of its noon passed over, its meem clear. Two different things."""
    words = [("إِنَّكُمْ", "ءِننننَكُم"), ("عَلَىٰ", "عَلَاا"), ("رَبِّكَ", "رَببِكَ")]
    said, samples = _timed("ءِنَكُمعَلَاارَببِكَ"), np.random.default_rng(1).normal(0, 0.1, 4 * SR).astype(np.float32)
    results = second_opinion.review(Listener(said), samples, _results(words, flagged=0))
    assert not results[0].correct and verdict_policy.status_of(results[0]) == verdict_policy.CONFIRMED_ERROR


@pytest.mark.parametrize("words, judged", [
    ([("مِنْ", "مِن"), ("عَلَقٍ", "عَلَق")], [("ن", "clear")]),
    ([("أَنْعَمْتَ", "ءَنعَمتَ")], [("ن", "clear"), ("م", "clear")]),
    ([("دِينُكُمْ", "دِۦۦنُكُم"), ("وَلِىَ", "وَلِيَ")], [("ۦ", "natural"), ("م", "clear")]),
    ([("لَكُم", "لَكُ"), ("مَّا", "ممممَاا")], [("م", "ghunnah"), ("ا", "natural")]),   # merged, not clear
    ([("ءَامَنَ", "ءَاامَنَ")], [("ا", "natural")]),                                     # with vowels of their own
])
def test_which_noons_and_meems_must_stay_clear(words, judged):
    assert [(s, "ghunnah" if r == "idgham" else r) for s, r in _rules(*words)] == judged


MALIKI = [("مَٰلِكِ", "مَاالِكِ"), ("يَوْمِ", "يَومِ"), ("ٱلدِّينِ", "ددِۦۦن")]
MAN = [("وَمِنَ", "وَمِنَ"), ("مَن", "مَ"), ("يَقُولُ", "يييَقُۥۥلُ")]


def _faults(said, words, **kw):
    found = [(h, held_sounds.fault(h)) for h in held_sounds.measure(_timed(said, **kw), words)]
    return {(h.word, h.rule): what for h, what in found if what}


@pytest.mark.parametrize("said, words, held, faults", [
    ("مَاالِكِيَومِددِۦۦن", MALIKI, {}, {}),
    ("مَلِكِيَومِددِۦۦن", MALIKI, {}, {(0, "natural"): "short"}),                # maaliki read as maliki
    ("مَاالِكِيَومِددِۦۦن", MALIKI, {"ا": 90}, {(0, "natural"): "long"}),
    ("مَاالِكِيَومِدِۦۦن", MALIKI, {}, {(2, "shaddah"): "short"}),
    ("وَمِنَمَيييَقُۥۥلُ", MAN, {"ي": 50}, {}),
    ("وَمِنَمَيَقُۥۥلُ", MAN, {}, {(2, "idgham"): "short"}),
    ("وَمِنَمَنيييَقُۥۥلُ", MAN, {"ي": 50}, {(2, "idgham"): "clear"}),                  # man yaqulu, the noon said
])
def test_each_way_of_going_wrong(said, words, held, faults):
    assert _faults(said, words, held=held) == faults


def test_a_natural_madd_the_recogniser_wrote_is_not_called_missing():
    # However quickly it passed: only a vowel written short *and* passed quickly is.
    quick = _timed("مَاالِكِيَومِددِۦۦن", held={"ا": 1})
    held = next(h for h in held_sounds.measure(quick, MALIKI) if h.rule == "natural")
    assert held.letters < held_sounds.AT_LEAST["natural"] and held_sounds.fault(held) is None
    assert held_sounds.fault(held, first_agrees=True) == "short"


def test_a_natural_madd_drawn_out_before_a_stop_is_no_mistake():
    # Five Qaris of eight stop at سَبْعَ سَمَٰوَٰت and hold it, as they may.
    words = [("سَبْعَ", "سَبڇعَ"), ("سَمَٰوَٰتٍۢ", "سَمَااوَااتِ"), ("وَهُوَ", "وووَهُوَ")]
    stopped = _timed("سَبڇعَسَمَااوَااااااتوَهُوَ")
    assert "long" not in {held_sounds.fault(h) for h in held_sounds.measure(stopped, words)}


def test_a_phrase_said_twice_is_not_a_long_madd():
    twice = _timed("مَاالِكِيَومِمَاالِكِيَومِددِۦۦن")
    assert not any(held_sounds.fault(h) == "long" for h in held_sounds.measure(twice, MALIKI))


def test_a_pause_after_a_natural_madd_is_not_a_long_one():
    words = [("فِى", "فِۦۦ"), ("قُلُوبِهِم", "قُلُۥۥبِهِم")]
    runs = _timed("فِۦۦقُلُۥۥبِهِم")
    runs = [r if k < 3 else held_sounds.Run(r.symbol, r.counts, r.first + 80, r.last + 80) for k, r in enumerate(runs)]
    assert not any(held_sounds.fault(h) for h in held_sounds.measure(runs, words))


@pytest.mark.parametrize("words, said, name", [
    (MALIKI, "مَلِكِيَومِددِۦۦن", "madd"), (MALIKI, "مَاالِكِيَومِدِۦۦن", "shaddah"), (MAN, "وَمِنَمَيَقُۥۥلُ", "idgham"),
])
def test_every_rule_reaches_the_learner_under_its_own_name(words, said, name):
    results = _results(words)
    second_opinion.review(Listener(_timed(said)), np.zeros(4 * SR, np.float32), results)
    wrong, = [r for r in results if not r.correct]
    assert wrong.error_type == name == wrong.duration_evidence["rule"]
    assert wrong.display_word in wrong.explanation and verdict_policy.status_of(wrong) == verdict_policy.NEEDS_REVIEW


@pytest.mark.parametrize("name, said", [("madd", "مَلِكِيَومِددِۦۦن"), ("shaddah", "مَاالِكِيَومِدِۦۦن")])
def test_a_length_both_recognisers_missed_is_never_withdrawn(name, said):
    """The model that weighs letters knows nothing of lengths. It took these back."""
    results = _results(MALIKI)
    word = results[0 if name == "madd" else 2]
    word.correct, word.error_type, word.explanation, word.evidence_count = False, name, "listen back", 1
    second_opinion.review(Listener(_timed(said)), np.zeros(4 * SR, np.float32), results)
    assert word.error_type == name and verdict_policy.status_of(word) == verdict_policy.CONFIRMED_ERROR
    second_opinion.review(Listener(_timed("مَاالِكِيَومِددِۦۦن")), np.zeros(4 * SR, np.float32), results)
    assert word.correct                                       # held after all


def test_a_recitation_too_short_to_know_its_pace_is_not_judged():
    assert held_sounds.measure(_timed("ءِنَكَ"), INNA[:1]) == []


@pytest.mark.parametrize("frames", [3, 5, 10])
def test_a_fast_reciter_is_judged_by_their_own_pace(frames):
    def held(lengths):
        runs = _timed(RIGHT, frames, held={"ن": lengths * frames, "ں": 5 * frames})
        return held_sounds.measure(runs, INNA)[0]

    # Counted from the sound before to the sound after, as an ordinary letter is.
    assert held(8).letters == pytest.approx(4.5) and not held_sounds.too_short(held(8))
    assert held(1).letters == pytest.approx(1) and held_sounds.too_short(held(1))


# ── With the real recogniser ─────────────────────────────────────────────────

@pytest.fixture(scope="module")
def recognisers():
    listener = second_listener.load()
    if listener is None:
        pytest.skip("second recogniser not installed")
    return PhonemeAnalysisService(), listener


def _qari(qari, surah, ayah):
    path = RECITATIONS / qari / f"{surah:03d}{ayah:03d}.mp3"
    if not path.is_file():
        pytest.skip("no reference audio")
    return librosa.load(str(path), sr=SR, mono=True)[0]


@pytest.mark.parametrize("qari", ["alafasy", "abdurrahmaan_as_sudais", "yasser_ad_dussary"])
def test_a_qaris_ghunnah_passes_and_the_same_one_cut_short_does_not(recognisers, qari):
    service, listener = recognisers
    words = list(service._mapper.words(114, 1))              # ... bi rabbi n-nās
    samples = _qari(qari, 114, 1)
    before = [h for h in held_sounds.measure(listener.hear(samples)[1], words) if h.rule == "ghunnah"]
    assert before and not any(held_sounds.too_short(h) for h in before)

    hum = max((r for r in listener.hear(samples)[1] if r.symbol == "ن"), key=lambda r: r.last - r.first)
    frame = int(held_sounds.FRAME_SEC * SR)
    cut = np.concatenate([samples[:(hum.first + 10) * frame], samples[(hum.last - 1) * frame:]])
    after = [h for h in held_sounds.measure(listener.hear(cut)[1], words) if h.rule == "ghunnah"]
    assert after and all(held_sounds.too_short(h) for h in after)
