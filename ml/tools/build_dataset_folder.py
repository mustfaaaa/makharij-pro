"""Lays every dataset the project used out in `dataset/` as files a person can
open and play: one folder per dataset, the audio sorted by split or label, and a
labels.csv next to it.

Nothing is downloaded and nothing existing is moved or changed. It reads:
  * QDAT from the Hugging Face cache (`load_dataset("obadx/qdat")` fills it)
  * the RetaSy learner corpus from ml/data/quranic_audio_dataset (ml/eval/README.md)
  * the Qari and Qaida recordings the backend already serves
  * the Quran-Lab phoneme files and the Tajweed table extracted from them

The Qari, Qaida and phoneme files are hard links, so they take no extra disk space.

    backend/.venv/Scripts/python.exe ml/tools/build_dataset_folder.py
"""
import csv
import os
import shutil
import sys
from collections import Counter
from pathlib import Path

import pyarrow as pa
import pyarrow.parquet as pq

sys.stdout.reconfigure(encoding="utf-8")

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "dataset"
QDAT_CACHE = Path.home() / ".cache/huggingface/datasets/obadx___qdat"
QDAT_MANIFEST = ROOT / "archive/ml/models/makharijpro_tajweed_model_v1/qdat_manifest.csv"
RETASY = ROOT / "ml/data/quranic_audio_dataset"
STATIC = ROOT / "backend/app/static"
PHONETICS = Path(r"C:\makharij_dataset\quran-tajweed-phonetics")

QDAT_DIR, RETASY_DIR = OUT / "1_qdat_training", OUT / "2_learners_testing"
QARI_DIR, QAIDA_DIR = OUT / "3_qari_recordings", OUT / "4_noorani_qaida"
TEXT_DIR = OUT / "5_phonemes_aur_tajweed_table"


def write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.stat().st_size != len(data):
        path.write_bytes(data)


def link(source: Path, target: Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists():
        return
    try:
        os.link(source, target)
    except OSError:  # another drive
        shutil.copy2(source, target)


def save_csv(path: Path, rows: list[dict]) -> None:
    # utf-8-sig so Excel shows the Arabic correctly.
    with path.open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def qdat() -> None:
    with QDAT_MANIFEST.open(encoding="utf-8") as f:
        split_of = {int(r["row_index"]): r for r in csv.DictReader(f)}
    files = sorted(QDAT_CACHE.glob("default/*/*/qdat-train-*.arrow"))
    if not files:
        raise SystemExit(f"QDAT is not in {QDAT_CACHE}")
    rows, index, used = [], 0, set()
    for file in files:
        with pa.memory_map(str(file)) as source:
            for batch in pa.ipc.open_stream(source):
                for r in batch.to_pylist():
                    kept = split_of.get(index)
                    if kept and kept["id"] != r["id"]:
                        raise SystemExit(f"row {index}: manifest {kept['id']} is not {r['id']}")
                    folder = kept["split"] if kept else "nikali_hui_duplicates"
                    mark = {k: "x" if r[k] is None or r[k] != r[k] else int(r[k])
                            for k in ("separate_tide", "the_tight_noon", "concealment")}
                    if kept:  # the training label, after the majority vote over duplicates
                        mark = {k: int(float(kept[k])) if kept[k] else "x" for k in mark}
                    stem = (f"{r['original_id']}_madd-{mark['separate_tide']}"
                            f"_ghunnah-{mark['the_tight_noon']}_ikhfa-{mark['concealment']}")
                    if (folder, stem) in used:
                        stem += f"_{r['id']}"
                    used.add((folder, stem))
                    write(QDAT_DIR / folder / f"{stem}.wav", r["audio"]["bytes"])
                    rows.append({
                        "file": f"{folder}/{stem}.wav", "split": folder,
                        "speaker": r["original_id"].split("_")[0],
                        "madd_1_sahi_0_ghalat": mark["separate_tide"],
                        "ghunnah_1_sahi_0_ghalat": mark["the_tight_noon"],
                        "ikhfa_1_sahi_0_ghalat": mark["concealment"],
                        "age": r["age"], "gender": "female" if r["gender"] else "male", "qdat_id": r["id"],
                    })
                    index += 1
    save_csv(QDAT_DIR / "labels.csv", rows)
    print("QDAT", len(rows), dict(Counter(r["split"] for r in rows)))


def retasy() -> None:
    with (RETASY / "evalset/manifest.csv").open(encoding="utf-8") as f:
        scored = {r["clip_id"]: r for r in csv.DictReader(f)}
    rows = []
    for file in sorted(RETASY.glob("train-*.parquet")):
        for batch in pq.ParquetFile(file).iter_batches(batch_size=256):
            for r in batch.to_pylist():
                clip = Path(r["audio"]["path"]).stem
                label, test = r["final_label"] or "no_label", scored.get(clip)
                if test:
                    folder = "sahi_tilawat" if test["label"] == "correct" else "ghalat_tilawat"
                    name = f"{folder}/surah{int(test['surah']):03d}_ayah{int(test['ayah']):03d}_{clip}.wav"
                else:
                    name = f"test_mein_istemal_nahi/{label}/{clip}.wav"
                write(RETASY_DIR / name, r["audio"]["bytes"])
                rows.append({
                    "file": name, "test_mein_istemal": "haan" if test else "nahi", "label": label,
                    "surah_number": test["surah"] if test else "", "ayah_number": test["ayah"] if test else "",
                    "surah": r["Surah"], "ayah_text": r["Aya"], "reciter": r["reciter_id"],
                    "country": r["reciter_country"], "gender": r["reciter_gender"], "age": r["reciter_age"],
                    "seconds": round((r["duration_ms"] or 0) / 1000, 2),
                })
    save_csv(RETASY_DIR / "labels.csv", rows)
    print("RetaSy", len(rows), dict(Counter(r["label"] for r in rows)),
          "test:", sum(r["test_mein_istemal"] == "haan" for r in rows))


def linked() -> None:
    for source, target in ((STATIC / "recitations", QARI_DIR), (STATIC / "qaida", QAIDA_DIR)):
        files = list(source.rglob("*.mp3"))
        for f in files:
            # Qaida clips are flat; group them by lesson (mufradaat-baa -> mufradaat/).
            inner = f.relative_to(source) if target == QARI_DIR else Path(f.stem.split("-")[0]) / f.name
            link(f, target / inner)
        print(target.name, len(files))
    texts = [PHONETICS / n for n in ("quran_phonetics.jsonl", "ayah_tokens.jsonl", "tokens.txt",
                                     "rulings.jsonl", "README.md", "LICENSE")]
    texts.append(ROOT / "backend/app/data/tajweed_reference.parquet")
    for f in texts:
        if f.exists():
            link(f, TEXT_DIR / ("Quran-Lab_" + f.name if f.name in ("README.md", "LICENSE") else f.name))
        else:
            print("missing:", f)


# One reciter, the same phrase, a rule kept and then missed. Chosen because the
# recogniser hears the difference too (a madd of 4 counts against 2, a held noon
# against a single one, an ikhfa against a plain noon); on most QDAT clips
# labelled wrong it does not.
SAMPLES = {
    "madd": ("train/s154_5_madd-1_ghunnah-1_ikhfa-1.wav", "train/s154_3_madd-0_ghunnah-1_ikhfa-1.wav"),
    "ghunnah": ("train/s27_10_madd-0_ghunnah-1_ikhfa-0.wav", "train/s27_7_madd-0_ghunnah-0_ikhfa-0.wav"),
    "ikhfa": ("train/s158_2_madd-0_ghunnah-1_ikhfa-1.wav", "train/s158_6_madd-1_ghunnah-1_ikhfa-0.wav"),
}


def samples() -> None:
    folder = OUT / "0_viva_namoone"
    shutil.rmtree(folder, ignore_errors=True)  # links only; the clips stay in 1_qdat_training
    for rule, pair in SAMPLES.items():
        for word, clip in zip(("sahi", "ghalat"), pair):
            link(QDAT_DIR / clip, folder / f"{rule}_{word}.wav")


if __name__ == "__main__":
    qdat()
    retasy()
    linked()
    samples()
