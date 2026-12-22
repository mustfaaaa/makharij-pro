"""What the second recogniser says about every word of the two learner test sets.

Runs the app's own code (backend/app/second_opinion.py), so the verifier is
fitted on exactly what it will be given in the app.

* RetaSy: the 773 labelled clips (ml/eval/build_manifest.py makes them).
* QDAT bench: 159 learners reciting part of 5:109, transcribed by experts.
  Fetch data/train-00000-of-00001.parquet of huggingface.co/datasets/obadx/qdat_bench
  to ml/data/qdat_bench/data.parquet.

The main recogniser is the slow part (about ten minutes of work in all), so its
word results are kept in ml/data/main_results_*.jsonl and reused; delete
them after changing how the app aligns or judges.

    for k in 0 1 2 3: python ml/eval/second_opinion_examples.py k 4

Writes ml/data/second_opinion_<k>.jsonl, one line per clip.
"""
from __future__ import annotations

import csv
import hashlib
import io
import json
import sys
from collections import defaultdict
from dataclasses import fields
from pathlib import Path

import librosa
import numpy as np
import pyarrow.parquet as pq
import soundfile as sf

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "ml" / "eval"))
sys.path.insert(0, str(REPO / "backend"))
from app import second_opinion  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService, WordPhonemeResult  # noqa: E402
from app.second_listener import MAX_SECONDS, SAMPLE_RATE, SecondListener  # noqa: E402

DATA = REPO / "ml" / "data"
EVALSET = DATA / "quranic_audio_dataset" / "evalset"
QDAT = DATA / "qdat_bench" / "data.parquet"


KEPT = [f.name for f in fields(WordPhonemeResult) if f.name not in ("explanation", "duration_evidence")]


def label_votes() -> dict[str, dict]:
    """clip_id -> how its label came about, straight from the corpus."""
    votes = {}
    for path in sorted((DATA / "quranic_audio_dataset").glob("train-*.parquet")):
        for r in pq.read_table(path, columns=["audio.path", "golden", "final_label",
                                              "annotation_metadata"]).to_pylist():
            if r["final_label"] in ("correct", "in_correct"):
                given = [v for k, v in json.loads(r["annotation_metadata"] or "{}").items()
                         if k.startswith("label_")]
                votes[Path(r["path"]).stem] = {
                    "golden": bool(r["golden"]),
                    "unanimous": len(given) >= 3 and set(given) == {r["final_label"]}}
    return votes


def example(listener, samples, results) -> list[dict] | None:
    words = [w for w in results if w.expected_phonemes]
    heard = [i for i, w in enumerate(words) if w.recited]
    if not heard:
        return None
    words = words[heard[0]:heard[-1] + 1]
    values = second_opinion.features(words, listener.listen(samples[:int(MAX_SECONDS * SAMPLE_RATE)]))
    return [{"index": w.word_index, "recited": w.recited, "correct": w.correct, "type": w.error_type,
             "expected": w.expected_phonemes, "main": w.predicted_phonemes, "features": values.get(i)}
            for i, w in enumerate(words)]


def retasy():
    """(about the clip, its samples, (surah, ayah)), each recording once: 105 of
    the 773 are repeats of another file, and where the copies were labelled
    differently none is used."""
    rows = {r["clip_id"]: r for r in csv.DictReader(open(EVALSET / "manifest.csv", encoding="utf-8"))}
    votes, copies = label_votes(), defaultdict(list)
    for cid, r in rows.items():
        copies[hashlib.md5(sf.read(EVALSET / r["file"], dtype="int16")[0].tobytes()).hexdigest()].append(cid)
    for group in copies.values():
        if len({rows[c]["label"] for c in group}) > 1:
            continue
        r, v = rows[group[0]], votes[group[0]]
        yield ({"set": "retasy", "id": group[0], "reciter": r["reciter_id"],
                "wrong": 1 - int(r["recited_correctly"]), "sure": bool(v["golden"] or v["unanimous"])},
               lambda r=r: librosa.load(EVALSET / r["file"], sr=SAMPLE_RATE, mono=True)[0],
               (int(r["surah"]), int(r["ayah"])))


def qdat():
    for r in pq.read_table(QDAT, columns=["id", "audio", "phonetic_transcript"]).to_pylist():
        yield ({"set": "qdat", "id": r["id"], "truth": r["phonetic_transcript"]},
               lambda r=r: librosa.load(io.BytesIO(r["audio"]["bytes"]), sr=SAMPLE_RATE, mono=True)[0], (5, 109))


class MainResults:
    """The main recogniser's word results, computed once per clip and kept."""

    def __init__(self, part: str):
        self.path = DATA / f"main_results_{part}.jsonl"
        self.kept = {}
        for path in DATA.glob("main_results_*.jsonl"):
            for line in open(path, encoding="utf-8"):
                row = json.loads(line)
                self.kept[row["id"]] = row["words"]
        self.service = None

    def of(self, meta: dict, samples: np.ndarray, where: tuple[int, int]) -> list[WordPhonemeResult]:
        if meta["id"] not in self.kept:
            self.service = self.service or PhonemeAnalysisService()
            audio = io.BytesIO()
            sf.write(audio, samples, SAMPLE_RATE, format="WAV", subtype="PCM_16")
            results = self.service.analyze_range(audio.getvalue(), where[0], where[1], where[1])
            self.kept[meta["id"]] = [[getattr(w, name) for name in KEPT] for w in results]
            with open(self.path, "a", encoding="utf-8") as out:
                out.write(json.dumps({"id": meta["id"], "words": self.kept[meta["id"]]}, ensure_ascii=False) + "\n")
        return [WordPhonemeResult(explanation=None, **dict(zip(KEPT, w))) for w in self.kept[meta["id"]]]


def main() -> int:
    k, n = int(sys.argv[1]), int(sys.argv[2])
    listener, main_results = SecondListener(), MainResults(f"{k}_of_{n}")
    with open(DATA / f"second_opinion_{k}.jsonl", "w", encoding="utf-8") as out:
        for source in (retasy(), qdat()):
            for at, (meta, load, where) in enumerate(source):
                if at % n == k:
                    samples = load()
                    meta["words"] = example(listener, samples, main_results.of(meta, samples, where))
                    out.write(json.dumps(meta, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
