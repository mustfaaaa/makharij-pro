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

# A short sound this far below the take's speech is a click, a tap on the
# phone or a breath, not a syllable: in the recorded takes the noise sits 20 to
# 35 dB below speech, while the shortest real syllables (a, i, u) are as loud
# as the rest. Such a speck does not end a pause.
SPECK_MAX_SEC = 0.3
SPECK_BELOW_SPEECH_DB = 15.0

# The longest item, a five-letter Muqatta'aat (Kaaf Haa Yaa Ain Saad) with the
# full madd on every name, runs about nine seconds.
MAX_ITEM_SEC = 12.0

# How far before its first loud sound an item may begin.
MAX_SOFT_START_SEC = 0.25

# With the item's parts known, a pause shorter than this is never a cut.
MIN_CUT_BY_PARTS_SEC = 0.7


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


def _runs(db: np.ndarray, voiced: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Voiced runs as (first frame, last frame), without faint specks."""
    idx = np.flatnonzero(voiced)
    if idx.size == 0:
        raise SplitError("nothing was heard in this take")
    breaks = np.flatnonzero(np.diff(idx) > 1)
    starts = np.concatenate([[idx[0]], idx[breaks + 1]])
    ends = np.concatenate([idx[breaks], [idx[-1]]])
    # Drop specks shorter than 50 ms (a click, a breath).
    keep = (ends - starts + 1) * HOP_SEC >= 0.05
    starts, ends = starts[keep], ends[keep]
    # And short sounds far quieter than the speech around them.
    lengths = (ends - starts + 1) * HOP_SEC
    peaks = np.array([db[a:b + 1].max() for a, b in zip(starts, ends)])
    speech = peaks[lengths >= SPECK_MAX_SEC]
    if speech.size:
        faint = (lengths < SPECK_MAX_SEC) & (peaks < float(np.median(speech)) - SPECK_BELOW_SPEECH_DB)
        if not faint.all():
            starts, ends = starts[~faint], ends[~faint]
    return starts, ends


def _cut_at_longest_pauses(gaps: np.ndarray, count: int) -> list[int]:
    """Indices of the `count`-1 longest pauses, when they stand clear of the rest."""
    if gaps.size < count - 1:
        raise SplitError(f"found {gaps.size + 1} separate sounds, expected {count} items -- "
                         "leave a clear two-second pause after every item")
    cut = sorted(int(i) for i in np.argsort(gaps)[::-1][:count - 1])
    chosen = gaps[cut]
    rest = np.delete(gaps, cut)
    shortest = float(chosen.min())
    if shortest < 0.45:
        raise SplitError(f"the pause after one item is only {shortest:.2f}s -- "
                         "leave about two seconds after every item")
    if rest.size and shortest < 1.4 * float(rest.max()):
        raise SplitError(f"a pause between items ({shortest:.2f}s) is hardly longer than a pause "
                         f"inside an item ({float(rest.max()):.2f}s) -- pause longer between items")
    return cut


def _cut_by_parts(gaps: np.ndarray, parts: list[int]) -> list[int] | None:
    """The cuts when every part of every item was heard as one separate sound.

    A Mashq item such as "Jeem, Zaay" is two letter names, and a reciter may
    pause inside it about as long as after it, so the longest pauses cannot
    find the cuts. When the take holds exactly as many sounds as the items have
    parts, the cuts are fixed by counting -- and each must still be a real pause.
    """
    if not parts or any(p < 1 for p in parts) or gaps.size + 1 != sum(parts):
        return None
    cut = [int(i) - 1 for i in np.cumsum(parts)[:-1]]
    if any(gaps[i] < MIN_CUT_BY_PARTS_SEC for i in cut):
        return None
    return cut


def split_take(samples: np.ndarray, count: int, parts: list[int] | None = None) -> list[tuple[int, int]]:
    """Sample ranges of `count` items in one take, padded for playback.

    `parts`, when given, is how many separately spoken parts each item has
    (two letter names, three syllables); it is used only when the pauses
    alone cannot place the cuts.

    Raises SplitError when the pauses between items cannot be told apart from
    the pauses inside them.
    """
    samples = np.asarray(samples, dtype=np.float32).reshape(-1)
    db, loud, fade = _levels(samples)
    starts, ends = _runs(db, _voiced_frames(db, loud))
    gaps = (starts[1:] - ends[:-1]) * HOP_SEC  # silence between consecutive runs, seconds

    if count == 1:
        cut: list[int] = []
    else:
        try:
            cut = _cut_at_longest_pauses(gaps, count)
        except SplitError:
            by_parts = _cut_by_parts(gaps, parts) if parts and len(parts) == count else None
            if by_parts is None:
                raise
            cut = by_parts

    bounds = [-1, *cut, len(starts) - 1]
    items = [(int(starts[a + 1]), int(ends[b])) for a, b in zip(bounds[:-1], bounds[1:])]
    hop = int(HOP_SEC * SAMPLE_RATE)
    ranges = []
    for k, (first, last) in enumerate(items):
        # Let each item run on through its fade, but never past the middle of a pause.
        floor = (items[k - 1][1] + first) // 2 if k else 0
        ceiling = (last + items[k + 1][0]) // 2 if k + 1 < len(items) else db.size - 1
        # A word starts sharply; only its end fades. Reaching back further would
        # pull in the breath or the tap that came before the item.
        floor = max(floor, first - int(MAX_SOFT_START_SEC / HOP_SEC))
        while first - 1 > floor and db[first - 1] >= fade:
            first -= 1
        while last + 1 < ceiling and db[last + 1] >= fade:
            last += 1
        start = max(0, first * hop - int(CUT_PAD_BEFORE_SEC * SAMPLE_RATE))
        end = min(samples.size, (last + 1) * hop + int(CUT_PAD_AFTER_SEC * SAMPLE_RATE))
        length = (end - start) / SAMPLE_RATE
        if length > MAX_ITEM_SEC:
            raise SplitError(f"item {len(ranges) + 1} runs {length:.1f}s -- a pause was missed")
        ranges.append((start, end))
    return ranges
