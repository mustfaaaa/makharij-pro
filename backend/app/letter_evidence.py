"""How strongly the audio itself argues for a different letter than the text's.

Comparing a transcript with the text only knows *that* two letters differ. It
cannot tell a recogniser that was torn 51/49 between two letters from one that
clearly heard the wrong one, and on learners' voices most differences are the
first kind. This asks the question of the audio instead: for every letter and
short vowel of the ayah, how much likelier does the recording become if that one
sound is replaced by another, or left out?

    evidence = log P(audio | ayah with that sound changed) - log P(audio | ayah)

Zero or below: the text explains the audio at least as well as any change does.
Large and positive: a different sound was said. No forced alignment is needed --
both probabilities are sums over every CTC alignment -- so a word whose edges
were guessed wrong is not mistaken for a word said wrong.

How long a sound is held is ignored here on purpose. Runs are folded to one unit
and may be held for any time; madd, ghunnah and shaddah are judged by
tajweed_diff, and this is about which sound it was.
"""
from __future__ import annotations

import numpy as np

SHORT_VOWELS = "َُِ"
LONG_VOWELS = "اۥۦ"
CONSONANTS = "ءبتثجحخدذرزسشصضطظعغفقكلمنهوي"
# Symbols that describe how a letter is said rather than which one it is. The
# hidden noon and meem are heard as their plain letters.
_FOLD_TO = {"ں": "ن", "۾": "م", "ٲ": "ء"}
UNITS = CONSONANTS + LONG_VOWELS + SHORT_VOWELS
_INDEX = {c: i + 1 for i, c in enumerate(UNITS)}      # 0 is the CTC blank
_KIND = np.array([0] + [1] * len(CONSONANTS) + [2] * len(LONG_VOWELS) + [3] * len(SHORT_VOWELS))
_FLOOR = 1e-10


def folded(symbol: str) -> str:
    """The plain letter a symbol is heard as."""
    return _FOLD_TO.get(symbol, symbol)


def fold(log_probs: np.ndarray, symbols: list[str]) -> np.ndarray:
    """Frames x model symbols -> frames x UNITS (plus blank) probabilities.

    `symbols[i]` is what output column i writes; column 0 is the blank. Marks
    with no sound of their own count as blank.
    """
    p = np.exp(np.asarray(log_probs, dtype=np.float64))
    out = np.zeros((p.shape[0], len(UNITS) + 1))
    for column, symbol in enumerate(symbols):
        out[:, _INDEX.get(_FOLD_TO.get(symbol, symbol), 0) if column else 0] += p[:, column]
    return np.maximum(out, _FLOOR)


def sounds(words: list[str]) -> tuple[list[int], list[int]]:
    """The words' phonemes as folded units, and which word each unit belongs to.

    A held sound is one unit. One that runs over a word boundary, as Tajweed
    makes them, belongs to the word it starts in.
    """
    units: list[int] = []
    owners: list[int] = []
    for index, phonemes in enumerate(words):
        for ch in phonemes:
            unit = _INDEX.get(_FOLD_TO.get(ch, ch))
            if unit is not None and (not units or units[-1] != unit):
                units.append(unit)
                owners.append(index)
    return units, owners


def _forward(emit: np.ndarray, stay: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """[t, k]: probability of the first t frames having said the first k units,
    each row scaled to sum to one, and the logarithm of what it was scaled by.

    Ordinary CTC, except that a unit may be heard again after a blank without
    counting as a second unit: that is what makes a held sound length-free. It
    also means a unit just said and the blank after it need not be told apart.
    [emit]: frames x units. [stay]: frames x (nothing yet + units), the
    probability of a frame that adds nothing to what has been said.
    """
    frames, n = emit.shape
    reached = np.zeros((frames + 1, n + 1))
    scale = np.zeros(frames + 1)
    reached[0, 0] = 1.0
    for t in range(frames):
        row = reached[t] * stay[t]
        row[1:] += reached[t, :-1] * emit[t]
        total = max(row.sum(), 1e-300)
        reached[t + 1] = row / total
        scale[t + 1] = scale[t] + np.log(total)
    return reached, scale


def _both_ways(probs: np.ndarray, units: np.ndarray):
    """_forward, and the same from the end: [t, k] the probability of the frames
    from t on saying the units after the first k."""
    emit, blank = probs[:, units], probs[:, :1]
    stay = np.concatenate([blank, emit + blank], axis=1)
    reached, reached_scale = _forward(emit, stay)
    frames, n = emit.shape
    left = np.zeros((frames + 1, n + 1))
    left_scale = np.zeros(frames + 1)
    left[frames, n] = 1.0
    for t in range(frames - 1, -1, -1):
        row = left[t + 1] * stay[t]
        row[:-1] += left[t + 1, 1:] * emit[t]
        total = max(row.sum(), 1e-300)
        left[t] = row / total
        left_scale[t] = left_scale[t + 1] + np.log(total)
    return emit, reached, reached_scale, left, left_scale


def _log(x: np.ndarray) -> np.ndarray:
    return np.log(np.maximum(x, 1e-300))


def log_likelihood(probs: np.ndarray, units: list[int]) -> float:
    """log P(audio | units)."""
    emit, blank = probs[:, units], probs[:, :1]
    reached, scale = _forward(emit, np.concatenate([blank, emit + blank], axis=1))
    return float(_log(reached[-1, -1]) + scale[-1])


def evidence(probs: np.ndarray, units: list[int], keep: int = 6) -> list[tuple[float, int]]:
    """Per unit: (evidence that something else was said, the likeliest other unit).

    The other unit is 0 when leaving the sound out explains the audio best.
    Only the `keep` alternatives that the audio favours anywhere are tried for
    each unit, which changes nothing measurable.

    An ayah with one sound changed is the same ayah before it and after it, so
    those two parts are worked out once for all the changes. Working out each
    changed ayah whole took 26 seconds and 4 GB for one 28 seconds long.
    """
    n = len(units)
    if n < 2 or probs.shape[0] < 2:
        return [(0.0, u) for u in units]
    heard = probs.max(0)
    at, other, spans = [], [], []
    for i, u in enumerate(units):
        neighbours = {units[i - 1] if i else -1, units[i + 1] if i + 1 < n else -1}
        same_kind = [int(c) for c in np.argsort(-heard[1:]) + 1
                     if _KIND[c] == _KIND[u] and c != u and c not in neighbours]
        spans.append(same_kind[:keep if _KIND[u] == 1 else 2])
        at += [i] * len(spans[-1])
        other += spans[-1]
    base, left_out, replaced = if_changed(probs, units, at, other)
    out, first = [], 0
    for i, options in enumerate(spans):
        scores = np.concatenate([left_out[i:i + 1], replaced[first:first + len(options)]])
        first += len(options)
        best = int(np.argmax(scores))
        out.append((float(scores[best] - base), options[best - 1] if best else 0))
    return out


def if_changed(probs: np.ndarray, units: list[int], at: list[int],
               other: list[int]) -> tuple[float, np.ndarray, np.ndarray]:
    """log P(audio | units); the same with each unit in turn left out; and with
    unit at[k] said as other[k], for every k.

    A unit must not be changed into its neighbour: the two would be one sound.
    """
    n, frames = len(units), probs.shape[0]
    emit, reached, reached_scale, left, left_scale = _both_ways(probs, np.array(units))
    base = float(_log(reached[-1, -1]) + reached_scale[-1])

    def joined(before: np.ndarray, following: np.ndarray) -> np.ndarray:
        """log P(audio), where [before] is [t, m] the scaled probability of all up
        to a change by frame t, and following[m] the unit that comes after it."""
        ends = following >= n
        on = np.minimum(following, n - 1)
        terms = _log(before[:-1] * emit[:, on] * left[1:, on + 1]) + (reached_scale[:-1] + left_scale[1:])[:, None]
        most = terms.max(0)
        total = most + _log(np.exp(terms - most).sum(0))
        return np.where(ends, _log(before[-1]) + reached_scale[-1], total)

    # Left out. Its neighbours may be one sound, which is then said once.
    index = np.arange(n)
    after = np.array([i + 2 if 0 < i < n - 1 and units[i - 1] == units[i + 1] else i + 1 for i in range(n)])
    left_out = joined(reached[:, index], after)

    # Said as something else.
    at, other = np.array(at, dtype=int), np.array(other, dtype=int)
    changed = np.zeros((frames + 1, len(at)))
    step = np.exp(np.diff(reached_scale))
    for t in range(frames):
        sound = probs[t, other]
        changed[t + 1] = (changed[t] * (sound + probs[t, 0]) + reached[t, at] * sound) / step[t]
    return base, left_out, joined(changed, at + 1)
