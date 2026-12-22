"""Asked for one ayah, a reciter reads on, or says Ameen. Is the last word called wrong?

Professional Qaris (ml/data/qari, see held_sound_timings.py): an ayah and the ones
the same Qari recites after it, joined with a breath between them, given to the
app's upload path as a recording of the first alone. Every flag is a false one.
The same ayah alone is the comparison, and must not get worse. "something_else" is
the ayah and then an ayah of another surah, as anything may be said after stopping.

    for k in 0 1 2 3: python ml/eval/measure_reading_on.py k 4
    python ml/eval/measure_reading_on.py report
"""
from __future__ import annotations

import collections
import io
import json
import random
import sys
from pathlib import Path

import librosa
import numpy as np
import soundfile as sf

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))
from app import second_listener  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402
from app.routers import sessions  # noqa: E402

DATA, SR = REPO / "ml" / "data", 16000
RESULTS = REPO / "ml" / "eval" / "results" / "reading_on.json"


def pairs(count=160):
    """(ayah, the next one) recited by one Qari, short enough to be heard quickly."""
    found = []
    for path in sorted((DATA / "qari").glob("*/*.mp3")):
        surah, ayah = int(path.stem[:3]), int(path.stem[3:])
        after = path.with_name(f"{surah:03d}{ayah + 1:03d}.mp3")
        if "ujawwad" not in path.parent.name and after.is_file() and path.stat().st_size < 200_000:
            found.append((path, after, surah, ayah))
    return random.Random(1).sample(found, min(count, len(found)))


def main() -> int:
    if sys.argv[1] == "report":
        return report()
    k, n = int(sys.argv[1]), int(sys.argv[2])
    service, listener = PhonemeAnalysisService(), second_listener.SecondListener()
    with open(DATA / f"reading_on_{k}.jsonl", "w", encoding="utf-8") as out:
        for path, after, surah, ayah in pairs()[k::n]:
            other = random.Random(path.stem).choice([p for p, _, s, _ in pairs() if abs(s - surah) > 1])
            first, second, third = (librosa.load(p, sr=SR, mono=True)[0] for p in (path, after, other))
            breath = np.zeros(SR // 3, np.float32)
            row = {"who": path.parent.name, "ayah": [surah, ayah]}
            for name, parts in (("alone", [first]), ("read_on", [first, breath, second]),
                                ("something_else", [first, breath, third])):
                buffer = io.BytesIO()
                sf.write(buffer, np.concatenate(parts), SR, format="WAV", subtype="PCM_16")
                results = sessions._analyze_with_quality(
                    service, buffer.getvalue(), surah, ayah, surah, ayah, listener)[0]
                row[name] = {
                    "flags": [[r.word_index, r.error_type] for r in results if r.recited and not r.correct],
                    "last_flagged": results[-1].recited and not results[-1].correct,
                    "recited": sum(r.recited for r in results)}
            out.write(json.dumps(row, ensure_ascii=False) + "\n")
    return 0


def report() -> int:
    rows = [json.loads(line) for p in sorted(DATA.glob("reading_on_?.jsonl")) for line in open(p, encoding="utf-8")]
    out: dict = {"recordings": len(rows), "qaris": len({r["who"] for r in rows})}
    for key in ("alone", "read_on", "something_else"):
        out[key] = {"with_a_flag": sum(bool(r[key]["flags"]) for r in rows),
                    "last_word_flagged": sum(r[key]["last_flagged"] for r in rows),
                    "words_recited": sum(r[key]["recited"] for r in rows),
                    "types": collections.Counter(t for r in rows for _, t in r[key]["flags"])}
    RESULTS.write_text(json.dumps(out, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(out, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
