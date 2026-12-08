"""Fits voice_compare.CALIBRATION and checks PASS_MARK on the repository's own Qari audio.

Positive pairs: the same word of the same ayah said by two different Qaris -- a
different voice saying the right thing, the closest stand-in this repository
has for a learner who says it right. Negative pairs: two different words, of
similar length (within 1.5x), said by two different Qaris.

A learner on a phone differs from a Qari by more than one Qari differs from
another, so these numbers are a best case for the positives; the pass mark is
chosen to keep false passes on different words rare, not to flatter scores.

Run from backend/ (needs the phoneme model to locate the words):
    .venv/Scripts/python.exe -I scripts/calibrate_voice_compare.py
"""
import io
import itertools
import json
import math
import random
import sys
import tempfile
from pathlib import Path

import numpy as np
import soundfile as sf

BACKEND = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND))

from app import voice_compare as vc  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.reference_words import CACHE_PATH, ReferenceWordAudio  # noqa: E402

random.seed(7)

FALSE_PASS = 0.05  # share of different-word pairs allowed to reach the pass mark
TYPICAL_SAME = 0.90  # where the median same-word pair lands


def main() -> None:
    # Work on a copy of the timing cache: this script should not change tracked files.
    tmp_cache = Path(tempfile.gettempdir()) / "voice_compare_timings.json"
    if not tmp_cache.exists() and CACHE_PATH.exists():
        tmp_cache.write_text(CACHE_PATH.read_text(encoding="utf-8"), encoding="utf-8")
    refs = ReferenceWordAudio(PhonemeAnalysisService(), cache_path=tmp_cache)
    qaris = refs.available_qaris()
    ayahs = sorted({(int(p.stem[:3]), int(p.stem[3:])) for p in (BACKEND / "app/static/recitations" / qaris[0]).glob("*.mp3")})

    words: dict[tuple[int, int, int], dict[str, tuple[str, np.ndarray]]] = {}
    for surah, ayah in ayahs:
        for q in qaris:
            if not refs.has(q, surah, ayah):
                continue
            for w, t in enumerate(refs.timings(q, surah, ayah)):
                wav = refs.word_wav(q, surah, ayah, w)
                if wav is None:
                    continue
                y, _ = sf.read(io.BytesIO(wav), dtype="float32")
                words.setdefault((surah, ayah, w), {})[q] = (t["word"], y)
        print(f"located {surah}:{ayah}", file=sys.stderr)

    feats = {}

    def f(key, q):
        if (key, q) not in feats:
            v = vc._voiced(words[key][q][1])
            feats[(key, q)] = vc.features(v) if v.size >= vc.MIN_VOICED_SEC * vc.SAMPLE_RATE else None
        return feats[(key, q)]

    pos, neg = [], []
    keys = [k for k, v in words.items() if len(v) >= 2]
    for key in keys:
        for a, b in itertools.combinations(sorted(words[key]), 2):
            fa, fb = f(key, a), f(key, b)
            if fa is not None and fb is not None:
                pos.append(vc.dtw_cost(fa, fb))
    for _ in range(len(pos) * 2):
        k1, k2 = random.sample(keys, 2)
        a = random.choice(sorted(words[k1]))
        b = random.choice([q for q in sorted(words[k2]) if q != a] or sorted(words[k2]))
        if words[k1][a][0] == words[k2][b][0]:
            continue
        fa, fb = f(k1, a), f(k2, b)
        if fa is None or fb is None or not (1 / 1.5 <= fa.shape[1] / fb.shape[1] <= 1.5):
            continue
        neg.append(vc.dtw_cost(fa, fb))

    pos, neg = np.array(pos), np.array(neg)
    # Two anchors fix the curve sim(c) = 1 / (1 + exp((c - mid) / scale)):
    #  * the cost below which only FALSE_PASS of different-word pairs fall maps
    #    to the pass mark, so "Matches the Qari" is rarely shown for a
    #    different word;
    #  * the median same-word cost maps to TYPICAL_SAME, so a right take reads
    #    as a high percentage rather than a bare yes.
    # A logistic regression fitted on these pairs separates them about as well
    # but is so steep that nearly every score would read 0% or 100%.
    threshold = float(np.percentile(neg, FALSE_PASS * 100))
    typical = float(np.median(pos))
    a = math.log(1 / vc.PASS_MARK - 1)
    b = math.log(1 / TYPICAL_SAME - 1)
    scale = (threshold - typical) / (a - b)
    mid = threshold - a * scale

    def rate(costs, mark):
        sims = 1 / (1 + np.exp((costs - mid) / scale))
        return float(np.mean(sims >= mark))

    report = {
        "qaris": qaris,
        "ayahs": len(ayahs),
        "positive_pairs": int(pos.size),
        "negative_pairs": int(neg.size),
        "positive_cost_median": float(np.median(pos)),
        "negative_cost_median": float(np.median(neg)),
        "mid": round(mid, 3),
        "scale": round(scale, 3),
        "median_similarity": {
            "same_word": round(1 / (1 + math.exp((typical - mid) / scale)), 3),
            "different_word": round(1 / (1 + math.exp((float(np.median(neg)) - mid) / scale)), 3),
        },
        "pass_rates": {str(m): {"same_word": round(rate(pos, m), 3), "different_word": round(rate(neg, m), 3)}
                       for m in (0.5, 0.6, vc.PASS_MARK, 0.8)},
    }
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
