"""Monotonic playback clock shared by the existing per-device workers."""
from __future__ import annotations

from dataclasses import dataclass
import threading
import time

from .language import tr

RATES = (.25, .5, 1.0, 2.0, 4.0)


class PlaybackClock:
    def __init__(self, now=None, rate=1.0):
        self.lock = threading.Lock()
        self.anchor = time.monotonic() if now is None else now
        self.wall = self.scaled = 0.0
        self.paused = False
        self.rate = rate

    def _sample(self, now):
        delta = 0 if self.paused else max(0, now - self.anchor)
        return self.wall + delta, self.scaled + delta * self.rate, self.paused

    def sample(self, now):
        with self.lock:
            return self._sample(now)

    def change(self, now, *, paused=None, rate=None):
        with self.lock:
            if rate is not None and rate not in RATES:
                raise ValueError("Unsupported playback rate")
            self.wall, self.scaled, _ = self._sample(now)
            self.anchor = now
            if paused is not None:
                self.paused = paused
            if rate is not None:
                self.rate = rate


@dataclass(frozen=True)
class Role:
    target: tuple
    hold: bool


@dataclass(frozen=True)
class Pair:
    a: Role
    b: Role

    def resolve(self, available):
        if self.a.target == self.b.target or not all(role.target in available for role in (self.a, self.b)):
            raise ValueError(tr("请选择两台不同且已连接的设备。"))
        return {self.a.target: ("A", self.a.hold), self.b.target: ("B", self.b.hold)}


class Starts:
    def __init__(self, targets=()):
        self.targets = tuple(targets)
        self.times = {}

    def record(self, key, now):
        if key in self.targets:
            self.times.setdefault(key, now)

    @property
    def skew(self):
        if len(self.times) < 2 or len(self.times) != len(self.targets):
            return None
        return (max(self.times.values()) - min(self.times.values())) * 1000
