"""Fetch the ayat some tests recite which the repository does not hold.

Without them nine tests in test_span_analysis.py and test_live_finish.py are
skipped. Run once, with internet:

    .venv\\Scripts\\python scripts\\fetch_test_recitations.py

They go to reference_cache/, which is not in git.
"""
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.reference_words import ReferenceWordAudio  # noqa: E402

QARI = "abdurrahmaan_as_sudais"
RUNS = [(2, 57, 76), (2, 284, 286), (3, 1, 4), (8, 74, 75), (9, 1, 2), (67, 1, 4)]
AYAT = [(surah, ayah) for surah, first, last in RUNS for ayah in range(first, last + 1)]


def fetch(place: tuple[int, int]) -> bool:
    # Fetching asks the analysis service only whether the ayah exists.
    words = ReferenceWordAudio(SimpleNamespace(ayah_count=lambda surah: 286))
    return words.fetch(QARI, *place)


if __name__ == "__main__":
    with ThreadPoolExecutor(4) as pool:
        failed = [f"{s}:{a}" for (s, a), done in zip(AYAT, pool.map(fetch, AYAT)) if not done]
    print("could not fetch " + ", ".join(failed) if failed else f"all {len(AYAT)} are here")
    sys.exit(1 if failed else 0)
