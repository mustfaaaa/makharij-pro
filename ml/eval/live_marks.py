"""Does the live page mark a word that the result then calls right?

A learner began Al-Furqan 4, saw وَقَالَ underlined while still reading, and found nothing
about it on the result. The mark was wrong, and a learner who sees one stops to
repeat a word that was right.

Streams short recitations through /sessions/stream (see live_recitation.py) and
compares every word ever marked on the way with the result that follows. Each one
starts at another ayah, since the beginning of a recitation is where it went wrong.

* qari    two ayat in a row of eight Qaris (ml/data/long), and Al-Furqan 4-5
* crowd   one ayah of an ordinary person (ml/data/tarteel_users)

    for k in 0 1 2 3: python ml/eval/live_marks.py <qari|crowd> k 4 [how many] [pace]

pace 1 is the speed of the recitation. Writes ml/data/live_marks_<who>_<k>.jsonl;
`python ml/eval/live_marks.py report qari` adds them up.
"""
from __future__ import annotations

import json
import random
import sys
from pathlib import Path

import librosa
import numpy as np
from fastapi.testclient import TestClient

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "ml" / "eval"))
from live_recitation import DATA, SR, app, recording, stream  # noqa: E402
from app import reference_words, second_listener  # noqa: E402
from app.phoneme_analysis_service import PhonemeAnalysisService  # noqa: E402

STARTS = (2, 3, 4, 5, 6, 8, 9, 10, 11, 13, 16, 18)


def cases(who: str, service):
    """(name, surah, first ayah, samples)."""
    if who == "crowd":
        files = sorted((DATA / "tarteel_users" / "wav").glob("*.wav"))
        random.Random(11).shuffle(files)
        for path in files:
            surah, ayah = map(int, path.stem.split("_")[:2])
            seconds = librosa.get_duration(path=path)
            if 5 < seconds < 20:
                yield path.stem, surah, ayah, lambda path=path: librosa.load(path, sr=SR, mono=True)[0]
        return
    qaris = reference_words.ReferenceWordAudio(service)
    for qari in ("alafasy", "abdurrahmaan_as_sudais"):
        if all([qaris.fetch(qari, 25, ayah) for ayah in (4, 5)]):
            def furqan(qari=qari):
                first, second = (librosa.load(qaris.clip_path(qari, 25, a), sr=SR, mono=True)[0] for a in (4, 5))
                return np.concatenate([first, np.zeros(SR // 2, np.float32), second])
            yield qari, 25, 4, furqan
    for start in STARTS:
        for folder in sorted((DATA / "long").iterdir()):
            yield folder.name, 2, start, lambda f=folder.name, a=start: recording(f, 2, a, a + 1)[0]


def compared(messages) -> dict | None:
    result = messages[-1]
    if result["type"] != "result":
        return None
    final = {(w["surah_number"], w["ayah_number"], w["word_index"]): w for w in result["words"]}
    ever, now = {}, {}
    for m in messages:
        for w in m["words"] if m["type"] == "ayah_result" else ():
            place = (m["surah"], m["ayah"], w["word_index"])
            now[place] = w["error_type"] if not w["correct"] else None
            if not w["correct"]:
                ever.setdefault(place, [w["word"], w["error_type"], round(m["at"], 1)])
    first = min((p for p, w in final.items() if w["recited"]), default=None)
    flagged = lambda place: place in final and final[place]["recited"] and final[place]["flagged"]     # noqa: E731
    return {"checked": len(now), "result_flags": sum(w["recited"] and w["flagged"] for w in final.values()),
            "marked": len(ever), "marked_too": sum(map(flagged, ever)),
            "wrongly": [[*p, *what, p == first, now[p] is not None] for p, what in ever.items() if not flagged(p)],
            "delay": [round(m["at"] - final[(m["surah"], m["ayah"], w["word_index"])]["end_sec"], 1)
                      for m in messages if m["type"] == "ayah_result" for w in m["words"]
                      if (m["surah"], m["ayah"], w["word_index"]) in final
                      and final[(m["surah"], m["ayah"], w["word_index"])]["recited"]]}


def report(who: str) -> None:
    rows = [json.loads(line) for path in sorted(DATA.glob(f"live_marks_{who}_[0-9].jsonl"))
            for line in open(path, encoding="utf-8")]
    wrongly = [(r["name"], *w) for r in rows for w in r["wrongly"]]
    marked = {k: sum(r[k] for r in rows) for k in ("checked", "result_flags", "marked", "marked_too")}
    print(json.dumps({"recitations": len(rows), **marked, "marked_but_right": len(wrongly),
                      "... the first word": sum(w[-2] for w in wrongly), "... still marked at the end": sum(w[-1] for w in wrongly),
                      "recitations_with_one": sum(bool(r["wrongly"]) for r in rows),
                      "seconds_from_word_to_verdict": float(np.median([d for r in rows for d in r["delay"]]))}, indent=1))
    for w in wrongly:
        print(*w)


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    if sys.argv[1] == "report":
        report(sys.argv[2])
        return 0
    who, k, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    many = int(sys.argv[4]) if len(sys.argv) > 4 else 48
    pace = float(sys.argv[5]) if len(sys.argv) > 5 else 1.0
    service = PhonemeAnalysisService()
    chosen = [c for c, _ in zip(cases(who, service), range(many))][k::n]
    with TestClient(app(service, second_listener.load())) as client, \
            open(DATA / f"live_marks_{who}_{k}.jsonl", "w", encoding="utf-8") as out:
        for name, surah, ayah, load in chosen:
            messages = stream(client, load(), {"surah_number": surah, "from_ayah": ayah, "end_surah": 114}, pace)
            found = compared(messages)
            if found:
                out.write(json.dumps({"name": name, "from": [surah, ayah], **found}, ensure_ascii=False) + "\n")
                out.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
