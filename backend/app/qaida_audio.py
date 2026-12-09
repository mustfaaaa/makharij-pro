"""The Qari's recordings for the Noorani Qaida lessons.

A letter on its own (ب), a syllable (بَ بِ بُ) or a joined form is not in any
ayah, so it cannot be cut out of the reference recitations the way a Quran word
is (reference_words.py). These recordings are added by hand: one file per
lesson item, named after the item's id in the app's lesson content
(frontend/assets/qaida/qaida.json), in static/qaida/. For example
static/qaida/mufradaat-baa.mp3.

Nothing here invents audio. An item without a file is reported as missing, the
app says so, and that item cannot be scored.
"""
from __future__ import annotations

import re
from pathlib import Path

import librosa
import numpy as np

QAIDA_DIR = Path(__file__).resolve().parent / "static" / "qaida"
SAMPLE_RATE = 16_000
EXTENSIONS = (".mp3", ".m4a", ".wav", ".ogg", ".opus", ".flac")

# Item ids are lower-case words joined by hyphens. Anything else is refused
# before it can reach the filesystem.
ITEM_ID = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")


class QaidaAudio:
    def __init__(self, directory: Path = QAIDA_DIR):
        self._dir = directory

    def available(self) -> dict[str, str]:
        """{item_id: file name} for every recording present."""
        if not self._dir.is_dir():
            return {}
        found: dict[str, str] = {}
        for path in sorted(self._dir.iterdir()):
            if path.is_file() and path.suffix.lower() in EXTENSIONS and ITEM_ID.match(path.stem):
                found.setdefault(path.stem, path.name)
        return found

    def path(self, item_id: str) -> Path | None:
        if not ITEM_ID.match(item_id or ""):
            return None
        name = self.available().get(item_id)
        return self._dir / name if name else None

    def samples(self, item_id: str) -> np.ndarray | None:
        """The recording as 16 kHz mono floats, or None if there is none."""
        path = self.path(item_id)
        if path is None:
            return None
        y, _ = librosa.load(str(path), sr=SAMPLE_RATE, mono=True)
        return y.astype(np.float32, copy=False)


# ── Cutting one recorded take per lesson into its items ─────────────────────
#
# Recording 288 separate files is a chore nobody finishes. The recording
# script asks for one take per lesson instead, every item said once, in order,
# with about two seconds of silence after each. The items are then the voiced
# stretches between the N-1 longest silences: inside an item (بَ بِ بُ) the
# reciter only breathes, so those pauses are shorter, and choosing the longest
# gaps -- rather than any gap over a fixed length -- copes with a reciter whose
# "two seconds" are really one.

FRAME_SEC = 0.02
HOP_SEC = 0.01
CUT_PAD_BEFORE_SEC = 0.12
CUT_PAD_AFTER_SEC = 0.18


class SplitError(ValueError):
    """The take cannot be cut into the expected number of items with confidence."""


def _levels(samples: np.ndarray) -> tuple[np.ndarray, float, float]:
    """Frame levels in dB, the level a sound must reach, and the level it fades out to.

    Two thresholds (hysteresis): a sound starts where it is clearly louder
    than the room, but runs on until it has faded to just above the room, so
    the soft end of a word (a released ف, a fading madd) stays in the clip.
    """
    frame, hop = int(FRAME_SEC * SAMPLE_RATE), int(HOP_SEC * SAMPLE_RATE)
    rms = librosa.feature.rms(y=samples, frame_length=frame, hop_length=hop, center=True)[0]
    db = 20 * np.log10(np.maximum(rms, 1e-6))
    noise, peak = float(np.percentile(db, 10)), float(np.percentile(db, 99.5))
    loud = max(noise + 10.0, peak - 38.0)
    fade = max(noise + 4.0, loud - 14.0)
    return db, loud, fade


def _voiced_frames(db: np.ndarray, loud: float) -> np.ndarray:
    voiced = db >= loud
    # Close blips of silence shorter than 60 ms inside a sound.
    gap = int(0.06 / HOP_SEC)
    run_start = None
    for i, v in enumerate(voiced):
        if not v and run_start is None:
            run_start = i
        elif v and run_start is not None:
            if i - run_start <= gap and run_start > 0:
                voiced[run_start:i] = True
            run_start = None
    return voiced


def split_take(samples: np.ndarray, count: int) -> list[tuple[int, int]]:
    """Sample ranges of `count` items in one take, padded for playback.

    Raises SplitError when the pauses between items cannot be told apart from
    the pauses inside them.
    """
    samples = np.asarray(samples, dtype=np.float32).reshape(-1)
    db, loud, fade = _levels(samples)
    voiced = _voiced_frames(db, loud)
    idx = np.flatnonzero(voiced)
    if idx.size == 0:
        raise SplitError("nothing was heard in this take")
    # Voiced runs as (first frame, last frame).
    breaks = np.flatnonzero(np.diff(idx) > 1)
    starts = np.concatenate([[idx[0]], idx[breaks + 1]])
    ends = np.concatenate([idx[breaks], [idx[-1]]])
    # Drop specks shorter than 50 ms (a click, a breath).
    keep = (ends - starts + 1) * HOP_SEC >= 0.05
    starts, ends = starts[keep], ends[keep]
    gaps = (starts[1:] - ends[:-1]) * HOP_SEC  # silence between consecutive runs, seconds

    if count == 1:
        cut = []
    else:
        if gaps.size < count - 1:
            raise SplitError(f"found {gaps.size + 1} separate sounds, expected {count} items -- "
                             "leave a clear two-second pause after every item")
        cut = sorted(np.argsort(gaps)[::-1][:count - 1])
        chosen = gaps[cut]
        rest = np.delete(gaps, cut)
        shortest = float(chosen.min())
        if shortest < 0.45:
            raise SplitError(f"the pause after one item is only {shortest:.2f}s -- "
                             "leave about two seconds after every item")
        if rest.size and shortest < 1.4 * float(rest.max()):
            raise SplitError(f"a pause between items ({shortest:.2f}s) is hardly longer than a pause "
                             f"inside an item ({float(rest.max()):.2f}s) -- pause longer between items")

    bounds = [-1, *cut, len(starts) - 1]
    items = [(int(starts[a + 1]), int(ends[b])) for a, b in zip(bounds[:-1], bounds[1:])]
    hop = int(HOP_SEC * SAMPLE_RATE)
    ranges = []
    for k, (first, last) in enumerate(items):
        # Let each item run on through its fade, but never past the middle of a pause.
        floor = (items[k - 1][1] + first) // 2 if k else 0
        ceiling = (last + items[k + 1][0]) // 2 if k + 1 < len(items) else db.size - 1
        while first - 1 > floor and db[first - 1] >= fade:
            first -= 1
        while last + 1 < ceiling and db[last + 1] >= fade:
            last += 1
        start = max(0, first * hop - int(CUT_PAD_BEFORE_SEC * SAMPLE_RATE))
        end = min(samples.size, (last + 1) * hop + int(CUT_PAD_AFTER_SEC * SAMPLE_RATE))
        length = (end - start) / SAMPLE_RATE
        if length > 8.0:
            raise SplitError(f"item {len(ranges) + 1} runs {length:.1f}s -- a pause was missed")
        ranges.append((start, end))
    return ranges
