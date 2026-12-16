"""How close a learner's take is to a Qari's recording of the same letter or word.

The Noorani Qaida lessons ask the reciter to say a letter, a syllable or a word
after hearing a Qari say it. This answers one narrow question about that take:
how similar does it *sound* to the Qari's recording? It is not a recogniser and
it does not decide which letter was said -- two different letters made in
neighbouring places can sound alike, and the result says so only as a lower
similarity. Screens must describe it as a comparison with the Qari's
recording, never as a verdict on correctness.

Method: MFCCs (without the energy coefficient, so loudness does not count) and
their deltas, normalised per recording (cepstral mean and variance
normalisation, which removes much of the difference between one voice and
microphone and another), aligned with dynamic time warping so a slower or
faster take is compared sound for sound. The mean cost along the alignment path
is mapped to 0..1 by a logistic curve whose two constants were fitted on the
repository's own Qari recordings (see ``CALIBRATION``).
"""
from __future__ import annotations

import math
from dataclasses import dataclass

import librosa
import numpy as np

SAMPLE_RATE = 16_000
N_MFCC = 13
N_FFT = 512
WIN_LENGTH = 400  # 25 ms
HOP_LENGTH = 160  # 10 ms
N_MELS = 40

# Silence at the ends is cut before comparing, so a pause before speaking or a
# late tap on "done" costs nothing. 30 dB below the loudest frame.
TRIM_TOP_DB = 30

# Less voiced sound than this is not a take: nothing was said.
MIN_VOICED_SEC = 0.12

# The DTW alignment may not stray further than this fraction of the longer
# recording from the diagonal: a take may be slower or faster, not a different
# order of sounds.
BAND_RADIUS = 0.35

# Fitted by scripts/calibrate_voice_compare.py on the 3 Qaris x 86 ayahs the
# repository holds: 987 pairs of the same word said by two different Qaris (a
# different voice saying the right thing) against 826 pairs of different words
# of similar length. "mid" is the cost that maps to 50%; "scale" sets how
# quickly it falls off. The median same-word pair reads 90%, the median
# different-word pair 34%.
CALIBRATION = {"mid": 1.23, "scale": 0.065}

# At or above this the lesson screen shows "Matches the Qari". On the same
# data it accepts 85% of same-word pairs and 5% of different-word pairs. A
# learner on a phone is further from a Qari than one Qari is from another, so
# real pass rates for right takes will be lower than 85%.
PASS_MARK = 0.70


class NoSpeechError(ValueError):
    """The take holds too little voiced sound to compare."""


@dataclass(frozen=True)
class Comparison:
    similarity: float  # 0..1
    cost: float  # mean DTW cost along the path, before mapping
    reference_sec: float  # voiced length of the Qari's recording
    attempt_sec: float  # voiced length of the take

    @property
    def passed(self) -> bool:
        return self.similarity >= PASS_MARK


def _voiced(samples: np.ndarray) -> np.ndarray:
    samples = np.asarray(samples, dtype=np.float32).reshape(-1)
    if samples.size == 0 or float(np.max(np.abs(samples))) < 1e-4:
        return samples[:0]
    trimmed, _ = librosa.effects.trim(samples, top_db=TRIM_TOP_DB, frame_length=WIN_LENGTH,
                                      hop_length=HOP_LENGTH)
    return trimmed


def features(samples: np.ndarray) -> np.ndarray:
    """MFCC 1..13 and their deltas, per-recording normalised: (26, frames)."""
    # FLOW-QAIDA 07 [Backend]: MFCC: awaz ka "fingerprint", har 10 ms par 26 number.
    #   Dono recordings ka banta hai: Qari ki aur user ki.
    #   Agla: 08, voice_compare.py
    emphasised = librosa.effects.preemphasis(samples)
    mfcc = librosa.feature.mfcc(y=emphasised, sr=SAMPLE_RATE, n_mfcc=N_MFCC + 1, n_fft=N_FFT,
                                win_length=WIN_LENGTH, hop_length=HOP_LENGTH, n_mels=N_MELS)[1:]
    width = min(9, mfcc.shape[1] if mfcc.shape[1] % 2 else mfcc.shape[1] - 1)
    delta = librosa.feature.delta(mfcc, width=max(3, width)) if mfcc.shape[1] >= 3 else np.zeros_like(mfcc)
    stacked = np.vstack([mfcc, delta])
    mean = stacked.mean(axis=1, keepdims=True)
    std = stacked.std(axis=1, keepdims=True)
    return (stacked - mean) / (std + 1e-8)


def dtw_cost(reference: np.ndarray, attempt: np.ndarray) -> float:
    """Mean per-step cost of the best alignment of two feature sequences.

    Each step costs the Euclidean distance between frames divided by the
    square root of the feature count, so a cost near 1 means "about as far
    apart as two random frames of normalised speech".
    """
    # FLOW-QAIDA 08 [Backend]: DTW: dono awazon ko waqt mein barabar karna, chahe ek tez ho aur
    #   doosri aahista.
    #   Agla: 09, voice_compare.py
    _, path = librosa.sequence.dtw(X=reference, Y=attempt, metric="euclidean",
                                    global_constraints=True, band_rad=BAND_RADIUS)
    dims = math.sqrt(reference.shape[0])
    steps = [np.linalg.norm(reference[:, i] - attempt[:, j]) / dims for i, j in path]
    return float(np.mean(steps))


def similarity_from_cost(cost: float) -> float:
    # FLOW-QAIDA 09 [Backend]: Farq ko 0 se 1 ki similarity mein badalna.
    #   Agla: 10, qaida.py
    z = (cost - CALIBRATION["mid"]) / CALIBRATION["scale"]
    z = max(-50.0, min(50.0, z))
    return 1.0 / (1.0 + math.exp(z))


def compare(reference: np.ndarray, attempt: np.ndarray) -> Comparison:
    """Compare a take with the Qari's recording. Both are 16 kHz mono floats.

    Raises NoSpeechError when either recording has no voiced sound to compare.
    """
    ref = _voiced(reference)
    att = _voiced(attempt)
    if ref.size < MIN_VOICED_SEC * SAMPLE_RATE:
        raise NoSpeechError("reference")
    if att.size < MIN_VOICED_SEC * SAMPLE_RATE:
        raise NoSpeechError("attempt")
    cost = dtw_cost(features(ref), features(att))
    return Comparison(
        similarity=similarity_from_cost(cost),
        cost=cost,
        reference_sec=ref.size / SAMPLE_RATE,
        attempt_sec=att.size / SAMPLE_RATE,
    )


def envelope(samples: np.ndarray, points: int = 44) -> list[float]:
    """The loudness of a recording's voiced part, in `points` steps, 0..1.

    For drawing the two recordings side by side: these are the recordings'
    real shapes, not decoration.
    """
    voiced = _voiced(samples)
    if voiced.size < points:
        return [0.0] * points
    rms = np.array([float(np.sqrt(np.mean(chunk.astype(np.float64) ** 2)))
                    for chunk in np.array_split(voiced, points)])
    peak = float(rms.max())
    return [round(float(v / peak), 3) if peak > 0 else 0.0 for v in rms]
