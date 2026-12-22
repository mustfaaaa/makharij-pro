"""Cut each recorded Noorani Qaida lesson into its items, for the app.

Not how the app's recordings are made any more: since 2026-12-22 every item is
read by one Qari (backend/app/static/qaida/README.md). This is for a reader of
your own instead, and replaces his files, so it writes only with --replace.

The recording script (docs/Noorani-Qaida-recording-script.pdf) asks for one
take per lesson: every item read once, in order, with about two seconds of
silence after each. Put those takes in backend/qaida_takes/, named after the
lesson (mufradaat.m4a, harakaat.mp3 ...), then from the repository root:

    backend/.venv/Scripts/python.exe -I scripts/split_qaida_takes.py --replace

Each lesson is cut at its pauses into exactly as many clips as the lesson has
items, and the clips are written to backend/app/static/qaida/<item id>.mp3,
where the app finds them. A take whose pauses do not give that count is not
cut at all: the report says which lesson to record again, and nothing of it is
written, so a half-cut lesson never puts the wrong sound under an item.

    --lesson ID     only this lesson (repeatable)
    --replace       write the clips, over the Qari's
    --dry-run       report what would be cut, write nothing (also without --replace)
    --status        list which lessons and items still have no recording

Decoding .m4a needs ffmpeg on PATH; .wav, .mp3 and .flac do not.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import warnings
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "backend"))

import librosa  # noqa: E402
import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402

from app.qaida_audio import EXTENSIONS, QAIDA_DIR, SAMPLE_RATE, QaidaAudio, SplitError, split_take  # noqa: E402

# .m4a goes through audioread (ffmpeg); librosa warns about that route every time.
warnings.filterwarnings("ignore", message="PySoundFile failed")
warnings.filterwarnings("ignore", category=FutureWarning, module="librosa")

CONTENT = ROOT / "frontend" / "assets" / "qaida" / "qaida.json"
TAKES = ROOT / "backend" / "qaida_takes"
PEAK = 10 ** (-1.0 / 20)  # normalise every clip to -1 dBFS so items play at one loudness
FADE_SEC = 0.01


def lessons_to_record() -> list[dict]:
    """Lessons with at least one item the Qari must record, items in reading order.

    Items marked audio "word" are cut from the Quran recitations the app
    already has, so they are not in any take.
    """
    content = json.loads(CONTENT.read_text(encoding="utf-8"))
    out = []
    for stage in content["stages"]:
        for lesson in stage["lessons"]:
            items = [i for i in lesson["items"] if i.get("audio") != "word"]
            if items:
                out.append({"id": lesson["id"], "title": lesson["title"], "items": items})
    return out


def spoken_parts(item: dict) -> int:
    """How many separately spoken parts the item has, from its reading.

    "Jeem, Zaay" is two letter names and "ba bi bu" three syllables. Only a
    hint: a reciter may join them, and then the take is cut at its pauses alone.
    """
    return max(1, len([p for p in re.split(r"[,\s]+", item.get("reading", "")) if p]))


def find_take(lesson_id: str) -> Path | None:
    for ext in EXTENSIONS:
        path = TAKES / f"{lesson_id}{ext}"
        if path.is_file():
            return path
    return None


def clip(audio: np.ndarray, rate: int) -> np.ndarray:
    audio = audio.astype(np.float32, copy=True)
    peak = float(np.max(np.abs(audio))) or 1.0
    audio *= PEAK / peak
    n = min(int(FADE_SEC * rate), audio.size // 4)  # a short fade, so a clip never starts on a click
    if n:
        ramp = np.linspace(0.0, 1.0, n, dtype=np.float32)
        audio[:n] *= ramp
        audio[-n:] *= ramp[::-1]
    return audio


def cut_lesson(lesson: dict, take: Path, dry_run: bool) -> tuple[bool, str]:
    try:
        audio, rate = librosa.load(str(take), sr=None, mono=True)
    except Exception as exc:  # noqa: BLE001 - any decoder failure is reported the same way
        return False, f"could not read {take.name} ({exc.__class__.__name__}); export it as .wav or .mp3"
    analysis = librosa.resample(audio, orig_sr=rate, target_sr=SAMPLE_RATE) if rate != SAMPLE_RATE else audio
    items = lesson["items"]
    try:
        ranges = split_take(analysis, len(items), parts=[spoken_parts(i) for i in items])
    except SplitError as exc:
        return False, f"not cut: {exc}"

    scale = rate / SAMPLE_RATE
    lengths = [(b - a) / SAMPLE_RATE for a, b in ranges]
    if not dry_run:
        QAIDA_DIR.mkdir(parents=True, exist_ok=True)
        for item, (a, b) in zip(items, ranges):
            target = QAIDA_DIR / f"{item['id']}.mp3"
            sf.write(str(target), clip(audio[int(a * scale):int(b * scale)], rate), rate, format="MP3")
            for ext in EXTENSIONS:  # another file for this item would be served instead
                other = QAIDA_DIR / f"{item['id']}{ext}"
                if ext != ".mp3" and other.exists():
                    print(f"    note: {other.name} is also there and is served first -- remove it to use the new cut")
    verb = "would write" if dry_run else "wrote"
    return True, f"{verb} {len(items)} clips, {min(lengths):.1f}-{max(lengths):.1f}s each"


def status() -> int:
    present = QaidaAudio().available()
    missing_total = 0
    for lesson in lessons_to_record():
        missing = [i["id"] for i in lesson["items"] if i["id"] not in present]
        missing_total += len(missing)
        take = find_take(lesson["id"])
        state = "complete" if not missing else f"{len(missing)} of {len(lesson['items'])} missing"
        print(f"{lesson['id']:<16} {state:<20} take: {take.name if take else '-'}")
        if missing and len(missing) < len(lesson["items"]):
            print("    " + ", ".join(missing))
    print(f"\n{missing_total} items still have no Qari recording.")
    return 0


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--lesson", action="append", help="only this lesson id (repeatable)")
    parser.add_argument("--replace", action="store_true", help="write the clips, over the Qari's")
    parser.add_argument("--dry-run", action="store_true", help="report, write nothing (also without --replace)")
    parser.add_argument("--status", action="store_true", help="list missing recordings")
    args = parser.parse_args()
    if args.status:
        return status()

    lessons = lessons_to_record()
    if args.lesson:
        known = {lesson["id"] for lesson in lessons}
        unknown = [x for x in args.lesson if x not in known]
        if unknown:
            print("No recorded lesson called: " + ", ".join(unknown))
            print("Lessons to record: " + ", ".join(sorted(known)))
            return 2
        lessons = [lesson for lesson in lessons if lesson["id"] in args.lesson]

    if not TAKES.is_dir():
        print(f"Put the lesson recordings in {TAKES.relative_to(ROOT)} first (mufradaat.m4a, ...).")
        return 1

    failed = 0
    for lesson in lessons:
        take = find_take(lesson["id"])
        if take is None:
            print(f"{lesson['id']:<16} no recording yet")
            continue
        ok, message = cut_lesson(lesson, take, args.dry_run or not args.replace)
        failed += not ok
        print(f"{lesson['id']:<16} {message}")
        if not ok:
            print(f"{'':<16} record {lesson['title']} again ({len(lesson['items'])} items), "
                  "with a clear two-second pause after every item")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
