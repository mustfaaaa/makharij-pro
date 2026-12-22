"""How long do right reciters say a noon or meem that must have no ghunnah?

A tanween or noon before a throat letter (عَذَابٌ أَلِيمٌ), and a meem before anything
but م and ب, are said clearly: izhar. The learner who showed this was missing drew
the noon of عَذَابٌ أَلِيمٌ out on purpose, and both recognisers wrote it as the Quran has it.

Uses the timings of ml/eval/held_sound_timings.py and the recordings they are of:

* qari    professional Qaris on some fifty ayat. CLEAR_AT_MOST in
          backend/app/held_sounds.py is set above theirs;
* crowd   ordinary people's recordings, never used to set it. Nobody has judged them,
          so the ones over the limit are listed, to be listened to.

Output: ml/eval/results/clear_noons.json. What is caught is told by the
extra_ghunnah of ml/eval/spliced_mistakes.py.

    backend/.venv/Scripts/python.exe ml/eval/measure_clear_noons.py
"""
from __future__ import annotations

import json
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import librosa
import numpy as np

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))
from app import held_sounds  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402

DATA = REPO / "ml" / "data"
RESULTS = REPO / "ml" / "eval" / "results" / "clear_noons.json"
RATE = 16000


def recording(name, r) -> Path:
    if name == "qari":
        return DATA / "qari" / r["who"] / f"{r['surah']:03d}{r['ayah']:03d}.mp3"
    return DATA / "tarteel_users" / "wav" / f"{r['id']}.wav"


def clear_ones(mapper, name):
    """(length, letter, word, recording) of every clear noon and meem that was timed, and
    how many of each letter the recordings have. A meem written once is not timed."""
    jobs, places = [], Counter()
    for path in sorted(DATA.glob(f"held_{name}_*.jsonl")):
        for line in open(path, encoding="utf-8"):
            r = json.loads(line)
            words = [(w[0], w[1]) for w in mapper.words(r["surah"], r["ayah"]) if w[1]]
            clear = [symbol for symbol, _, _, rule in held_sounds._expected(words) if rule == "clear"]
            if clear and recording(name, r).exists():
                jobs.append((r, words))
                places.update(clear)

    def one(job):
        r, words = job
        low = held_sounds.low_levels(librosa.load(recording(name, r), sr=RATE, mono=True)[0], RATE)
        runs = [held_sounds.Run(*x) for x in r["runs"]]
        return [(h.letters, h.symbol, words[h.word][0], r["id"])
                for h in held_sounds.measure(runs, words, low) if h.rule == "clear"]

    with ThreadPoolExecutor(6) as pool:
        return [x for found in pool.map(one, jobs) for x in found], places


def main() -> int:
    mapper, report = PhonemeAnalysisService()._mapper, {"at_most": held_sounds.CLEAR_AT_MOST}
    for name in ("qari", "crowd"):
        found, places = clear_ones(mapper, name)
        report[name] = {}
        for letter, called in (("ن", "noon"), ("م", "meem")):
            lengths = np.array([x[0] for x in found if x[1] == letter])
            over = sorted((x for x in found if x[1] == letter and x[0] > held_sounds.CLEAR_AT_MOST), reverse=True)
            report[name][called] = {
                "places": places[letter], "timed": len(lengths), "median": round(float(np.median(lengths)), 2),
                "longest_of_200": round(float(np.quantile(lengths, 0.995)), 2), "longest": round(float(lengths.max()), 2),
                "over": len(over), "which": [[round(x[0], 1), x[2], x[3]] for x in over]}
    RESULTS.write_text(json.dumps(report, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=1, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
