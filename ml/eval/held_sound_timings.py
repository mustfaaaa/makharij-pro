"""When the second recogniser heard each sound, for ml/eval/measure_held_sounds.py.

Runs the app's own listener (backend/app/second_listener.py) on

* qdat    1,505 recordings of 161 learners, each judged by experts on a ghunnah, an
          ikhfa and a madd: data/train-0000{0,1}-of-00002.parquet of
          huggingface.co/datasets/obadx/qdat (MIT) as ml/data/qdat_full/{0,1}.parquet
* qari    professional Qaris, one mp3 per ayah as ml/data/qari/<reciter>/SSSAAA.mp3,
          from everyayah.com. Mujawwad recitations are left out: they stretch
          everything, and learners recite murattal.
* retasy  the labelled learners' clips (ml/eval/build_manifest.py)
* crowd   ordinary people's recordings that Tarteel's users accepted, as
          ml/data/tarteel_users/wav/S_A_id.wav, from data/audio/User of
          huggingface.co/datasets/ashraf-ali/quran-data (its card says CC0).
          They have no label: used to look at, never to fit or to score.

    for k in 0 1 2 3: python ml/eval/held_sound_timings.py <set> k 4

Writes ml/data/held_<set>_<k>.jsonl. It stays out of git, like all of ml/data.
"""
from __future__ import annotations

import io
import json
import sys
from dataclasses import astuple
from pathlib import Path

import librosa
import pyarrow.parquet as pq

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "ml" / "eval"))
sys.path.insert(0, str(REPO / "backend"))
from app.second_listener import MAX_SECONDS, SAMPLE_RATE, SecondListener  # noqa: E402
from second_opinion_examples import DATA, retasy  # noqa: E402


def load(source):
    return librosa.load(source, sr=SAMPLE_RATE, mono=True)[0]


def qdat():
    for part in (0, 1):
        for batch in pq.ParquetFile(DATA / "qdat_full" / f"{part}.parquet").iter_batches(batch_size=32):
            for r in batch.to_pylist():
                yield ({"id": r["id"], "who": r["original_id"].split("_")[0], "surah": 5, "ayah": 109,
                        **{c: r[c] for c in ("separate_tide", "the_tight_noon", "concealment")}},
                       lambda r=r: load(io.BytesIO(r["audio"]["bytes"])))


def qari():
    for path in sorted((DATA / "qari").glob("*/*.mp3")):
        if "ujawwad" not in path.parent.name:
            yield ({"id": f"{path.parent.name}_{path.stem}", "who": path.parent.name,
                    "surah": int(path.stem[:3]), "ayah": int(path.stem[3:])}, lambda path=path: load(path))


def learners():
    for meta, samples, (surah, ayah) in retasy():
        label = "unsure" if not meta["sure"] else "wrong" if meta["wrong"] else "right"
        yield {"id": meta["id"], "who": meta["reciter"], "surah": surah, "ayah": ayah, "label": label}, samples


def crowd():
    for path in sorted((DATA / "tarteel_users" / "wav").glob("*.wav")):
        surah, ayah = path.stem.split("_")[:2]
        yield ({"id": path.stem, "who": path.stem, "surah": int(surah), "ayah": int(ayah)},
               lambda path=path: load(path))


def main() -> int:
    name, k, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    listener = SecondListener()
    source = {"qdat": qdat, "qari": qari, "retasy": learners, "crowd": crowd}[name]
    with open(DATA / f"held_{name}_{k}.jsonl", "w", encoding="utf-8") as out:
        for at, (meta, samples) in enumerate(source()):
            if at % n != k:
                continue
            samples = samples()[:int(MAX_SECONDS * SAMPLE_RATE)]
            if len(samples) < SAMPLE_RATE // 5:
                continue
            meta["runs"] = [astuple(run) for run in listener.hear(samples)[1]]
            out.write(json.dumps(meta, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
