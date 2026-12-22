"""A flag is shown only if a second recogniser backs it (app/second_opinion.py).

Most tests use a stand-in listener that "hears" a given phoneme string, so they
pin the rules rather than the model. The last ones use both real recognisers on
a Qari's recitation.
"""
import io
import sys
from itertools import groupby
from pathlib import Path

import librosa
import numpy as np
import pytest
import soundfile as sf

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import held_sounds, letter_evidence, second_listener, second_opinion, verdict_policy  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService, WordPhonemeResult  # noqa: E402

SR = second_opinion.SAMPLE_RATE
RECITATIONS = Path(__file__).resolve().parent.parent / "app" / "static" / "recitations"
WORDS = ["مَاالِكِ", "يَومِ", "ددِۦۦن"]


def _heard(phonemes: str, sure: float = 0.97) -> np.ndarray:
    """Frame scores of a recogniser that clearly heard these phonemes."""
    units, _ = letter_evidence.sounds([phonemes])
    size = len(letter_evidence.UNITS) + 1
    frames = []
    for unit in units:
        for column in (unit, unit, 0):
            row = np.full(size, (1 - sure) / (size - 1))
            row[column] = sure
            frames.append(row)
    return np.array(frames)


def _timed(phonemes: str, frames_per_count: int = 10) -> list[held_sounds.Run]:
    """The same as sounds with times, each count lasting equally long."""
    out, at = [], 0
    for symbol, group in groupby(phonemes):
        counts = len(list(group))
        out.append(held_sounds.Run(symbol, counts, at, at + (counts - 1) * frames_per_count))
        at += counts * frames_per_count
    return out


class Listener:
    def __init__(self, phonemes, sure=0.97):
        self.phonemes, self.sure, self.clips = phonemes, sure, []

    def hear(self, clip):
        self.clips.append(len(clip) / SR)
        return _heard(self.phonemes, self.sure), _timed(self.phonemes)


def _word(index, expected, heard=None, error=None, *, ayah=4, start=None, recited=True):
    start = index * 1.0 if start is None else start
    return WordPhonemeResult(
        ayah_number=ayah, word_index=index, display_word=f"w{index}",
        predicted_phonemes=(expected if heard is None else heard) if recited else "",
        expected_phonemes=expected, start_sec=start, end_sec=start + 0.8, correct=error is None and recited,
        recited=recited, edit_distance=0, confidence=1.0, error_type=error,
        explanation="listen back" if error else None, surah_number=1, evidence_count=1 if error else 0)


def _recitation(heard, error, index=0):
    return [_word(i, w, heard if i == index else None, error if i == index else None)
            for i, w in enumerate(WORDS)]


AUDIO = np.zeros(4 * SR, dtype=np.float32)


def test_a_letter_only_the_first_recogniser_misheard_is_not_reported():
    results = _recitation("نَاالِكِ", "makhraj")
    second_opinion.review(Listener("".join(WORDS)), AUDIO, results)
    assert results[0].correct and results[0].error_type is None and results[0].explanation is None


def test_a_wrong_letter_both_recognisers_heard_stays_reported():
    results = _recitation("نَاالِكِ", "makhraj")
    second_opinion.review(Listener("نَاالِكِ" + "".join(WORDS[1:])), AUDIO, results)
    assert not results[0].correct and results[0].error_type == "makhraj"


@pytest.mark.parametrize("said, error", [
    ("مَاالِكُ", "harakat"),        # pesh for zer
    ("مَاالِكَ", "harakat"),        # zabar for zer
    ("مَاالِقِ", "makhraj"),        # qaf for kaf
    ("نَاالِكِ", None),             # it mishears other letters too often to report them by itself
    ("مَاالِكِ", None),
])
def test_what_only_the_second_recogniser_heard_is_shown_for_review(said, error):
    results = _recitation(None, None)
    second_opinion.review(Listener(said + "".join(WORDS[1:])), AUDIO, results)
    assert [r.error_type for r in results] == [error, None, None]
    if error:
        assert verdict_policy.status_of(results[0]) == verdict_policy.NEEDS_REVIEW
        assert "w0" in results[0].explanation


def test_a_vowel_both_recognisers_heard_as_another_counts():
    results = _recitation("مَاالِكُ", None)
    second_opinion.review(Listener("مَاالِكُ" + "".join(WORDS[1:])), AUDIO, results)
    assert results[0].error_type == "harakat"
    assert "damma (pesh) instead of kasra (zer)" in results[0].explanation
    assert verdict_policy.status_of(results[0]) == verdict_policy.CONFIRMED_ERROR


def test_a_madd_neither_recogniser_heard_counts_even_beside_a_misheard_letter():
    # لَا رَيْبَ read without its madd: the ل came out as another letter as well, so it could not be timed.
    results = [_word(0, "ذَاالِكَ"), _word(1, "لَاا", "لَ", "madd"), _word(2, "رَيبَ"), _word(3, "فِۦۦهِ")]
    second_opinion.review(Listener("ذَاالِكَنَرَيبَفِۦۦهِ", sure=0.9999), AUDIO, results)
    assert results[1].error_type == "madd" and verdict_policy.status_of(results[1]) == verdict_policy.CONFIRMED_ERROR


def test_a_short_madd_before_the_next_words_hamza_never_costs_score():
    # Two counts are recited there as well, so even both recognisers' word is only a request to listen.
    results = [_word(0, "لَنَاااا", "لَنَاا", "madd"), _word(1, "ءِننننَكَ"), _word(2, "كَرِۦۦمُ"), _word(3, "وَهَبَ")]
    second_opinion.review(Listener("لَنَااءِننننَكَكَرِۦۦمُوَهَبَ"), AUDIO, results)
    assert results[0].error_type == "madd" and results[0].duration_evidence["heldAs"] == "ahead"
    assert verdict_policy.status_of(results[0]) == verdict_policy.NEEDS_REVIEW


@pytest.mark.parametrize("before, said, error", [
    ("غِشَااوَتُ", "غِشَااوَتَ", None),             # its tanween merges into the و after it: said through the nose
    ("غِشَااوَتُ", "غِشِااوَتُ", "harakat"),        # its other vowels are judged
])
def test_a_vowel_merging_into_the_next_word_is_not_judged(before, said, error):
    results = [_word(0, before), _word(1, "وووَلَهُم"), _word(2, "عَذَاابُ")]
    second_opinion.review(Listener(said + "وووَلَهُمعَذَاابُ"), AUDIO, results)
    assert results[0].error_type == error


def test_a_vowel_the_second_recogniser_wrote_down_right_is_not_reported():
    """Where a Qari says a phrase twice, the scores can argue for any other vowel."""
    class Torn(Listener):
        def hear(self, clip):
            return _heard("مَاالِكُ" + "".join(WORDS[1:])), _timed("".join(WORDS))

    results = _recitation(None, None)
    second_opinion.review(Torn(""), AUDIO, results)
    assert all(r.correct for r in results)


def test_a_vowel_between_letters_that_were_not_heard_either_is_no_evidence():
    results = _recitation(None, None)
    second_opinion.review(Listener("مَاالِسُ" + "بَومِددِۦۦن"), AUDIO, results)
    assert "harakat" not in [r.error_type for r in results]


def test_a_ghunnah_flag_that_could_not_be_timed_is_left_alone():
    results = _recitation(None, "ghunnah")
    second_opinion.review(Listener("".join(WORDS)), AUDIO, results)
    assert results[0].error_type == "ghunnah"


def test_without_a_second_recogniser_every_flag_stands():
    results = _recitation("نَاالِكِ", "makhraj")
    assert second_opinion.review(None, AUDIO, results) is results
    assert results[0].error_type == "makhraj"


def test_a_failing_second_recogniser_does_not_lose_the_result():
    class Broken:
        def hear(self, clip):
            raise RuntimeError("no")

    results = _recitation("نَاالِكِ", "makhraj")
    second_opinion.review(Broken(), AUDIO, results)
    assert results[0].error_type == "makhraj"


def test_16_bit_and_float_recordings_are_heard_the_same():
    class Keeps:
        def hear(self, clip):
            self.clip = clip
            return _heard("".join(WORDS)), _timed("".join(WORDS))

    ramp = np.linspace(-0.5, 0.5, 4 * SR, dtype=np.float32)
    a, b = Keeps(), Keeps()
    second_opinion.review(a, ramp, _recitation("نَاالِكِ", "makhraj"))
    second_opinion.review(b, (ramp * 32768).astype(np.int16), _recitation("نَاالِكِ", "makhraj"))
    assert b.clip.dtype == np.float32 and np.allclose(a.clip, b.clip, atol=1e-4)


def test_every_ayah_is_heard_again_on_its_own():
    results = [_word(i, w, ayah=ayah, start=3 * (ayah - 4) + i) for ayah in (4, 5, 6)
               for i, w in enumerate(WORDS)]
    # Sound throughout, but for a breath before the ayah and one after it.
    samples = np.random.default_rng(0).normal(0, 0.1, 9 * SR).astype(np.float32)
    for quiet in (2.85, 5.9):
        samples[int((quiet - 0.04) * SR):int((quiet + 0.04) * SR)] = 0
    parts = second_opinion.passages(results, samples)
    assert [[w.ayah_number for w in words] for words, *_ in parts] == [[4] * 3, [5] * 3, [6] * 3]
    _, start, end = parts[1]
    assert start == pytest.approx(2.85, abs=0.03) and end == pytest.approx(5.9, abs=0.03)


def test_an_ayah_too_long_to_hear_at_once_is_cut_up_and_no_word_is_left_out():
    results = [_word(i, WORDS[i % 3], start=float(i)) for i in range(90)]
    parts = second_opinion.passages(results, np.zeros(91 * SR, np.float32))
    assert {w.word_index for words, *_ in parts for w in words} == set(range(90)) and len(parts) <= 5
    assert all(end - start <= second_listener.MAX_SECONDS for _, start, end in parts)


def test_a_word_heard_in_two_passages_is_judged_once():
    results = [_word(i, WORDS[i % 3], start=float(i)) for i in range(40)]
    listener, seen = Listener("مَاالِكُ" + "".join(WORDS[1:])), []
    judge = second_opinion._judge
    second_opinion._judge = lambda word, *a: (seen.append(word.word_index), judge(word, *a))
    try:
        second_opinion.review(listener, np.zeros(41 * SR, np.float32), results)
    finally:
        second_opinion._judge = judge
    assert len(listener.clips) > 1 and sorted(seen) == list(range(40))


def test_words_never_reached_are_neither_heard_nor_judged():
    results = _recitation("نَاالِكِ", "makhraj") + [_word(3, "ءِيياا", recited=False)]
    second_opinion.review(Listener("".join(WORDS)), AUDIO, results)
    assert not results[3].recited and not results[3].correct


def test_the_shipped_weights_are_for_these_features():
    model = second_opinion._verifier()
    assert len(model["weights"]) == len(model["mean"]) == len(model["scale"]) == len(second_opinion.FEATURES)
    assert 0 < model["bar"] < 1


# ── With both real recognisers ───────────────────────────────────────────────

@pytest.fixture(scope="module")
def recognisers():
    listener = second_listener.load()
    if listener is None:
        pytest.skip("second recogniser not installed")
    return PhonemeAnalysisService(), listener


def _qari(surah, ayah):
    path = RECITATIONS / "abdurrahmaan_as_sudais" / f"{surah:03d}{ayah:03d}.mp3"
    if not path.is_file():
        pytest.skip("no reference audio")
    return librosa.load(str(path), sr=SR, mono=True)[0]


def _judge(service, samples, surah, ayah):
    buffer = io.BytesIO()
    sf.write(buffer, samples, SR, format="WAV", subtype="PCM_16")
    return service.analyze_span(buffer.getvalue(), surah, ayah, surah, ayah)


@pytest.mark.parametrize("surah, ayah, word, said, text", [
    (1, 5, 1, "ع", "ء"),       # na'budu
    (1, 6, 1, "ص", "س"),       # as-sirat
    (112, 2, 1, "ص", "س"),     # as-samad
])
def test_a_letter_that_really_differs_from_the_text_survives(recognisers, monkeypatch, surah, ayah, word, said, text):
    """The Qari against a text with one letter changed: a mistake by construction."""
    service, listener = recognisers
    real = service._mapper.words
    changed = lambda s, a: tuple(                                  # noqa: E731
        (d, p.replace(said, text) if i == word else p) for i, (d, p) in enumerate(real(s, a)))
    samples = _qari(surah, ayah)
    assert not any(r.recited and not r.correct for r in second_opinion.review(
        listener, samples, _judge(service, samples, surah, ayah)))

    monkeypatch.setattr(service._mapper, "words", changed)
    service._range_words.cache_clear()
    try:
        results = second_opinion.review(listener, samples, _judge(service, samples, surah, ayah))
    finally:
        monkeypatch.undo()
        service._range_words.cache_clear()
    assert [r.word_index for r in results if r.recited and not r.correct] == [word]
