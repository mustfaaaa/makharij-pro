"""Turns a per-word expected-vs-predicted phoneme diff into a *typed* Tajweed
finding with a human-readable explanation, instead of a bare edit distance.

This is possible because the Quran-Lab phoneme alphabet
(models_cache/quran-lab-zipformer/phoneme_units.json) encodes the Tajweed
features directly into the character stream rather than as separate symbols:

  - elongation (madd)  -> a run of repeated  ا / ۥ / ۦ , run length == madd count
  - ghunnah            -> a run of 3+ repeated  م / ن
  - shaddah            -> a consonant written twice ( رر , لل , تت , ... )
  - ikhfa              -> the dedicated  ں  (noon) /  ۾  (meem) symbols
  - idgham             -> the next word's first letter doubled, or  ييي / ووو
  - qalqalah           -> the  ڇ  marker

So collapsing both strings into (character, repeat-count) runs and diffing the
runs recovers *which* rule was broken, not just that something differed.

Tolerances: the recognizer's own documented phoneme error rate is ~3.65% on
real audio, and its resolution on madd/ghunnah run-lengths is coarser than
that -- measured directly here, it transcribes Abdurrahmaan As-Sudais's
ٱلرَّحِيمِ as ررَحِۦۦم (2 counts) where the reference sequence says
ررَحِۦۦۦۦم (4 counts). Flagging that would tell a user that a professional
Qari made a mistake, so the length thresholds below are deliberately loose:
they fire on a *dropped* or *grossly* wrong elongation, not on the recognizer's
own +/-2 count jitter. False negatives are recoverable here; false positives
destroy the user's trust in every other verdict on the screen.
"""
import os
import re
from dataclasses import dataclass

import numpy as np

# Vowel-lengthening carriers. A run of N of these means "held for N counts".
ELONGATION_CHARS = frozenset("اۥۦ")
# Nasalized letters. A run of 3+ is the ghunnah hum; a run of exactly 2 is a
# plain shaddah on that letter, handled by the shaddah branch instead.
NASAL_CHARS = frozenset("من")
# Dedicated ikhfa markers (noon / meem hidden into the following letter).
IKHFA_CHARS = frozenset("ں۾")
# The plain letter an ikhfa becomes when it is not made: a hidden noon said as
# a clear noon, a hidden meem said as a clear meem. Nothing else counts. A
# hidden noon heard as a meem is a different letter, not an unmade ikhfa --
# measured, that is what a garbled كُلٌّۭ فِي (كُللُهُم) aligns to. And ۾ stands
# for both ikhfa shafawi (a meem) and iqlab (a noon turned into a hidden
# meem), which the phoneme alphabet does not tell apart, so a clear noon in its
# place is left as the makhraj finding it always was rather than guessed at.
IKHFA_PLAIN_FORMS = {"ں": frozenset("ن"), "۾": frozenset("م")}
# Marks that ride on a letter rather than being letters themselves. A diff in
# these alone is below the recognizer's reliable resolution, so it never flags
# a word on its own.
MARK_CHARS = frozenset("َُؙِ۪ۜڇـ")

# See the module docstring: these are recognizer-jitter guards, not Tajweed
# leniency. A madd is only called wrong when it is off by more than this many
# counts, or when it was essentially not held at all.
MADD_COUNT_TOLERANCE = 2
MADD_DROPPED_MAX = 1       # <=1 count heard where >=4 were required == not held
GHUNNAH_COUNT_TOLERANCE = 2
GHUNNAH_DROPPED_MAX = 1

# For Ghunnah, the production scorer may also consider the next-narrower band
# when token timestamps independently support the same duration error. The
# plain classifier keeps the conservative tolerances above for callers that
# have no acoustic timing evidence (offline tools, tests, corpus inspection).
# Madd run counts are demonstrably unreliable on soft word endings: known-good
# learner clips often decode 4 reference carriers as 2 even when the hold is
# present. Keep Madd's existing bar; timestamps alone cannot safely lower it.
TIMESTAMP_BACKED_MADD_TOLERANCE = MADD_COUNT_TOLERANCE
TIMESTAMP_BACKED_GHUNNAH_TOLERANCE = 0

# Error type ids -- these are the strings the Flutter client maps to its
# TajweedErrorType enum, so they must stay in sync with
# frontend/lib/models/tajweed_error.dart.
MADD = "madd"
GHUNNAH = "ghunnah"
IKHFA = "ikhfa"
IDGHAM = "idgham"
SHADDAH = "shaddah"
MAKHRAJ = "makhraj"
HARAKAT = "harakat"        # a zabar, zer or pesh said as another; see second_opinion.py
SKIPPED = "skipped"
# The rules that ask for a nasal hum.
HUMS = frozenset({GHUNNAH, IKHFA, IDGHAM})

# A word written with a shaddah on its very first letter (مِّن, رَّبِّهِمْ) takes in the
# noon, tanween or meem that the word before it ends in: idgham.
_MERGED = re.compile("^[ء-ي][\u064b-\u0650]*\u0651")


def takes_in_the_word_before(display_word: str, first: str, counts: int) -> bool:
    """Does this word begin with an idgham? [first]: its first sound, [counts] long.

    A noon merged into ي or و keeps its hum and is written without a shaddah
    (مَن يَقُولُ), but no other ي or و is three counts long.
    """
    return counts >= 2 and (first in "يو" and counts >= 3 or bool(_MERGED.match(display_word)))


# Which finding gets to speak for the word when several fire at once. A named
# rule the user can actually go and practise beats a generic "that letter was
# off", so the specific rules rank above MAKHRAJ.
SEVERITY_ORDER = (SKIPPED, HARAKAT, MADD, IDGHAM, IKHFA, GHUNNAH, SHADDAH, MAKHRAJ)
MAX_REPORTED_FINDINGS = 2
# Past this many findings the word wasn't "mispronounced in one way", it just
# didn't match -- listing every letter reads as noise and isn't actionable.
GARBLED_FINDING_COUNT = 4

# How many generic articulation findings a word needs before it is called a
# makhraj mistake.
#
# MADD / GHUNNAH / SHADDAH / SKIPPED each measure a specific, named quantity, so
# one of them is evidence on its own. MAKHRAJ is the catch-all for "these
# letters did not match", which is also where the recognizer's own error lands:
# on 773 labelled learner recordings it accounted for 168 of the 249 wrongly
# flagged words.
#
# Left at 1 after being fitted properly (ml/eval/calibrate_thresholds.py,
# speaker-split, 54 settings). Raising it does cut false accusations, but buys
# them at close to 1:1 in missed mistakes, and separation gets *worse* --
# measured on the held-out split:
#
#     1  ->  46.6% false positives, 74.6% detection, 64.0% balanced
#     2  ->  28.1% false positives, 52.0% detection, 62.0% balanced
#     3  ->  23.6% false positives, 36.4% detection, 56.4% balanced
#
# So this constant is not what is limiting the detector, and no value of it
# rescues a 46% false-accusation rate on learner voices. That needs a
# recognizer that holds up on those voices -- see ml/eval/README.md.
MAKHRAJ_MIN_FINDINGS = 1

# The glottal stop that opens a recitation (ٱلْحَمْدُ said from a stop is ءَلحَمدُ)
# is the first sound in the recording, and the decoder lost it on 46 of 171
# correctly recited learner clips that start with one. Missing it was reported
# as a makhraj mistake on the first word -- an accusation the learner cannot act
# on, because they did say it. So a missing opening ء on the recitation's first
# word is not reported; everything else about that word still is, and a ء
# anywhere else is judged as before.
#
# Measured (ml/notebooks/12_onset_experiment.ipynb, 773 labelled learner clips;
# results/onset_experiment_summary.json):
#
#                 false alarms   caught   1:2 flagged   1:3 flagged
#     off            40.2%       72.9%       71.4%         72.2%
#     on             36.5%       71.0%       53.6%         55.6%
#
# Balanced accuracy 66.4% -> 67.3%. Caveat: measured on the same clips the
# problem was found on (a yes/no switch, not a fitted threshold). The
# environment variable is kept so the harness can measure it off.
ONSET_HAMZA = "ء"
ONSET_HAMZA_TOLERANT = os.environ.get("MAKHARIJ_ONSET_HAMZA_TOLERANT", "1") == "1"


@dataclass
class Finding:
    error_type: str
    explanation: str
    # True only for a borderline duration finding that must be discarded unless
    # token timestamps independently point in the same direction.
    needs_duration_confirmation: bool = False


def runs(s: str) -> list[tuple[str, int]]:
    """Collapse a phoneme string into (character, repeat-count) runs."""
    out: list[tuple[str, int]] = []
    for ch in s:
        if out and out[-1][0] == ch:
            out[-1] = (ch, out[-1][1] + 1)
        else:
            out.append((ch, 1))
    return out


# From here on [distances] is quicker than the plain loop.
_MANY_CELLS = 2000


def distances(a, b) -> list[memoryview]:
    """[align]'s table, a row at a time: the same numbers, some 30 times sooner
    for the minutes of recitation the final analysis aligns at once."""
    ids: dict = {}
    first = [ids.setdefault(x, len(ids)) for x in a]
    second = np.array([ids.setdefault(x, len(ids)) for x in b])
    steps = np.arange(len(b) + 1, dtype=np.int32)
    table = np.empty((len(a) + 1, len(b) + 1), dtype=np.int32)
    table[0] = steps
    for i, x in enumerate(first, 1):
        row = table[i - 1] + 1
        row[1:] = np.minimum(row[1:], table[i - 1, :-1] + (second != x))
        table[i] = np.minimum.accumulate(row - steps) + steps
    return [memoryview(row) for row in table]


def align(a, b) -> tuple[int, list[tuple[int | None, int | None]]]:
    """Levenshtein DP with backtrace over any two sequences (str or list).

    Returns (distance, pairs) where each pair is (index_in_a | None,
    index_in_b | None) in left-to-right order: a match/substitution pairs two
    indices, a deletion (extra element in `a`) has None on the b side, and an
    insertion (element of `b` missing from `a`) has None on the a side.
    """
    n, m = len(a), len(b)
    if n * m > _MANY_CELLS:
        dp = distances(a, b)
    else:
        dp = [[0] * (m + 1) for _ in range(n + 1)]
        for i in range(n + 1):
            dp[i][0] = i
        for j in range(m + 1):
            dp[0][j] = j
        for i in range(1, n + 1):
            ai = a[i - 1]
            row, prev = dp[i], dp[i - 1]
            for j in range(1, m + 1):
                if ai == b[j - 1]:
                    row[j] = prev[j - 1]
                else:
                    row[j] = 1 + min(prev[j], row[j - 1], prev[j - 1])

    i, j = n, m
    pairs: list[tuple[int | None, int | None]] = []
    while i > 0 or j > 0:
        if i > 0 and j > 0 and a[i - 1] == b[j - 1] and dp[i][j] == dp[i - 1][j - 1]:
            pairs.append((i - 1, j - 1)); i -= 1; j -= 1
        elif i > 0 and j > 0 and dp[i][j] == dp[i - 1][j - 1] + 1:
            pairs.append((i - 1, j - 1)); i -= 1; j -= 1  # substitution
        elif i > 0 and dp[i][j] == dp[i - 1][j] + 1:
            pairs.append((i - 1, None)); i -= 1           # deletion (extra predicted)
        else:
            pairs.append((None, j - 1)); j -= 1           # insertion (missing predicted)
    pairs.reverse()
    return dp[n][m], pairs


def _kind(ch: str, count: int) -> str:
    if ch in ELONGATION_CHARS:
        return MADD
    if ch in NASAL_CHARS and count >= 3:
        return GHUNNAH
    if ch in IKHFA_CHARS:
        return IKHFA
    if count >= 2:
        return SHADDAH
    return MAKHRAJ


def _added_hums(expected: list[tuple[str, int]], heard: list[tuple[str, int]],
                pairs: list[tuple[int | None, int | None]]) -> dict[int, int]:
    """Hums heard on a noon or meem that has none: a single one with no vowel of its own
    (عَذَابٌ أَلِيمٌ). Position in [heard] -> position in [expected].

    Never written down so in 633 such places that Qaris recited (ml/eval/README.md)."""
    clear = {i for i, (letter, counts) in enumerate(expected) if letter in NASAL_CHARS and counts == 1 and (
        i + 1 == len(expected) or expected[i + 1][0] not in MARK_CHARS | ELONGATION_CHARS)}
    out = {}
    for at, (p, e) in enumerate(pairs):
        if p is None or not (heard[p][0] in IKHFA_CHARS or heard[p][0] in NASAL_CHARS and heard[p][1] >= 3):
            continue
        # The hum may stand beside the noon instead of in its place: عَذَابُمممن.
        near = [e] if e is not None else [x for _, x in pairs[max(0, at - 2):at + 3]]
        belongs = next((x for x in near if x in clear), None)
        if belongs is not None:
            out[p] = belongs
    return out


def hums_too_much(expected: str, predicted: str) -> bool:
    """Was a noon or meem of this word written with a ghunnah it does not have?"""
    meant, heard = runs(expected), runs(predicted)
    return bool(_added_hums(meant, heard, align(heard, meant)[1]))


def _not_merged(display_word: str, letter: str) -> str:
    hum = "" if letter in "لر" else ", with a nasal hum of about two counts"
    return (f"At the start of “{display_word}”, the end of the word before should merge into "
            f"“{letter}” (idgham){hum}. That didn’t come through — listen back.")


def classify(display_word: str, expected: str, predicted: str, *,
             include_duration_candidates: bool = False,
             opens_recitation: bool = False) -> list[Finding]:
    """Diff one word's expected vs. predicted phonemes into typed findings.

    An empty `predicted` means the word was not heard at all. Returns [] when
    nothing exceeded the tolerances above -- i.e. the word counts as correct.

    `opens_recitation`: this is the first word the user recited. With
    ONSET_HAMZA_TOLERANT on, a missing *opening* ء on that word alone is not
    reported (see the constant).
    """
    if not expected:
        return []
    if not predicted.strip():
        return [Finding(SKIPPED, f"“{display_word}” wasn’t picked up at all — did you recite it?")]

    # FLOW-RECITE 16 [AI]: Yahan ghalti ka naam rakha jata hai: madd, ghunnah, shaddah, makhraj ya
    #   skipped.
    #   Madd ki misaal: 4 counts chahiye the, 1 suna, to neeche MADD ki Finding banti hai.
    #   Agla: 17, sessions.py
    exp_runs, pred_runs = runs(expected), runs(predicted)
    _dist, pairs = align(pred_runs, exp_runs)

    findings: list[Finding] = []
    added_hums = _added_hums(exp_runs, pred_runs, pairs)
    for pi, ei in pairs:
        p_ch, p_n = pred_runs[pi] if pi is not None else (None, 0)
        e_ch, e_n = exp_runs[ei] if ei is not None else (None, 0)

        if pi in added_hums:
            findings.append(Finding(
                GHUNNAH,
                f"The “{exp_runs[added_hums[pi]][0]}” in “{display_word}” is said clearly here, with no "
                f"ghunnah (izhar). A nasal hum came through — listen back.",
            ))
            continue

        if ei is None:
            # Extra sound the reference does not have. Repeats and hesitations
            # are common and harmless; only an added full letter is worth saying.
            if p_ch not in MARK_CHARS and p_ch not in ELONGATION_CHARS and p_n >= 2:
                findings.append(Finding(
                    MAKHRAJ,
                    f"An extra “{p_ch}” sound came through in “{display_word}” — "
                    f"listen back and check.",
                ))
            continue

        kind = _kind(e_ch, e_n)
        merged = ei == 0 and kind in (GHUNNAH, SHADDAH) and takes_in_the_word_before(display_word, e_ch, e_n)

        if p_ch is None:
            # Expected run heard nowhere.
            if (ONSET_HAMZA_TOLERANT and opens_recitation and ei == 0
                    and e_ch == ONSET_HAMZA):
                continue
            if kind == MADD:
                findings.append(Finding(
                    MADD,
                    f"“{display_word}” expects about {e_n} counts of elongation (madd). "
                    f"None came through — listen back and compare.",
                ))
            elif merged:
                findings.append(Finding(IDGHAM, _not_merged(display_word, e_ch)))
            elif kind == GHUNNAH:
                findings.append(Finding(
                    GHUNNAH,
                    f"“{display_word}” expects a nasal hum (ghunnah) of about two counts. "
                    f"It didn’t come through — listen back.",
                ))
            elif kind == SHADDAH:
                findings.append(Finding(
                    SHADDAH,
                    f"The “{e_ch}” in “{display_word}” should sound doubled (shaddah). "
                    f"It didn’t come through that way — listen back.",
                ))
            elif kind == IKHFA:
                findings.append(Finding(
                    IKHFA,
                    f"“{display_word}” expects an ikhfa — the noon/meem hidden into the next "
                    f"letter with a nasal hum. That didn’t come through — listen back.",
                ))
            elif e_ch not in MARK_CHARS:
                findings.append(Finding(
                    MAKHRAJ,
                    f"The “{e_ch}” in “{display_word}” didn’t come through — "
                    f"listen back and check.",
                ))
            continue

        if p_ch != e_ch:
            # Different letter heard. A difference involving only diacritic
            # marks is below the recognizer's reliable resolution -- never flag
            # a word on that alone.
            if e_ch in MARK_CHARS or p_ch in MARK_CHARS:
                continue
            if p_ch in IKHFA_PLAIN_FORMS.get(e_ch, ()):
                # An ikhfa pronounced as a plain, clear noon or meem. That is
                # the ikhfa itself not being made -- the same rule as the ikhfa
                # heard nowhere above -- not a letter from the wrong makhraj.
                findings.append(Finding(
                    IKHFA,
                    f"“{display_word}” expects an ikhfa — the noon/meem hidden into the next "
                    f"letter with a nasal hum. It came through as a clear “{p_ch}” instead — "
                    f"listen back.",
                ))
                continue
            findings.append(Finding(
                MAKHRAJ,
                f"In “{display_word}”, “{e_ch}” sounded closer to “{p_ch}” — listen back "
                f"and check its articulation point (makhraj).",
            ))
            continue

        # Same character, different hold length.
        if p_n == e_n:
            continue
        if kind == MADD:
            dropped = p_n < e_n and e_n >= 4 and p_n <= MADD_DROPPED_MAX
            difference = abs(p_n - e_n)
            confirmed_by_count = dropped or difference > MADD_COUNT_TOLERANCE
            timestamp_candidate = (
                include_duration_candidates
                and difference > TIMESTAMP_BACKED_MADD_TOLERANCE
            )
            if confirmed_by_count or timestamp_candidate:
                findings.append(Finding(
                    MADD,
                    f"“{display_word}” expects about {e_n} counts of elongation (madd). "
                    f"About {p_n} came through — listen back and compare.",
                    needs_duration_confirmation=not confirmed_by_count,
                ))
        elif kind == GHUNNAH:
            difference = abs(p_n - e_n)
            confirmed_by_count = (
                p_n <= GHUNNAH_DROPPED_MAX
                or difference > GHUNNAH_COUNT_TOLERANCE
            )
            timestamp_candidate = (
                include_duration_candidates
                and difference > TIMESTAMP_BACKED_GHUNNAH_TOLERANCE
            )
            if confirmed_by_count or timestamp_candidate:
                findings.append(Finding(
                    IDGHAM if merged else GHUNNAH,
                    _not_merged(display_word, e_ch) if merged else
                    f"The nasal hum (ghunnah) on “{e_ch}” in “{display_word}” sounded "
                    f"{'longer' if p_n > e_n else 'shorter'} than the two counts expected — listen back.",
                    needs_duration_confirmation=not confirmed_by_count,
                ))
        elif kind == SHADDAH and p_n < e_n and not (e_n >= 3 and p_n >= 2):
            # (ي or و merged with its hum is written three times; two is the recogniser's jitter.)
            findings.append(Finding(
                IDGHAM if merged else SHADDAH,
                _not_merged(display_word, e_ch) if merged else
                f"The “{e_ch}” in “{display_word}” should sound doubled (shaddah) — that "
                f"didn’t come through clearly. Listen back.",
            ))

    return findings


def summarize(display_word: str, findings: list[Finding]) -> Finding | None:
    """Reduce a word's findings to the one verdict shown to the user.

    Returns None when the word is correct.
    """
    if not findings:
        return None
    # A word explained only by generic letter mismatches needs enough of them
    # to outweigh recognizer noise; a named rule always speaks for itself.
    if all(f.error_type == MAKHRAJ for f in findings) and len(findings) < MAKHRAJ_MIN_FINDINGS:
        return None
    named = [f for f in findings if f.error_type in {MADD, SHADDAH} | HUMS]
    named_types = {f.error_type for f in named}
    if len(findings) >= GARBLED_FINDING_COUNT and len(named_types) != 1:
        return Finding(
            MAKHRAJ,
            f"Most of “{display_word}” didn’t match what was expected — listen back, "
            f"then try it again slowly.",
        )
    ranked = sorted(findings, key=lambda f: SEVERITY_ORDER.index(f.error_type)
                    if f.error_type in SEVERITY_ORDER else len(SEVERITY_ORDER))
    kept = ranked[:MAX_REPORTED_FINDINGS]
    return Finding(
        kept[0].error_type,
        " ".join(f.explanation for f in kept),
        needs_duration_confirmation=kept[0].needs_duration_confirmation,
    )
