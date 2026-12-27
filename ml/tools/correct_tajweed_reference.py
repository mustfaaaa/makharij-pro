"""Put right what the extracted Tajweed table has wrong, from the sounds the app
itself judges a recitation by (ordered_quran_phonemes.json).

The table and those sounds agree on 99.8% of the Quran's words. Where they do
not, the table is wrong in one of four ways, each found by comparing every word:

  * In ten ayat it cuts the ayah into other words than are written (2:181 بَعْدَ مَا
    as two), so every word after that has its neighbour's rules.
  * The letters that open some surahs (الٓمٓ, يسٓ) have no rule, or a madd of two
    counts for one of six.
  * A clear noon (izhar: أَنْعَمْتَ, عَذَابٌ أَلِيمٌ) is listed as a ghunnah, "asl". The hum
    is what izhar leaves out, and the app calls it a mistake there.
  * A noon turned into a meem (iqlab: مِنۢ بَعْدِ) is listed as ikhfa.

37:130 is given its fourth word, so that the table has every word the app shows.

Running it again changes nothing. Run:
    backend/.venv/Scripts/python.exe ml/tools/correct_tajweed_reference.py
"""
from __future__ import annotations

import json
import sqlite3
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "backend"))

from app.tajweed_diff import runs                                                  # noqa: E402
from app.tajweed_reference import DB_PATH, basmala_prefix_len, is_sign              # noqa: E402
from app.word_mapping import WordMapper                                            # noqa: E402

SOUNDS = REPO / "backend" / "models_cache" / "quran-lab-zipformer" / "ordered_quran_phonemes.json"
PARQUET_PATH = DB_PATH.with_suffix(".parquet")

LETTERS = {
    "aqsal_halq": "ءه", "wasat_al_halq": "عح", "adnal_halq": "غخ", "aqsal_lisan_qaf": "ق", "aqsal_lisan_kaf": "ك",
    "wasat_al_lisan": "جشي", "janib_al_lisan": "ض", "taraf_al_lisan_lam": "ل", "taraf_al_lisan_noon": "ن",
    "taraf_al_lisan_reh": "ر", "taraf_al_lisan_tdt": "طدت", "taraf_al_lisan_szs": "صزس",
    "taraf_al_lisan_thdhz": "ظذث", "batn_ush_shafah": "ف", "ash_shafatain": "بمو",
}
MAKHRAJ = {letter: makhraj for makhraj, letters in LETTERS.items() for letter in letters}
HEAVY = set("خصضغطقظ")
IQLAB = "\u06e2"                    # the small meem over a noon or a tanween
SPLIT = (37, 130)
# More words than this out of step with their sounds, and the ayah was cut differently.
OUT_OF_STEP = 4


def makharij(sounds: str) -> list[str]:
    return list(dict.fromkeys(MAKHRAJ[ch] for ch in sounds if ch in MAKHRAJ))


def madd(sounds: str) -> int:
    longest = max((n for ch, n in runs(sounds) if ch in "اۥۦ"), default=0)
    return 0 if longest < 2 else 2 if longest < 4 else 4 if longest < 6 else 6


def hum(written: str, sounds: str) -> str | None:
    """Which ghunnah the word has: a held noon or meem, a hidden one, or one merged."""
    heard = runs(sounds)
    if any(ch in "من" and n >= 3 for ch, n in heard):
        return "idgham" if heard[0][0] in "من" and heard[0][1] >= 3 else "mushaddadah"
    if heard and heard[0][0] in "يو" and heard[0][1] >= 3:
        return "idgham"
    if "۾" in sounds and IQLAB in written:
        return "iqlab"
    return "ikhfa" if "ں" in sounds or "۾" in sounds else None


def heavy(sounds: str) -> bool:
    if HEAVY & set(sounds):
        return True
    for i, ch in enumerate(sounds):
        if ch == "ر":
            after = sounds[i + 1:].lstrip("ر")[:1]
            before = next((c for c in reversed(sounds[:i]) if c in "َُِاۥۦ"), "")
            if after in ("َ", "ُ") or (after != "ِ" and before in ("َ", "ُ", "ا", "ۥ")):
                return True
    return False


def from_sounds(written: str, sounds: str) -> dict:
    points = makharij(sounds)
    length, kind = madd(sounds), hum(written, sounds)
    pull = "ڇ" in sounds
    return {
        "makhraj": points[0], "makhraj_set": json.dumps(points, separators=(",", ":")),
        "has_ghunnah": int(kind is not None), "ghunnah_type": kind,
        "has_shaddah": int("\u0651" in written),
        "has_madd": int(length > 0), "madd_length": length,
        "has_qalqalah": int(pull),
        "qalqalah_class": ("kubra" if sounds.endswith("ڇ") else "sughra") if pull else None,
        "has_tafkheem": int(heavy(sounds)), "tafkheem_class": "mofakham" if heavy(sounds) else "moraqaq",
    }


def main() -> int:
    mapper = WordMapper(json.loads(SOUNDS.read_text(encoding="utf-8")))
    db = sqlite3.connect(DB_PATH)
    db.row_factory = sqlite3.Row
    counts = dict.fromkeys(("izhar", "iqlab", "opening letters", "other ayat's words", "madd"), 0)

    def write(row, new: dict, why: str):
        changed = {k: v for k, v in new.items() if row[k] != v}
        if changed:
            db.execute(f"UPDATE tajweed_word SET {', '.join(f'{k}=?' for k in changed)} "
                       "WHERE surah=? AND ayah=? AND word_index=?",
                       (*changed.values(), row["surah"], row["ayah"], row["word_index"]))
            counts[why] += 1

    surah, ayah = SPLIT
    last = db.execute("SELECT * FROM tajweed_word WHERE surah=? AND ayah=? ORDER BY word_index", SPLIT).fetchall()
    if len(last) == 3:
        fourth = dict(last[2]) | {"word_index": 4, "word_ar": "يَاسِينَ", "word_tr": "yāsīna"}
        db.execute(f"INSERT INTO tajweed_word ({', '.join(fourth)}) VALUES ({', '.join('?' * len(fourth))})",
                   tuple(fourth.values()))
        db.execute("UPDATE tajweed_word SET word_ar='إِلْ', word_tr='il' WHERE surah=? AND ayah=? AND word_index=3", SPLIT)

    for surah, ayah in db.execute("SELECT DISTINCT surah, ayah FROM tajweed_word").fetchall():
        rows = db.execute("SELECT * FROM tajweed_word WHERE surah=? AND ayah=? ORDER BY word_index",
                          (surah, ayah)).fetchall()
        words = [w for w in mapper.words(surah, ayah)[basmala_prefix_len(surah, ayah):] if not is_sign(w[0])]
        if len(words) != len(rows):
            print(f"{surah}:{ayah} has {len(words)} words and {len(rows)} rows", file=sys.stderr)
            return 1
        right = [from_sounds(written, sounds) for written, sounds in words]
        shifted = sum(r["makhraj"] != new["makhraj"] for r, new in zip(rows, right)) > OUT_OF_STEP
        for (written, sounds), row, new in zip(words, rows, right):
            opening = not set("\u064b\u064c\u064d\u064e\u064f\u0650\u0651\u0652") & set(written) and "\u0653" in written
            if shifted or (surah, ayah) == SPLIT:
                write(row, new, "other ayat's words")
            elif opening:
                write(row, new, "opening letters")
            elif row["ghunnah_type"] == "asl":
                write(row, {k: new[k] for k in ("has_ghunnah", "ghunnah_type")}, "izhar")
            elif row["ghunnah_type"] == "ikhfa" and new["ghunnah_type"] == "iqlab":
                write(row, {"ghunnah_type": "iqlab"}, "iqlab")
            elif row["madd_length"] < new["madd_length"]:
                write(row, {k: new[k] for k in ("has_madd", "madd_length")}, "madd")
    db.commit()
    db.execute("VACUUM")

    try:
        import pandas as pd
        pd.read_sql("SELECT * FROM tajweed_word ORDER BY surah, ayah, word_index", db).to_parquet(PARQUET_PATH, index=False)
    except ImportError:
        print("pandas or pyarrow is missing: the .parquet copy was left as it was", file=sys.stderr)
    db.close()
    print("words put right:", counts)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
