"""How often does the second recogniser hear another letter or vowel than the text's?

For setting the limits in backend/app/second_opinion.py: on correct recitations
every such hearing is a false alarm. Sources as in held_sound_timings.py, the 159
QDAT learners whose recitation experts wrote down sound by sound ("bench"), and the
ayat of ml/data/long, see live_recitation.py ("long").

    for k in 0 1 2 3: python ml/eval/heard_otherwise.py <qari|crowd|retasy|bench|long> k 4 [clips]

Writes ml/data/otherwise_<set>_<k>.jsonl (kept out of git, like all of ml/data).
"""
from __future__ import annotations

import json
import random
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "ml" / "eval"))
sys.path.insert(0, str(REPO / "backend"))
from app import letter_evidence  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.second_listener import MAX_SECONDS, SAMPLE_RATE, SecondListener  # noqa: E402
from held_sound_timings import DATA, crowd, learners, load, qari  # noqa: E402
from second_opinion_examples import qdat  # noqa: E402

LETTERS = ["", *letter_evidence.UNITS]


def bench():
    for meta, samples, (surah, ayah) in qdat():
        yield {"id": meta["id"], "who": meta["id"], "surah": surah, "ayah": ayah, "truth": meta["truth"]}, samples


def long():
    for path in sorted((DATA / "long").glob("*/002*.mp3")):
        yield ({"id": f"{path.parent.name}_{path.stem}", "who": path.parent.name, "surah": 2, "ayah": int(path.stem[3:])},
               lambda path=path: load(path))


def main() -> int:
    name, k, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    most = int(sys.argv[4]) if len(sys.argv) > 4 else 10 ** 9
    mapper, listener = PhonemeAnalysisService()._mapper, SecondListener()
    clips = list({"qari": qari, "crowd": crowd, "retasy": learners, "bench": bench, "long": long}[name]())
    random.Random(3).shuffle(clips)
    with open(DATA / f"otherwise_{name}_{k}.jsonl", "w", encoding="utf-8") as out:
        for meta, samples in clips[:most][k::n]:
            samples = samples()
            if not 0.5 < len(samples) / SAMPLE_RATE < MAX_SECONDS:
                continue
            words = [(i, w[0], w[1]) for i, w in enumerate(mapper.words(meta["surah"], meta["ayah"])) if w[1]]
            if name == "bench":                              # they begin at the tenth word
                words = [w for w in words if 9 <= w[0] < 18]
            elif meta["ayah"] == 1 and meta["surah"] not in (1, 9):
                words = words[4:]                            # the Basmala is not in these files
            sounds, runs = listener.hear(samples)
            units, owners = letter_evidence.sounds([w[2] for w in words])
            found = letter_evidence.evidence(sounds, units)
            out.write(json.dumps({
                **meta, "words": words, "runs": [[r.symbol, r.counts, r.first, r.last] for r in runs],
                "evidence": [[o, LETTERS[u], LETTERS[a], round(e, 2)] for o, u, (e, a) in zip(owners, units, found)],
            }, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
