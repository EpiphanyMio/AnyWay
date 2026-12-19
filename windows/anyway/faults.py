"""Bounded route faults driven by elapsed (unpaused) wall time."""
from __future__ import annotations

from collections import deque
from dataclasses import dataclass, asdict
from datetime import datetime, timezone
import json
import math

from .core import Coordinate
from .language import tr

MODES = {"off": "关闭", "skip": "跳过发送，路线继续", "freeze": "冻结路线时钟",
         "spike": "位置毛刺", "coarse": "低精度预设"}
MASK = (1 << 64) - 1
STEP = 0x9e3779b97f4a7c15


def unit(seed, index):
    x = (seed + STEP * (index + 1)) & MASK
    x = ((x ^ (x >> 30)) * 0xbf58476d1ce4e5b9) & MASK
    x = ((x ^ (x >> 27)) * 0x94d049bb133111eb) & MASK
    return ((x ^ (x >> 31)) >> 11) / 9007199254740992


@dataclass(frozen=True)
class Decision:
    elapsed: float
    theoretical: Coordinate
    attempted: Coordinate | None
    effect: str

    def record(self, seed, result):
        return {**asdict(self), "seed": str(seed), "result": result,
                "timestamp": datetime.now(timezone.utc).isoformat(timespec="milliseconds")}


@dataclass(frozen=True)
class FaultPlan:
    mode: str = "off"
    seed: int = 42
    start: float = 5
    duration: float = 3
    count: int = 1
    offset: float = 30
    interval: float = 3

    def __post_init__(self):
        if (self.mode not in MODES or type(self.seed) is not int or type(self.count) is not int
                or not (0 <= self.seed <= 4294967295 and 1 <= self.start <= 3600
                        and .5 <= self.duration <= 300 and 1 <= self.count <= 20
                        and 1 <= self.offset <= 1000 and 1 <= self.interval <= 10)):
            raise ValueError(tr("参数无效。种子 0～4294967295，开始 1～3600 秒，持续 0.5～300 秒，次数 1～20，偏移 1～1000 米，更新间隔 1～10 秒。"))

    @property
    def title(self):
        return tr(MODES[self.mode])

    def check_backend(self, kind):
        if self.mode != "off" and kind == "harmony":
            raise ValueError(tr("HarmonyOS 暂不支持实时异常注入。请关闭注入或取消选择 HarmonyOS。"))

    def window(self, elapsed):
        if self.mode not in ("skip", "freeze", "spike") or elapsed < self.start:
            return None
        index = int((elapsed - self.start) / (self.duration + 2))
        if index < self.count and elapsed < self.start + index * (self.duration + 2) + self.duration:
            return index
        return None

    def step(self, previous, elapsed):
        delta = max(0, elapsed - previous)
        if self.mode == "freeze":
            for i in range(self.count):
                start = self.start + i * (self.duration + 2)
                delta -= max(0, min(start + self.duration, elapsed) - max(previous, start))
        return max(0, delta)

    def decide(self, point, previous, elapsed, seed, finished=False):
        slot = self.window(elapsed)
        if slot is not None and self.mode in ("skip", "freeze"):
            return Decision(elapsed, point, None, self.mode)
        if elapsed <= 0 or finished:
            return Decision(elapsed, point, point, "normal")
        if self.mode == "coarse":
            slot = int(elapsed / self.interval)
            if slot == int(previous / self.interval):
                return Decision(elapsed, point, None, "coarse")
        if slot is None:
            return Decision(elapsed, point, point, "normal")
        index = slot * 2
        angle = unit(seed, index) * 2 * math.pi
        distance = self.offset if self.mode == "spike" else self.offset * (.25 + .75 * unit(seed, index + 1))
        shifted = point.moved(distance * math.cos(angle), distance * math.sin(angle))
        return Decision(elapsed, point, shifted, self.mode)


class WriteLog:
    def __init__(self):
        self.rows = deque(maxlen=10000)
        self.dropped = 0

    def record(self, session, row):
        if len(self.rows) == self.rows.maxlen:
            self.dropped += 1
        self.rows.append({"device": session.alias, "session": session.id, **row})

    def export(self):
        return json.dumps({"formatVersion": 1, "dropped": self.dropped, "writes": list(self.rows)},
                          ensure_ascii=False, indent=2, allow_nan=False)
