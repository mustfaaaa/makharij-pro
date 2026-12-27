"""How often one account, or one address, may ask for something.

The server checks about four recitations at once (deploy/README.md), and Gemini's
free tier is one small allowance for everybody, so one script asking without a
pause would take the app away from everyone else. The numbers are far above what
a person reciting can reach.

Counted in this process's memory: there is one process, and a restart forgetting
the counts does no harm. With more servers these counts would have to be shared.
"""
import threading
import time

from fastapi import Depends, HTTPException, Request

from .auth import get_current_uid

TOO_MANY = "That was a lot of requests in a short time. Wait a moment and try again."


class Limit:
    """At most [most] in each window of [seconds], for each key."""

    # Above this many keys the finished windows are dropped.
    MANY_KEYS = 5000

    def __init__(self, most: int, seconds: float, clock=time.monotonic):
        self.most, self.seconds, self._clock = most, seconds, clock
        self._windows: dict[str, tuple[float, int]] = {}
        self._lock = threading.Lock()

    def wait(self, key: str) -> int:
        """Counts one request. 0 when it may go on, else the seconds to wait."""
        with self._lock:
            now = self._clock()
            began, count = self._windows.get(key, (now, 0))
            if now - began >= self.seconds:
                began, count = now, 0
            if count >= self.most:
                return max(1, int(began + self.seconds - now + 0.999))
            if len(self._windows) >= self.MANY_KEYS:
                self._windows = {k: w for k, w in self._windows.items() if now - w[0] < self.seconds}
            self._windows[key] = (began, count + 1)
            return 0

    def clear(self) -> None:
        with self._lock:
            self._windows.clear()


# A whole class behind one router has one address, so this is only for a flood.
BY_ADDRESS = Limit(1500, 60)
RECORDINGS = Limit(40, 60)          # each one is work for the models
TAKES = Limit(120, 60)              # Qaida takes, by address: they need no sign-in
LIVE = Limit(30, 60)                # recitations begun on the live socket
QUESTIONS = Limit(15, 60)           # to Gemini
QUESTIONS_A_DAY = Limit(200, 24 * 3600)
ALL = (BY_ADDRESS, RECORDINGS, TAKES, LIVE, QUESTIONS, QUESTIONS_A_DAY)


def _refuse_over(limit: Limit, key: str) -> None:
    if seconds := limit.wait(key):
        raise HTTPException(status_code=429, detail=TOO_MANY, headers={"Retry-After": str(seconds)})


def recording_allowed(uid: str = Depends(get_current_uid)) -> None:
    _refuse_over(RECORDINGS, uid)


def take_allowed(request: Request) -> None:
    _refuse_over(TAKES, request.client.host if request.client else "")


def question_allowed(uid: str = Depends(get_current_uid)) -> None:
    _refuse_over(QUESTIONS, uid)
    _refuse_over(QUESTIONS_A_DAY, uid)
