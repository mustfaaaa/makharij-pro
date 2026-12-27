import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))


@pytest.fixture(autouse=True)
def fresh_limits():
    """The tests are one account at one address, all within a few minutes."""
    from app import limits
    for limit in limits.ALL:
        limit.clear()
