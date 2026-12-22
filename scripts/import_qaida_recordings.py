"""Make the app's Noorani Qaida clips from the Qari's recordings.

    backend/.venv/Scripts/python.exe -I scripts/import_qaida_recordings.py FOLDER [--dry-run]

FOLDER holds the recordings as published, lesson-01.zip to lesson-17.zip, from
https://github.com/tahaaljabre/qaida-noorania-audio (the audio of Qamar Apps'
"Al Qaida Al Nooraniya", one mp3 per box of the book; CC BY-SA 4.0, see
qaida_recordings.py for who made it). For every item in RECORDINGS this takes
its clips, keeps the part where the item is read (qaida_cuts.json: seconds from
and to), joins the parts of an item that is read in several boxes, brings all to
one loudness and writes backend/app/static/qaida/<item id>.mp3.

A clip already there for an item is replaced. Clips of items that no longer
exist are listed, and removed with --prune.

The cut times were found by listening with the second recogniser for the item's
own sounds between the pauses of each clip, and each cut was listened to again.
"""
from __future__ import annotations

import argparse
import io
import json
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "scripts"), str(ROOT / "backend")]

import librosa  # noqa: E402
import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402

from app.qaida_audio import EXTENSIONS, QAIDA_DIR  # noqa: E402
from qaida_recordings import RECORDINGS  # noqa: E402

CUTS = ROOT / "scripts" / "qaida_cuts.json"
RATE = 44_100
BEFORE_SEC, AFTER_SEC = 0.05, 0.15      # kept around a reading, within the pause it stands in
FADE_SEC = 0.012
GAP_SEC = 0.35                          # between the parts of an item read in several boxes
PEAK = 10 ** (-1.0 / 20)                # -1 dBFS
CLIP_NAME = re.compile(r"\d{5}\.mp3")


def read_clips(folder: Path, wanted: set[str]) -> dict[str, np.ndarray]:
    found: dict[str, np.ndarray] = {}
    for path in sorted(folder.glob("lesson-*.zip")):
        with zipfile.ZipFile(path) as pack:
            for name in pack.namelist():
                if CLIP_NAME.fullmatch(name) and name[:5] in wanted:
                    audio, rate = sf.read(io.BytesIO(pack.read(name)), dtype="float32", always_2d=True)
                    mono = audio.mean(axis=1)
                    found[name[:5]] = mono if rate == RATE else librosa.resample(mono, orig_sr=rate, target_sr=RATE)
    return found


def part(audio: np.ndarray, start: float, end: float) -> np.ndarray:
    """One reading, faded at both ends, its loud parts at one level."""
    piece = audio[max(0, int((start - BEFORE_SEC) * RATE)):int((end + AFTER_SEC) * RATE)].copy()
    ramp = np.linspace(0.0, 1.0, int(FADE_SEC * RATE), dtype=np.float32)
    piece[:ramp.size] *= ramp
    piece[-ramp.size:] *= ramp[::-1]
    return piece * (0.2 / max(float(np.sqrt(np.percentile(piece ** 2, 90))), 1e-4))


def item_audio(parts: list[np.ndarray]) -> np.ndarray:
    gap = np.zeros(int(GAP_SEC * RATE), dtype=np.float32)
    joined = [parts[0]]
    for following in parts[1:]:
        joined += [gap, following]
    audio = np.concatenate(joined)
    return audio * (PEAK / float(np.max(np.abs(audio))))


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("folder", type=Path)
    parser.add_argument("--dry-run", action="store_true", help="check the clips, write nothing")
    parser.add_argument("--prune", action="store_true", help="remove clips of items that no longer exist")
    args = parser.parse_args()

    cuts = json.loads(CUTS.read_text(encoding="utf-8"))
    wanted = {clip for parts in RECORDINGS.values() for clip, _ in parts}
    if wanted - cuts.keys():
        print("no cut times for:", " ".join(sorted(wanted - cuts.keys())))
        return 1
    clips = read_clips(args.folder, wanted)
    if wanted - clips.keys():
        print("not in the folder:", " ".join(sorted(wanted - clips.keys())))
        return 1

    lengths = []
    for item, parts in RECORDINGS.items():
        audio = item_audio([part(clips[clip], *cuts[clip]) for clip, _ in parts])
        lengths.append(audio.size / RATE)
        if not args.dry_run:
            for ext in EXTENSIONS:
                (QAIDA_DIR / f"{item}{ext}").unlink(missing_ok=True)
            sf.write(str(QAIDA_DIR / f"{item}.mp3"), audio, RATE, format="MP3")
    print(f"{'checked' if args.dry_run else 'wrote'} {len(lengths)} items, "
          f"{min(lengths):.1f} to {max(lengths):.1f} s each, {sum(lengths) / 60:.1f} minutes in all")

    old = [p for p in sorted(QAIDA_DIR.iterdir()) if p.suffix in EXTENSIONS and p.stem not in RECORDINGS]
    if old:
        print(f"{len(old)} clips belong to no item{' and were removed' if args.prune and not args.dry_run else ''}:",
              " ".join(p.name for p in old))
        if args.prune and not args.dry_run:
            for path in old:
                path.unlink()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
