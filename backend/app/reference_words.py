"""Cuts a single word out of a reference Qari's recitation.

Being told an elongation was short is worth much more next to the sound of it
done properly. The results screen already plays back the reciter's own word --
this supplies the other half of the comparison, from the same word of the same
ayah.

The Qari clips are per *ayah*, so the word boundaries have to be found. They are
found the same way the app finds them in the user's own audio: the recognizer
returns a timestamp per token, and analyze_range attributes those to words. So
the Qari's word 4 is located by exactly the process that located the reciter's
word 4, which is what makes the two clips comparable rather than merely adjacent.

Timings are computed once per (qari, ayah) and cached on disk -- 258 clips at
roughly half a second each is a minute of work that should not repeat on every
request, or every restart.

The repository holds 15 surahs (Al-Fatihah and 101-114, 86 ayahs). Any other ayah
is fetched from everyayah.com the first time someone asks to hear it or a word of it, and
kept in reference_cache/ (not in git), so it is there without internet afterwards.
"""
import io
import json
import logging
import os
import threading
import urllib.request
from pathlib import Path

import librosa
import numpy as np
import soundfile as sf

from .quran_metadata import SURAH_AYAH_COUNTS
from .tajweed_reference import basmala_prefix_len

logger = logging.getLogger(__name__)

RECITATIONS_DIR = Path(__file__).resolve().parent / "static" / "recitations"
CACHE_PATH = Path(__file__).resolve().parent.parent / "models_cache" / "reference_word_timings.json"
FETCHED_DIR = Path(__file__).resolve().parent.parent / "reference_cache"
SOURCE = "https://everyayah.com/data/{folder}/{surah:03d}{ayah:03d}.mp3"
SOURCE_FOLDERS = {
    "abdurrahmaan_as_sudais": "Abdurrahmaan_As-Sudais_64kbps",
    "alafasy": "Alafasy_64kbps",
    "yasser_ad_dussary": "Yasser_Ad-Dussary_128kbps",
}
# The app waits 25 s for a word: this, and finding the word in the ayah.
FETCH_TIMEOUT_SEC = 10
MOST_BYTES = 30_000_000

SAMPLE_RATE = 16000

# The same padding the reciter's own playback uses, for the same reason: word
# timings mark where sound was detected, and a clip cut exactly on that boundary
# sounds clipped -- particularly on a Qari's long, softly-fading madd.
PADDING_SEC = 0.12
MIN_LENGTH_SEC = 0.05


class ReferenceWordAudio:
    """Serves per-word slices of the reference recitations."""

    def __init__(self, analysis_service, recitations_dir: Path = RECITATIONS_DIR,
                 cache_path: Path = CACHE_PATH, fetched_dir: Path = FETCHED_DIR):
        self._service = analysis_service
        self._dir = recitations_dir
        self._fetched_dir = fetched_dir
        # Timings of the fetched recordings are kept beside them, out of git.
        self._cache_paths = {False: cache_path, True: fetched_dir / "word_timings.json"}
        self._caches = {fetched: self._read(path) for fetched, path in self._cache_paths.items()}
        self._lock = threading.Lock()

    @staticmethod
    def _read(path: Path) -> dict[str, list]:
        if path.exists():
            try:
                return json.loads(path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                logger.warning("Reference word-timing cache unreadable, rebuilding on demand")
        return {}

    def available_qaris(self) -> list[str]:
        return sorted(p.name for p in self._dir.iterdir() if p.is_dir()) if self._dir.exists() else []

    def clip_path(self, qari_id: str, surah: int, ayah: int) -> Path:
        name = f"{surah:03d}{ayah:03d}.mp3"
        held = self._dir / qari_id / name
        if qari_id in SOURCE_FOLDERS and not held.is_file():
            return self._fetched_dir / qari_id / name
        return held

    def has(self, qari_id: str, surah: int, ayah: int) -> bool:
        return self.clip_path(qari_id, surah, ayah).is_file()

    def fetch(self, qari_id: str, surah: int, ayah: int) -> bool:
        """Have this ayah's recording, fetching it if need be. False when that fails."""
        if self.has(qari_id, surah, ayah):
            return True
        if qari_id not in SOURCE_FOLDERS or not 1 <= ayah <= SURAH_AYAH_COUNTS.get(surah, 0):
            return False
        path = self.clip_path(qari_id, surah, ayah)
        url = SOURCE.format(folder=SOURCE_FOLDERS[qari_id], surah=surah, ayah=ayah)
        with self._lock:
            if path.is_file():                                  # fetched meanwhile
                return True
            try:
                with urllib.request.urlopen(url, timeout=FETCH_TIMEOUT_SEC) as response:
                    data = response.read(MOST_BYTES + 1)
                if not (data[:3] == b"ID3" or data[:1] == b"\xff") or len(data) > MOST_BYTES:
                    raise OSError("not an mp3")
                path.parent.mkdir(parents=True, exist_ok=True)
                partial = path.with_suffix(".part")
                partial.write_bytes(data)
                os.replace(partial, path)
            except OSError as exc:
                logger.warning("Could not fetch %s: %s", url, exc)
                return False
        return True

    def available_ayahs(self, qari_id: str) -> list[str]:
        """Every ayah this Qari's words can be cut from, as "surah:ayah"."""
        folder = self._dir / qari_id
        if not folder.is_dir():
            return []
        found = []
        for path in folder.glob("*.mp3"):
            stem = path.stem
            if len(stem) == 6 and stem.isdigit():
                found.append((int(stem[:3]), int(stem[3:])))
        return [f"{surah}:{ayah}" for surah, ayah in sorted(found)]

    def timings(self, qari_id: str, surah: int, ayah: int) -> list[dict]:
        """[{word, start_sec, end_sec}] for every word of this ayah, cached.

        The Basmala shown before a surah's first ayah is not among them: these
        recordings do not have it, and the Qaida counts words without it.
        """
        key = f"{qari_id}:{surah}:{ayah}"
        path = self.clip_path(qari_id, surah, ayah)
        fetched = path.is_relative_to(self._fetched_dir)
        cache = self._caches[fetched]
        with self._lock:
            if key in cache:
                return cache[key]
            if not path.is_file():
                return []

            results = self._service.analyze_range(path.read_bytes(), surah, ayah, ayah)
            # One for every word, so that a word's place here is its place in the
            # ayah. A pause mark has no time, nor has a word merged into the next.
            timings = [
                {"word": r.display_word, "start_sec": r.start_sec if r.recited else 0.0,
                 "end_sec": r.end_sec if r.recited else 0.0, "silent": not r.expected_phonemes}
                for r in results[basmala_prefix_len(surah, ayah):]
            ]
            cache[key] = timings
            try:
                self._cache_paths[fetched].parent.mkdir(parents=True, exist_ok=True)
                self._cache_paths[fetched].write_text(
                    json.dumps(cache, ensure_ascii=False), encoding="utf-8")
            except OSError:
                logger.warning("Could not write the reference word-timing cache")
            return timings

    @staticmethod
    def _with_the_next(timings: list[dict], word: int) -> tuple[float, float]:
        """Where to hear a word that has no time of its own, being merged into the
        one after it (the min of "mim-mithlihi"): from the end of the word before
        it to the end of the word after it."""
        timed = [i for i, t in enumerate(timings) if t["end_sec"] > t["start_sec"]]
        before = [i for i in timed if i < word]
        after = [i for i in timed if i > word]
        if not after:
            return (timings[before[-1]]["start_sec"], timings[before[-1]]["end_sec"]) if before else (0.0, 0.0)
        start = timings[before[-1]]["end_sec"] if before else timings[after[0]]["start_sec"]
        return min(start, timings[after[0]]["start_sec"]), timings[after[0]]["end_sec"]

    def word_wav(self, qari_id: str, surah: int, ayah: int, word_index: int,
                 word_count: int = 1) -> bytes | None:
        """That word as a standalone WAV, or None if it can't be located.

        word_count > 1 gives the run of words from word_index on, as one
        unbroken clip: a rule that works across a word boundary (idgham,
        iqlab, ikhfa shafawi) is only heard when the two words are not cut
        apart.
        """
        timings = self.timings(qari_id, surah, ayah)
        last = word_index + max(1, word_count) - 1
        if not 0 <= word_index <= last < len(timings):
            return None
        start_sec, end_sec = timings[word_index]["start_sec"], timings[last]["end_sec"]
        if word_count == 1 and end_sec <= start_sec and not timings[word_index].get("silent"):
            start_sec, end_sec = self._with_the_next(timings, word_index)
        # A word merged into its neighbour (the min of "hablum-mim-masad") can
        # come back without a time of its own, as 0-0. In a run of words the
        # clip then reaches to the neighbour, so nothing said is cut off.
        if word_count > 1:
            if timings[last]["end_sec"] <= 0 and last + 1 < len(timings):
                end_sec = timings[last + 1]["start_sec"]
            if timings[word_index]["end_sec"] <= 0 and word_index > 0:
                start_sec = timings[word_index - 1]["end_sec"]
        if end_sec <= start_sec:
            return None

        y, _ = librosa.load(str(self.clip_path(qari_id, surah, ayah)), sr=SAMPLE_RATE, mono=True)
        start = max(0, int((start_sec - PADDING_SEC) * SAMPLE_RATE))
        end = min(len(y), int((end_sec + PADDING_SEC) * SAMPLE_RATE))
        if end - start < MIN_LENGTH_SEC * SAMPLE_RATE:
            return None

        buf = io.BytesIO()
        sf.write(buf, np.clip(y[start:end], -1.0, 1.0).astype(np.float32),
                 SAMPLE_RATE, format="WAV")
        return buf.getvalue()
