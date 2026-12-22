"""Unit tests for tajweed_diff -- the phoneme-run classifier that decides
*which* Tajweed rule a word broke, and whether it broke one at all.

These need no model weights and no audio: they pin the tolerance behaviour
that keeps a professional Qari's recitation from being reported as full of
mistakes, which is the failure mode that makes every other verdict on the
results screen untrustworthy.
"""
import sys

import pytest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app import tajweed_diff
from app.tajweed_diff import classify, summarize


def _types(findings):
    return [f.error_type for f in findings]


def test_identical_phonemes_produce_no_findings():
    assert classify("بِسْمِ", "بِسمِ", "بِسمِ") == []


def test_recognizer_madd_jitter_is_tolerated():
    # Measured on real audio: the recognizer transcribes Abdurrahmaan
    # As-Sudais's ٱلرَّحِيمِ with a 2-count madd where the reference sequence
    # says 4. Flagging that tells the user a Qari made a mistake.
    assert classify("ٱلرَّحِيمِ", "ررَحِۦۦۦۦم", "ررَحِۦۦم") == []


def test_dropped_madd_is_flagged_as_madd():
    findings = classify("ٱلرَّحِيمِ", "ررَحِۦۦۦۦم", "ررَحِم")
    assert tajweed_diff.MADD in _types(findings)


def test_grossly_wrong_madd_length_is_flagged():
    # 6 counts required, 1 held -- well past the recognizer's jitter band.
    findings = classify("وَلَا", "وَلَااااااا", "وَلَا")
    assert tajweed_diff.MADD in _types(findings)


def test_unpronounced_shaddah_is_flagged_as_shaddah():
    findings = classify("رَبِّ", "رَببِ", "رَبِ")
    assert tajweed_diff.SHADDAH in _types(findings)


def test_shortened_ghunnah_is_flagged_as_ghunnah():
    findings = classify("إِنَّ", "ءِننن", "ءِن")
    assert tajweed_diff.GHUNNAH in _types(findings)


def test_moderate_ghunnah_shortening_becomes_a_timestamp_candidate():
    findings = classify(
        "إِنَّ",
        "ءِننن",
        "ءِنن",
        include_duration_candidates=True,
    )
    assert _types(findings) == [tajweed_diff.GHUNNAH]
    assert findings[0].needs_duration_confirmation is True


def test_substituted_letter_is_flagged_as_makhraj():
    findings = classify("صِرَٰطَ", "صِرَااطَ", "سِرَااطَ")
    assert tajweed_diff.MAKHRAJ in _types(findings)


# Ikhfa: the noon/meem hidden into the next letter (ں / ۾ in the phoneme
# alphabet). Whether it is missing or said as a plain letter, it is the ikhfa
# that was not made -- reported under its own name, never as a makhraj mistake.

def test_ikhfa_heard_nowhere_is_flagged_as_ikhfa():
    findings = classify("مِن", "مِںںں", "مِ")
    assert _types(findings) == [tajweed_diff.IKHFA]


def test_ikhfa_said_as_a_plain_noon_is_flagged_as_ikhfa():
    # Measured on learner audio: مِن before ش read back as مِن, not مِںںں.
    findings = classify("مِن", "مِںںں", "مِن")
    assert _types(findings) == [tajweed_diff.IKHFA]
    assert "ikhfa" in findings[0].explanation and "“ن”" in findings[0].explanation


def test_ikhfa_said_as_a_plain_meem_is_flagged_as_ikhfa():
    # ۾ is a meem hidden before ب (iqlab here: نۢب), said as a clear meem.
    findings = classify("لَيُنۢبَذَنَّ", "لَيُ۾۾۾بَذَننننَ", "لَيُمبَذَننننَ")
    assert _types(findings) == [tajweed_diff.IKHFA]


def test_a_hidden_meem_heard_as_a_noon_stays_makhraj():
    # ۾ is both ikhfa shafawi (a meem) and iqlab (a noon made a hidden meem);
    # the alphabet cannot say which, so a clear noon there is not guessed to be
    # an unmade ikhfa.
    assert _types(classify("لَيُنۢبَذَنَّ", "لَيُ۾۾۾بَذَننننَ", "لَيُنبَذَننننَ")) == [tajweed_diff.MAKHRAJ]


def test_a_hidden_noon_heard_as_a_meem_stays_makhraj():
    # Measured on professional recitation: كُلٌّۭ فِي read back garbled as
    # كُللُهُم, which aligns the hidden noon onto the م of هُم. That is not an
    # ikhfa said plainly, and must not be explained as one.
    assert _types(classify("كُلٌّۭ", "كُللُںںں", "كُللُهُم")) == [tajweed_diff.MAKHRAJ]


def test_ikhfa_made_as_expected_is_not_flagged():
    assert classify("مِن", "مِںںں", "مِںںں") == []


# The whole decision table, one row per case: which category a word with this
# one difference is reported under.
DECISION_TABLE = [
    # (word, expected, heard, category or None for "not flagged")
    ("مِن", "مِںںں", "مِں", None),                        # ikhfa made (length is not judged)
    ("مِن", "مِںںں", "مِ", tajweed_diff.IKHFA),          # ikhfa noon heard nowhere
    ("مِن", "مِںںں", "مِن", tajweed_diff.IKHFA),         # ikhfa noon -> plain noon
    ("أَم بِ", "ءَ۾۾۾بِ", "ءَمبِ", tajweed_diff.IKHFA),   # ikhfa meem -> plain meem
    ("أَم بِ", "ءَ۾۾۾بِ", "ءَبِ", tajweed_diff.IKHFA),    # ikhfa meem heard nowhere
    ("مِن", "مِںںں", "مِم", tajweed_diff.MAKHRAJ),         # ikhfa noon -> meem: another letter
    ("مِن", "مِںںں", "مِل", tajweed_diff.MAKHRAJ),         # ikhfa -> unrelated letter
    ("أَم بِ", "ءَ۾۾۾بِ", "ءَنبِ", tajweed_diff.MAKHRAJ),   # ikhfa meem -> noon: not guessed
    ("أَم بِ", "ءَ۾۾۾بِ", "ءَلبِ", tajweed_diff.MAKHRAJ),   # ikhfa meem -> unrelated letter
    ("نَعْبُدُ", "نَعبُدُ", "مَعبُدُ", tajweed_diff.MAKHRAJ),  # normal noon -> meem
    ("نَعْبُدُ", "نَعبُدُ", "لَعبُدُ", tajweed_diff.MAKHRAJ),  # normal noon -> other letter
    ("مَلِكِ", "مَلِكِ", "نَلِكِ", tajweed_diff.MAKHRAJ),    # normal meem -> noon
    ("مَلِكِ", "مَلِكِ", "بَلِكِ", tajweed_diff.MAKHRAJ),    # normal meem -> other letter
]


@pytest.mark.parametrize("word,expected,heard,category", DECISION_TABLE)
def test_ikhfa_decision_table(word, expected, heard, category):
    types = _types(classify(word, expected, heard))
    assert types == ([category] if category else [])


def test_a_garbled_word_with_one_clear_named_rule_keeps_that_rule():
    # A noisy word can contain several generic differences, but when all named
    # evidence agrees on one actionable rule it should not be buried under the
    # Makhraj catch-all.
    findings = classify("ٱلْإِنسَٰنَ", "لءِںںںسَاانَ", "رءِنكُتَ")
    summary = summarize("ٱلْإِنسَٰنَ", findings)
    assert tajweed_diff.IKHFA in _types(findings)
    assert len(findings) >= tajweed_diff.GARBLED_FINDING_COUNT
    assert summary.error_type == tajweed_diff.IKHFA


def test_other_letter_substitutions_are_still_makhraj():
    # The ikhfa branch only claims a plain noon/meem in place of an ikhfa.
    assert _types(classify("مِن", "مِںںں", "مِل")) == [tajweed_diff.MAKHRAJ]
    assert _types(classify("صِرَٰطَ", "صِرَااطَ", "سِرَااطَ")) == [tajweed_diff.MAKHRAJ]
    assert _types(classify("نَعْبُدُ", "نَعبُدُ", "مَعبُدُ")) == [tajweed_diff.MAKHRAJ]


def test_word_never_heard_is_reported_as_skipped():
    findings = classify("مَـٰلِكِ", "مَاالِكِ", "")
    assert _types(findings) == [tajweed_diff.SKIPPED]


def test_diacritic_only_difference_does_not_flag_a_word():
    # Harakat differences are below the recognizer's reliable resolution.
    assert classify("نَعْبُدُ", "نَعبُدُ", "نُعبُدُ") == []


def test_summarize_returns_none_for_a_correct_word():
    assert summarize("بِسْمِ", []) is None


def test_summarize_prefers_the_named_rule_over_a_generic_makhraj():
    findings = [
        tajweed_diff.Finding(tajweed_diff.MAKHRAJ, "generic"),
        tajweed_diff.Finding(tajweed_diff.MADD, "specific"),
    ]
    assert summarize("word", findings).error_type == tajweed_diff.MADD


def test_summarize_collapses_a_garbled_word_instead_of_listing_every_letter():
    findings = [tajweed_diff.Finding(tajweed_diff.MAKHRAJ, f"letter {i}") for i in range(5)]
    summary = summarize("نَسْتَعِينُ", findings)
    assert "letter 0" not in summary.explanation
    assert "نَسْتَعِينُ" in summary.explanation


def test_summarize_reports_at_most_two_findings():
    findings = [
        tajweed_diff.Finding(tajweed_diff.MADD, "one."),
        tajweed_diff.Finding(tajweed_diff.SHADDAH, "two."),
        tajweed_diff.Finding(tajweed_diff.MAKHRAJ, "three."),
    ]
    assert summarize("word", findings).explanation == "one. two."


# --- Onset hamza experiment (ONSET_HAMZA_TOLERANT) ---------------------------

def test_lost_onset_hamza_is_makhraj_when_tolerance_off(monkeypatch):
    monkeypatch.setattr(tajweed_diff, "ONSET_HAMZA_TOLERANT", False)
    assert _types(classify("ٱلْحَمْدُ", "ءَلحَمدُ", "لحَمدُ", opens_recitation=True)) == ["makhraj"]


def test_lost_onset_hamza_ignored_on_first_word_when_tolerant(monkeypatch):
    monkeypatch.setattr(tajweed_diff, "ONSET_HAMZA_TOLERANT", True)
    assert classify("ٱلْحَمْدُ", "ءَلحَمدُ", "لحَمدُ", opens_recitation=True) == []


def test_onset_tolerance_only_applies_to_the_first_word(monkeypatch):
    monkeypatch.setattr(tajweed_diff, "ONSET_HAMZA_TOLERANT", True)
    assert _types(classify("ٱلْحَمْدُ", "ءَلحَمدُ", "لحَمدُ", opens_recitation=False)) == ["makhraj"]


def test_onset_tolerance_still_reports_other_errors_in_that_word(monkeypatch):
    monkeypatch.setattr(tajweed_diff, "ONSET_HAMZA_TOLERANT", True)
    # Opening ء lost AND ح heard as ه: the ه is still a makhraj finding.
    assert "makhraj" in _types(classify("ٱلْحَمْدُ", "ءَلحَمدُ", "لهَمدُ", opens_recitation=True))


def test_onset_tolerance_ignores_a_hamza_that_is_not_opening(monkeypatch):
    monkeypatch.setattr(tajweed_diff, "ONSET_HAMZA_TOLERANT", True)
    # A ء inside the word is not the recording's onset: still judged.
    assert _types(classify("سَأَلَ", "سَءَلَ", "سَلَ", opens_recitation=True)) == ["makhraj"]


# Idgham: the noon or tanween before taken into this word's first letter. It is
# written as a doubled first letter, or as ييي / ووو, and has its own name.
@pytest.mark.parametrize("word, expected, heard, category", [
    ("يَقُولُ", "يييَقُۥۥلُ", "يَقُۥۥلُ", tajweed_diff.IDGHAM),        # مَن يَقُولُ
    ("يَقُولُ", "يييَقُۥۥلُ", "ييَقُۥۥلُ", None),                       # the recogniser's own jitter
    ("وَلَهُمْ", "وووَلَهُم", "وَلَهُم", tajweed_diff.IDGHAM),
    ("مِّن", "ممممِ", "مِ", tajweed_diff.IDGHAM),
    ("رَّبِّهِمْ", "ررَببِهِم", "رَببِهِم", tajweed_diff.IDGHAM),
    ("رَّبِّهِمْ", "ررَببِهِم", "ررَبِهِم", tajweed_diff.SHADDAH),       # its other shaddah is its own
    ("إِنَّ", "ءِننننَ", "ءِنَ", tajweed_diff.GHUNNAH),
    ("ٱلنَّاسِ", "ننننَااسِ", "نَااسِ", tajweed_diff.GHUNNAH),          # al- merged: part of the word
    ("ٱلرَّحِيمِ", "ررَحِۦۦم", "رَحِۦۦم", tajweed_diff.SHADDAH),
])
def test_idgham_is_told_from_ghunnah_and_shaddah(word, expected, heard, category):
    findings = classify(word, expected, heard)
    assert _types(findings) == ([category] if category else [])
    assert category != tajweed_diff.IDGHAM or "idgham" in findings[0].explanation


@pytest.mark.parametrize("word, expected, heard", [
    ("وَلَهُمْ", "وووَلَهُم", "وووَلَهُممممُ"),          # as one was written for a learner who hummed it on purpose
    ("عَذَابٌ", "عَذَاابُن", "عَذَاابُںںں"),
    ("عَذَابٌ", "عَذَاابُن", "عَذَاابُممممُن"),
    ("أَنْعَمْتَ", "ءَنعَمتَ", "ءَںںںعَمتَ"),
])
def test_a_hum_on_a_noon_or_meem_that_has_none_is_a_ghunnah_mistake(word, expected, heard):
    findings = tajweed_diff.classify(word, expected, heard)
    assert [f.error_type for f in findings] == [tajweed_diff.GHUNNAH]
    assert "no ghunnah (izhar)" in findings[0].explanation and tajweed_diff.hums_too_much(expected, heard)


@pytest.mark.parametrize("word, expected, heard", [
    ("عَذَابٌ", "عَذَاابُن", "عَذَاابُن"),
    ("إِنَّمَا", "ءِننننَمَاا", "ءِنَمَاا"),              # too little hum, not too much
    ("مَن", "مَںںں", "ممممَںںں"),                      # a meem with its vowel
])
def test_no_added_hum_is_seen_elsewhere(word, expected, heard):
    assert not tajweed_diff.hums_too_much(expected, heard)
    assert not any("izhar" in f.explanation for f in tajweed_diff.classify(word, expected, heard))
