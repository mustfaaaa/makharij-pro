"""Was a sound held as long as Tajweed asks?

A recogniser writes what the text leads it to expect. Of 41 learners who, by
experts' ears, did not hold the ghunnah of إِنَّكَ, the main one wrote a full one
for 34; and it gave 100% to a learner who had cut madds short on purpose. So the
length is measured here instead of read from a transcript: the second recogniser
gives every sound a time, and a hold is counted in lengths of this reciter's
ordinary letters, so that a fast recitation is judged like a slow one.

    ghunnah    a doubled noon or meem
    ikhfa      a hidden noon or meem (iqlab included)
    idgham     a noon or tanween merged into the next word's ي و م ن, held with its hum
    merged     ... into its ل or ر, doubled without a hum
    shaddah    any other doubled letter
    madd       before a hamza in the same word (جَآءَ)
    lazim      before a doubled letter (ٱلضَّآلِّينَ), and in the letters some surahs open with: six counts
    ahead      before a hamza in the *next* word (لَنَآ إِنَّكَ). Four or five counts in the
               reading this mushaf follows, two in others that Qaris also recite, so
               the learner is told that and never loses score for it
    natural    two counts, and not many more
    clear      a noon, tanween or meem that no rule hums: before a throat letter
               (عَذَابٌ أَلِيمٌ), or a meem before anything but م and ب. Said at once, it is
               called izhar; drawn out, it is a ghunnah that does not belong there

Too short means shorter than nearly every hold that was right: those of learners
experts passed, and of professional Qaris on many ayat (ml/eval/measure_held_sounds.py). ml/eval/spliced_mistakes.py cuts the sounds of correct
recitations short and tells how many of those are noticed.
"""
from __future__ import annotations

import re
from dataclasses import dataclass

import numpy as np

from . import tajweed_diff
from .analysis_metadata import ANALYSIS_VERSION

VERSION = "held-sound-v2"
FRAME_SEC = 0.02                                  # of the second recogniser
# The shortest hold that passes, in lengths of the reciter's ordinary letters.
# measure_held_sounds.py tells how many holds known to be right are shorter.
AT_LEAST = {"ghunnah": 2.3, "ikhfa": 2.5, "idgham": 2.3, "merged": 1.2, "shaddah": 1.2,
            "madd": 3.5, "lazim": 5.0, "ahead": 3.5, "natural": 1.25}
# Where the first recogniser missed the length as well, this much is short too.
AT_LEAST_IF_BOTH = {"shaddah": 1.4, "merged": 1.4, "natural": 1.6}
NATURAL_AT_MOST = 4.0
# The longest a clear noon or meem may last. ml/eval/measure_clear_noons.py tells how
# many of those known to be right last longer.
CLEAR_AT_MOST = 3.0
CLEAR_AT_MOST_IF_BOTH = 2.2          # where the first recogniser wrote a hum as well
# A reciter may stop on a meem and breathe, and a mosque's echo fills the pause. A hum
# stays about as loud as it began, and the next letter follows it within so many
# ordinary letters: more for a noon, since stopping on a tanween drops it. Where the
# recogniser wrote a held sound, it was one; and a long meem that it wrote only once was
# a stop, for Qaris reciting thirty ayat, and not a hum.
HUM_DROPS_DB = 9.0
STOP_LETTERS = {"ن": 2.5, "م": 1.5}
HUM_WRITTEN = 3
ERROR_TYPES = {"ghunnah": tajweed_diff.GHUNNAH, "ikhfa": tajweed_diff.IKHFA, "idgham": tajweed_diff.IDGHAM,
               "merged": tajweed_diff.IDGHAM, "shaddah": tajweed_diff.SHADDAH, "madd": tajweed_diff.MADD,
               "lazim": tajweed_diff.MADD, "ahead": tajweed_diff.MADD,
               "natural": tajweed_diff.MADD, "clear": tajweed_diff.GHUNNAH}

_SHORT, _LONG, _NASAL = frozenset("َُِ"), frozenset("اۥۦ"), frozenset("نمں۾")
_VOWELS = _SHORT | _LONG
_PLAIN = {"ں": "ن", "۾": "م"}
_TANWEEN = frozenset("ًࣰٌࣱٍࣲ")
_CALLING = re.compile(r"^و?َ?[يه]َ?ٰ?ٓ")            # يَٰٓأَيُّهَا, هَٰٓأَنتُمْ: two words written as one
MIN_PACE_SOUNDS = 5


@dataclass
class Run:
    symbol: str
    counts: int
    first: int
    last: int


@dataclass
class Held:
    word: int            # position in the words given
    rule: str            # a key of AT_LEAST
    symbol: str
    counts: int          # times it was written
    frames: int          # from the sound before it to the sound after it
    pace: float          # frames an ordinary letter of this reciter takes
    clear_noon: bool = False     # a noon was heard where it should have merged
    before: str = ""             # the letter after a noon or meem that must stay clear

    @property
    def error_type(self) -> str:
        return ERROR_TYPES[self.rule]

    @property
    def letters(self) -> float:
        """How long it was held, in ordinary letters."""
        return self.frames / self.pace


def runs(scores: np.ndarray, symbols: list[str], offset: int = 0) -> list[Run]:
    """The recogniser's best path as sounds with times (frames x symbols, 0 = blank)."""
    out: list[Run] = []
    previous = 0
    for frame, column in enumerate(scores.argmax(1)):
        if column and column == previous:
            out[-1].last = frame - offset
        elif column:
            symbol = symbols[column]
            if out and out[-1].symbol == symbol:
                out[-1].counts, out[-1].last = out[-1].counts + 1, frame - offset
            else:
                out.append(Run(symbol, 1, frame - offset, frame - offset))
        previous = column
    return _one_hum(out)


def _one_hum(heard: list[Run]) -> list[Run]:
    """Noon and meem written straight after each other are one held hum."""
    out: list[Run] = []
    for run in heard:
        if out and run.symbol in _NASAL and out[-1].symbol in _NASAL:
            before = out[-1]
            out[-1] = Run(run.symbol if run.counts > before.counts else before.symbol,
                          before.counts + run.counts, before.first, run.last)
        else:
            out.append(run)
    return out


def low_levels(samples: np.ndarray, rate: int = 16000) -> np.ndarray:
    """How loud 90 to 600 Hz is in each frame, in dB: where a hum is, and a breath is not."""
    hop, size = int(FRAME_SEC * rate), 512
    padded = np.pad(np.asarray(samples, np.float32), size // 2)
    windows = np.lib.stride_tricks.sliding_window_view(padded, size)[::hop] * np.hanning(size).astype(np.float32)
    power = np.abs(np.fft.rfft(windows, axis=1)) ** 2
    return 10 * np.log10(power[:, int(90 * size / rate) + 1:int(600 * size / rate) + 1].sum(1) + 1e-9)


def _read_on(low: np.ndarray, letter: str, sound: Run, after: Run, pace: float) -> bool:
    """Does [letter], a noon or meem, run into the next one, with no stop between them?"""
    end = min(after.first, len(low))
    if sound.counts >= HUM_WRITTEN:
        return True
    if sound.first >= end or letter == "م" and sound.counts < 2:
        return False
    loud = np.pad(low[sound.first:end], 1, mode="edge")
    loud = np.median([loud[:-2], loud[1:-1], loud[2:]], axis=0)          # a click is no silence
    softer = np.flatnonzero(loud < np.median(low[sound.first:end][:5]) - HUM_DROPS_DB)
    return not len(softer) or end - sound.first - int(softer[0]) <= STOP_LETTERS[letter] * pace


def takes_in_noon(words: list[tuple[str, str]], at: int) -> bool:
    """Does word [at] merge with a noon or tanween that the word before it ends in?"""
    if not at:
        return False
    before, (display, phonemes) = words[at - 1][0], words[at]
    noon = bool(_TANWEEN & set(before[-3:])) or before.rstrip("ْۡ").endswith("ن")
    counts = len(phonemes) - len(phonemes.lstrip(phonemes[:1]))
    return noon and phonemes[:1] in tuple("يومنلر") and tajweed_diff.takes_in_the_word_before(
        display, phonemes[0], counts)


def _expected(words: list[tuple[str, str]]) -> list[tuple[str, int, int, str | None]]:
    """(symbol, counts, word, rule it is judged by) for each sound of (display, phonemes) words."""
    out: list[tuple[str, int, int, str | None]] = []
    for index, (display, phonemes) in enumerate(words):
        following = words[index + 1][1][:1] if index + 1 < len(words) else ""
        for found in re.finditer(r"(.)\1*", phonemes):
            symbol, counts = found[1], len(found[0])
            if out and out[-1][0] == symbol:                    # runs on over the word boundary
                was = out[-1]
                out[-1] = (symbol, max(was[1], counts), was[2], was[3])
                continue
            rule = None
            opens = not found.start() and tajweed_diff.takes_in_the_word_before(display, symbol, counts)
            if symbol in "ں۾":
                rule = "ikhfa" if counts >= 3 else None
            elif symbol in "نم":
                rule = None if counts < 3 else "idgham" if opens else "ghunnah"
            elif symbol in _LONG:
                after = phonemes[found.end():found.end() + 1]
                if counts >= 6:
                    rule = "lazim"
                elif counts >= 4 and after == "ء":
                    calling = _CALLING.match(display) and not re.search("[اۥۦ]", phonemes[:found.start()])
                    rule = "ahead" if calling else "madd"
                elif counts >= 4 and not after and following == "ء":
                    rule = "ahead"
                elif counts == 2:
                    rule = "natural"
            elif symbol not in _SHORT and counts >= 2:
                rule = "shaddah" if not opens else "idgham" if symbol in "يو" else "merged"
            out.append((symbol, counts, index, rule))
    for k in range(len(out) - 1):
        symbol, counts, index, _ = out[k]
        if symbol in "نم" and counts == 1 and out[k + 1][0] not in _VOWELS | _NASAL:
            out[k] = (symbol, counts, index, "clear")
    return out


def _align(expected: list[str], heard: list[str]) -> list[int | None]:
    """For each expected sound, the position of the heard one opposite it."""
    n, k = len(heard), len(expected)

    def swap(a, b):
        a, b = _PLAIN.get(a, a), _PLAIN.get(b, b)
        if a == b:
            return 0.0
        return 1.0 if (a in _SHORT) == (b in _SHORT) and (a in _LONG) == (b in _LONG) else 1.8

    cost = [[float(j) for j in range(k + 1)]] + [[float(i)] + [0.0] * k for i in range(1, n + 1)]
    for i in range(1, n + 1):
        above, row = cost[i - 1], cost[i]
        for j in range(1, k + 1):
            row[j] = min(above[j] + 1, row[j - 1] + 1, above[j - 1] + swap(heard[i - 1], expected[j - 1]))
    opposite: list[int | None] = [None] * k
    i, j = n, k
    while i and j:
        if abs(cost[i][j] - cost[i - 1][j - 1] - swap(heard[i - 1], expected[j - 1])) < 1e-9:
            opposite[j - 1] = i - 1
            i, j = i - 1, j - 1
        elif abs(cost[i][j] - cost[i - 1][j] - 1) < 1e-9:
            i -= 1
        else:
            j -= 1
    return opposite


def measure(heard: list[Run], words: list[tuple[str, str]], low: np.ndarray | None = None) -> list[Held]:
    """Every sound of the passage that must be held, or must not be, and could be timed.

    [low]: low_levels of the recording; without it the clear noons and meems are left out.
    """
    expected = _expected(words)
    if len(heard) < 3 or not any(rule for *_, rule in expected):
        return []
    opposite = _align([e[0] for e in expected], [h.symbol for h in heard])

    def between(i):
        return heard[i + 1].first - heard[i - 1].last

    def as_written(k):
        """Sound k was heard as the text has it."""
        if not 0 <= k < len(expected) or opposite[k] is None:
            return False
        said, meant = heard[opposite[k]].symbol, expected[k][0]
        return said == meant or (said in _NASAL and meant in _NASAL)

    ordinary = [between(i) for (symbol, counts, _, _), i in zip(expected, opposite)
                if i and i + 1 < len(heard) and counts == 1 and symbol not in _LONG and between(i) < 40]
    if len(ordinary) < MIN_PACE_SOUNDS:
        return []
    pace = max(1.0, float(np.median(ordinary)))

    def vowel(k):
        """(frames, counts written) from the letter before a long vowel to the one after
        it, both heard as written. The vowel itself may be missing: that is the point."""
        before = k - 2 if k and expected[k - 1][0] in _SHORT else k - 1
        if not (as_written(before) and as_written(k + 1)) or {expected[before][0], expected[k + 1][0]} & _VOWELS:
            return None
        i, j = opposite[before], opposite[k + 1]
        if j <= i or any(h.symbol not in _VOWELS for h in heard[i + 1:j]):       # said again, or garbled
            return None
        counts = max((h.counts for h in heard[i + 1:j] if h.symbol in _LONG), default=0)
        return heard[j].first - heard[i].last, counts

    out = []
    for k, (symbol, _, word, rule) in enumerate(expected):
        if rule is None:
            continue
        i = opposite[k]
        timed = i is not None and 0 < i < len(heard) - 1 and as_written(k)
        if rule == "clear":
            if timed and low is not None and _read_on(low, symbol, heard[i], heard[i + 1], pace):
                out.append(Held(word, rule, symbol, heard[i].counts, between(i), pace, before=expected[k + 1][0]))
        elif rule != "natural" and timed:
            held = Held(word, rule, symbol, heard[i].counts, between(i), pace)
            if rule in ("idgham", "merged") and symbol not in _NASAL and k and opposite[k - 1] is not None:
                held.clear_noon = takes_in_noon(words, word) and any(
                    h.symbol in _NASAL for h in heard[opposite[k - 1] + 1:i])
            out.append(held)
        elif symbol in _LONG and (found := vowel(k)):
            frames, counts = found
            # Drawn out before a stop, as it may be, or with a pause in it, is not too long.
            read_on = expected[k + 1][2] == word and (as_written(k + 2) or expected[k + 2][0] not in _SHORT) \
                if k + 2 < len(expected) else False
            if rule == "natural" and not read_on:
                frames = min(frames, NATURAL_AT_MOST * pace)
            out.append(Held(word, rule, symbol, counts, frames, pace))
    return out


def fault(held: Held, first_agrees: bool = False) -> str | None:
    """What was wrong with it: "short", "long", "clear" (a noon not merged), "hummed" (one
    that must stay clear) or nothing.

    [first_agrees]: the first recogniser missed this length too.
    """
    if held.clear_noon:
        return "clear"
    if held.rule == "clear":
        return "hummed" if held.letters > (CLEAR_AT_MOST_IF_BOTH if first_agrees else CLEAR_AT_MOST) else None
    if held.rule == "natural":
        if held.letters > NATURAL_AT_MOST:
            return "long"
        # Written as a long vowel, it was one, however quickly it passed.
        if held.counts and not first_agrees:
            return None
    limit = AT_LEAST_IF_BOTH.get(held.rule) if first_agrees else None
    return "short" if held.letters < (limit or AT_LEAST[held.rule]) else None


def too_short(held: Held) -> bool:
    return fault(held) == "short"


def explain(display_word: str, held: Held, what: str = "short") -> str:
    """For the learner, worded like tajweed_diff's findings."""
    word = f"“{display_word}”"
    if held.rule == "clear":
        tanween = held.symbol == "ن" and _TANWEEN & set(display_word[-3:])
        letter = "tanween" if tanween else "noon" if held.symbol == "ن" else "meem"
        return (f"The {letter} of {word} comes before “{held.before}”, so it is said clearly, with no "
                f"ghunnah (izhar). It was held with a hum — listen back.")
    if held.rule == "natural" and what == "long":
        return f"{word} has a natural madd of two counts. It was drawn out much longer — listen back."
    if held.rule == "natural":
        return (f"{word} has a natural madd: “{held.symbol}” is held for two counts. "
                f"It came through as a short vowel — listen back and compare.")
    if held.rule == "ahead":
        return (f"{word} is followed by a hamza, so its madd is held four or five counts in this mushaf’s "
                f"reading (some reciters hold two). It came through short — listen back.")
    if held.rule == "lazim":
        return (f"{word} has a madd of six counts, the longest there is. It came through short — "
                f"listen back and compare.")
    if held.rule == "madd":
        return (f"{word} has a madd that must be held long, about four counts or more. "
                f"It came through short — listen back and compare.")
    if held.rule in ("idgham", "merged"):
        heard = ("A clear noon came through instead" if what == "clear" else "It passed too quickly")
        hum = "" if held.rule == "merged" else ", with a nasal hum of about two counts"
        return (f"At the start of {word}, the end of the word before should merge into “{held.symbol}” "
                f"(idgham){hum}. {heard} — listen back.")
    if held.rule == "ikhfa":
        return (f"{word} expects an ikhfa — the noon/meem hidden into the next letter with a "
                f"nasal hum of about two counts. It passed too quickly — listen back.")
    if held.rule == "shaddah":
        return (f"The “{held.symbol}” in {word} should sound doubled (shaddah). It passed as a single "
                f"letter — listen back.")
    return (f"The nasal hum (ghunnah) on “{held.symbol}” in {word} sounded shorter than the "
            f"two counts expected — listen back.")


def record(held: Held, what: str = "short") -> dict:
    """The measurement behind a verdict, stored with it (compare duration_verifier.build)."""
    direction = "long" if what in ("long", "hummed") else "short"
    return {
        "version": VERSION,
        "analysisVersion": ANALYSIS_VERSION,
        "rule": held.error_type,
        "heldAs": held.rule,
        "heardCount": held.counts,
        "segmentMs": round(held.frames * FRAME_SEC * 1000.0, 1),
        "localTokenStepMs": round(held.pace * FRAME_SEC * 1000.0, 1),
        "acousticUnits": round(held.letters, 2),
        "direction": direction,
        "verification": f"supports_{direction}",
        "decisionActive": True,
    }
