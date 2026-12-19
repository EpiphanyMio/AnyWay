"""Local QA references, evaluated only after successful location writes."""
from __future__ import annotations

import csv
from collections import deque
from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
import io
import json
import math
import uuid

from .core import Coordinate
from .language import tr

LIMIT = 10000
SOURCE = "local-reference/bridge-set"


@dataclass(frozen=True)
class Fence:
    id: str
    center: Coordinate
    radius: float
    dwell: float
    hysteresis: float

    def __post_init__(self):
        if not (1 <= self.radius <= 100000 and 1 <= self.dwell <= 86400 and
                0 <= self.hysteresis <= min(self.radius, 1000)):
            raise ValueError(tr("半径 1～100000 米，停留 1～86400 秒。滞回需在 0 到半径之间，最多 1000 米。"))


@dataclass
class Visit:
    entered: float | None = None
    dwelt: bool = False

    def sample(self, fence, distance, active):
        if self.entered is None:
            if distance <= fence.radius:
                self.entered, self.dwelt = active, False
                return "ENTER"
        elif distance > fence.radius + fence.hysteresis:
            self.entered = None
            return "EXIT"
        elif not self.dwelt and active - self.entered >= fence.dwell:
            self.dwelt = True
            return "DWELL"


@dataclass
class Session:
    alias: str
    mode: str
    id: str = field(default_factory=lambda: str(uuid.uuid4()))
    visits: dict = field(default_factory=dict)
    paused: float | None = None
    excluded: float = 0
    last_tick: float = -math.inf

    def set_paused(self, paused, now):
        if paused and self.paused is None:
            self.paused = now
        elif not paused and self.paused is not None:
            self.excluded += max(0, now - self.paused)
            self.paused = None


@dataclass(frozen=True)
class Reference:
    event: str
    device: str
    session: str
    fence: str
    timestamp: str
    latitude: float
    longitude: float
    centerLatitude: float
    centerLongitude: float
    radiusMeters: float
    dwellSeconds: float
    hysteresisMeters: float
    distanceMeters: float
    source: str = SOURCE


def sheet_cell(value):
    if isinstance(value, str):
        text = value.lstrip(" \r\t\n\ufeff")
        if value.startswith(("\t", "\r", "\n")) or text.startswith(("=", "+", "-", "@", "＝", "＋", "－", "＠")):
            return "'" + value
    return value


def rows_csv(fields, rows):
    buffer = io.StringIO(newline="")
    writer = csv.writer(buffer, quoting=csv.QUOTE_ALL)
    writer.writerow(fields)
    for row in rows:
        writer.writerow(sheet_cell(row[field]) for field in fields)
    return buffer.getvalue()


class Journal:
    def __init__(self):
        self.fences = {}
        self.sessions = {}
        self.positions = {}
        self.events = deque(maxlen=LIMIT)
        self.dropped = 0
        self.next_id = 1

    def save(self, center, radius, dwell, hysteresis, key=None):
        if key is None:
            if len(self.fences) >= 32:
                raise ValueError(tr("最多同时设置 32 个围栏。"))
            key = f"F{self.next_id}"
            self.next_id += 1
        elif key not in self.fences:
            raise ValueError(tr("此围栏已移除。"))
        self.fences[key] = Fence(key, center, radius, dwell, hysteresis)
        self._reset_visits(key)
        return key

    def _reset_visits(self, key):
        for session in self.sessions.values():
            session.visits.pop(key, None)

    def remove(self, key):
        self.fences.pop(key, None)
        self._reset_visits(key)

    def begin(self, device, alias, mode):
        self.sessions[device] = Session(alias, mode)
        return self.sessions[device].id

    def clear(self, device):
        self.positions.pop(device, None)
        self.sessions.pop(device, None)

    def pause(self, paused, now):
        for session in self.sessions.values():
            if session.mode == "route":
                session.set_paused(paused, now)

    def sent(self, device, point, now, wall=None):
        session = self.sessions[device]
        if now < session.last_tick:
            return
        session.last_tick = now
        self.positions[device] = (session.alias, point)
        tick = (session.paused if session.paused is not None else now) - session.excluded
        for fence in self.fences.values():
            distance = point.distance(fence.center)
            action = session.visits.setdefault(fence.id, Visit()).sample(fence, distance, tick)
            if action:
                if len(self.events) == LIMIT:
                    self.dropped += 1
                date = (wall or datetime.now(timezone.utc)).astimezone(timezone.utc)
                self.events.append(Reference(action, session.alias, session.id, fence.id,
                    date.isoformat(timespec="milliseconds"), point.latitude, point.longitude,
                    fence.center.latitude, fence.center.longitude, fence.radius, fence.dwell,
                    fence.hysteresis, distance))

    def export(self, as_csv=False):
        rows = [asdict(row) for row in self.events]
        if as_csv:
            return rows_csv(Reference.__annotations__, rows)
        return json.dumps({"formatVersion": 1, "dropped": self.dropped, "events": rows},
                          ensure_ascii=False, indent=2, allow_nan=False)
