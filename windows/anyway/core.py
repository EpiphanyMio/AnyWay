"""Platform independent route, pace and Mac-compatible configuration logic."""
from __future__ import annotations

from .language import tr

from dataclasses import asdict, dataclass, field
import json
import math
import random

EARTH = 6_371_000.0


@dataclass(frozen=True)
class Coordinate:
    latitude: float
    longitude: float

    def __post_init__(self):
        if not (type(self.latitude) in (int, float) and type(self.longitude) in (int, float)
                and math.isfinite(self.latitude) and -90 <= self.latitude <= 90
                and math.isfinite(self.longitude) and -180 <= self.longitude <= 180):
            raise ValueError(tr("纬度须在 -90～90，经度须在 -180～180。"))

    def distance(self, other: Coordinate) -> float:
        lat1, lat2 = math.radians(self.latitude), math.radians(other.latitude)
        dlat, dlon = lat2 - lat1, math.radians(other.longitude - self.longitude)
        a = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
        return 2 * EARTH * math.asin(min(1, math.sqrt(a)))

    def interpolate(self, other: Coordinate, fraction: float) -> Coordinate:
        t = min(1, max(0, fraction))
        delta = (other.longitude - self.longitude + 180) % 360 - 180
        longitude = (self.longitude + delta * t + 180) % 360 - 180
        return Coordinate(self.latitude + (other.latitude - self.latitude) * t, longitude)

    def moved(self, east: float, north: float) -> Coordinate:
        """Great-circle displacement in the local east/north frame, even at a pole."""
        length = math.hypot(east, north)
        if not math.isfinite(length):
            raise ValueError(tr("位置偏移必须是有限数。"))
        if length == 0:
            return self
        angle = length / EARTH
        lat = math.radians(self.latitude)
        scale = math.sin(angle) / length
        x = math.cos(lat) * math.cos(angle) - math.sin(lat) * north * scale
        y = east * scale
        z = math.sin(lat) * math.cos(angle) + math.cos(lat) * north * scale
        return Coordinate(math.degrees(math.atan2(z, math.hypot(x, y))),
                          (self.longitude + math.degrees(math.atan2(y, x)) + 180) % 360 - 180)

    def offset(self, east: float, north: float) -> Coordinate:
        if (east == 0 and north == 0) or abs(self.latitude) >= 89.9:
            return self
        latitude = self.latitude + math.degrees(north / EARTH)
        if abs(latitude) >= 90:
            return self
        longitude = (self.longitude + math.degrees(east / (EARTH * math.cos(math.radians(latitude)))) + 180) % 360 - 180
        return Coordinate(latitude, longitude)


def parse_points(text: str) -> list[Coordinate]:
    points = []
    for number, raw in enumerate(text.splitlines(), 1):
        if not raw.strip():
            continue
        try:
            lat, lon = raw.split(",")
            points.append(Coordinate(float(lat), float(lon)))
        except (ValueError, TypeError) as exc:
            raise ValueError(tr("第 {0} 行格式有误。每行输入：纬度,经度", number)) from exc
    if len(points) < 2:
        raise ValueError(tr("路径至少需要两个坐标点。"))
    if len(points) > 10_000:
        raise ValueError(tr("路径最多支持 10000 个点。"))
    return points


def closed(points: list[Coordinate]) -> list[Coordinate]:
    return points + [points[0]] if len(points) >= 2 and points[0] != points[-1] else points[:]


def route_length(points: list[Coordinate]) -> float:
    return sum(a.distance(b) for a, b in zip(points, points[1:]))


def pace_to_speed(minutes: int, seconds: int) -> float:
    if minutes < 0 or not 0 <= seconds <= 59 or minutes * 60 + seconds <= 0:
        raise ValueError(tr("耗时格式有误。"))
    return 1000 / (minutes * 60 + seconds)


def speed_to_pace(speed: float) -> tuple[int, int]:
    if not math.isfinite(speed) or speed <= 0:
        raise ValueError(tr("速度须大于 0。"))
    total = max(1, round(1000 / speed))
    return divmod(total, 60)


# Schema 1 and desktop drafts must remain readable by releases predating the UI rename.
PRESET_WIRE = {"standard": "campus", "lower_speed": "easy", "long_interval": "endurance"}
_WIRE_PRESET = {wire: preset for preset, wire in PRESET_WIRE.items()}


def preset_from_wire(value: str) -> str:
    if not isinstance(value, str) or value not in _WIRE_PRESET:
        raise ValueError(tr("无法识别此速度预设。"))
    return _WIRE_PRESET[value]


@dataclass
class DynamicPlan:
    mode: str = "automatic"
    preset: str = "standard"
    intervalKilometers: float = 0.8
    lowPaceSeconds: int = 600
    recoverySeconds: float = 25

    def __post_init__(self):
        # Python callers of the previous model can still pass a schema identifier.
        if isinstance(self.preset, str) and self.preset in _WIRE_PRESET:
            self.preset = preset_from_wire(self.preset)
        self.validate_identifiers()

    def validate_identifiers(self):
        if self.mode not in ("automatic", "custom") or not isinstance(self.preset, str) or self.preset not in PRESET_WIRE:
            raise ValueError(tr("动态速度方案无效。"))

    def validate(self, speed: float):
        self.validate_identifiers()
        if self.mode == "custom" and not (
            math.isfinite(self.intervalKilometers) and 0.1 <= self.intervalKilometers <= 20
            and 60 <= self.lowPaceSeconds <= 3600 and self.lowPaceSeconds > 1000 / speed
            and math.isfinite(self.recoverySeconds) and 5 <= self.recoverySeconds <= 300
        ):
            raise ValueError(tr("自定义动态速度：间隔须为 0.1～20 公里，低速段速度须低于基准速度，持续 5～300 秒。"))


@dataclass
class Configuration:
    name: str = tr("我的路线")
    point: Coordinate = Coordinate(39.9042, 116.4074)
    route: list[Coordinate] = field(default_factory=list)
    speedMetersPerSecond: float = 5.0
    jitterPercent: float = 15.0
    passes: int = 2
    pathVariationMeters: float = 2.0
    dynamicSpeed: bool = False
    dynamicSpeedPlan: DynamicPlan = field(default_factory=DynamicPlan)
    schemaVersion: int = 1

    def validate(self):
        if type(self.schemaVersion) is not int or self.schemaVersion != 1:
            raise ValueError(tr("不支持此配置文件版本。"))
        if not isinstance(self.name, str) or not self.name.strip():
            raise ValueError(tr("请填写配置名称。"))
        if len(self.route) > 10_000:
            raise ValueError(tr("路径最多支持 10000 个点。"))
        numeric = (self.speedMetersPerSecond, self.jitterPercent, self.pathVariationMeters,
                   self.dynamicSpeedPlan.intervalKilometers, self.dynamicSpeedPlan.recoverySeconds)
        if (type(self.dynamicSpeed) is not bool or type(self.dynamicSpeedPlan.lowPaceSeconds) is not int
                or not all(type(n) in (int, float) and math.isfinite(n) for n in numeric)):
            raise ValueError(tr("配置字段类型或数值无效。"))
        if not (math.isfinite(self.speedMetersPerSecond) and self.speedMetersPerSecond > 0
                and math.isfinite(self.jitterPercent) and 0 <= self.jitterPercent <= 100
                and type(self.passes) is int and 1 <= self.passes <= 1000
                and math.isfinite(self.pathVariationMeters) and 0 <= self.pathVariationMeters <= 20):
            raise ValueError(tr("速度、抖动、重复次数或路线偏移参数无效。"))
        self.dynamicSpeedPlan.validate_identifiers()
        if self.dynamicSpeed:
            self.dynamicSpeedPlan.validate(self.speedMetersPerSecond)

    def to_json(self) -> str:
        self.validate()
        data = asdict(self)
        data["dynamicSpeedPlan"]["preset"] = PRESET_WIRE[self.dynamicSpeedPlan.preset]
        return json.dumps(data, ensure_ascii=False, indent=2, allow_nan=False)

    @classmethod
    def from_json(cls, text: str) -> Configuration:
        try:
            return cls._decode(json.loads(text))
        except (TypeError, KeyError, AttributeError, RecursionError, OverflowError) as exc:
            raise ValueError(tr("配置字段类型或数值无效。")) from exc

    @classmethod
    def _decode(cls, raw):
        if not isinstance(raw, dict):
            raise ValueError(tr("配置须是 JSON 对象。"))
        data = {key: raw[key] for key in ("schemaVersion", "name", "point", "route",
                "speedMetersPerSecond", "jitterPercent", "passes")}
        if not isinstance(data["route"], list) or len(data["route"]) > 10000:
            raise ValueError(tr("配置字段类型或数值无效。"))
        data["point"] = Coordinate(**data["point"])
        data["route"] = [Coordinate(**point) for point in data["route"]]
        data["pathVariationMeters"] = raw.get("pathVariationMeters", 2)
        data["dynamicSpeed"] = raw.get("dynamicSpeed", False)
        plan = raw.get("dynamicSpeedPlan", {})
        if not isinstance(plan, dict):
            raise ValueError(tr("动态速度方案无效。"))
        if "preset" in plan:
            plan["preset"] = preset_from_wire(plan["preset"])
        data["dynamicSpeedPlan"] = DynamicPlan(**plan)
        config = cls(**data)
        config.validate()
        return config


def generate_track(start: Coordinate, end: Coordinate, side: str, target: float = 400) -> list[Coordinate]:
    if side not in ("left", "right"):
        raise ValueError(tr("环路方向无效。"))
    if not math.isfinite(target) or not 10 <= target <= 100_000:
        raise ValueError(tr("目标周长须为 10～100000 米。"))
    straight = start.distance(end)
    if straight < .1 or target - 2 * straight < .01:
        raise ValueError(tr("直边至少 0.1 米，周长需比两倍直边至少多 0.01 米。"))
    lat1, lat2 = map(math.radians, (start.latitude, end.latitude))
    delta = math.radians(end.longitude - start.longitude)
    bearing = math.atan2(math.sin(delta) * math.cos(lat2),
                         math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(delta))
    ae, an = math.sin(bearing), math.cos(bearing)
    ce, cn = (-an, ae) if side == "left" else (an, -ae)

    def coord(along: float, across: float) -> Coordinate:
        return start.moved(along * ae + across * ce, along * an + across * cn)

    def path(radius: float) -> list[Coordinate]:
        points = [start, end]
        for index in range(1, 49):
            angle = -math.pi / 2 + math.pi * index / 48
            points.append(coord(straight + radius * math.cos(angle), radius + radius * math.sin(angle)))
        points.append(coord(0, 2 * radius))
        for index in range(1, 48):
            angle = math.pi / 2 + math.pi * index / 48
            points.append(coord(radius * math.cos(angle), radius + radius * math.sin(angle)))
        points.append(start)
        return points

    # Solve the actual 96-chord length on the sphere, not just 2d + 2πr.
    low, high = 0.0, target / 2
    for _ in range(36):
        radius = (low + high) / 2
        if route_length(path(radius)) < target:
            low = radius
        else:
            high = radius
    points = path((low + high) / 2)
    if abs(route_length(points) - target) > .01:
        raise ValueError(tr("无法在指定位置生成所选周长的环路。"))
    return points


class RouteStepper:
    def __init__(self, points: list[Coordinate], variation: float, seed: int, offset=(0.0, 0.0)):
        if len(points) < 2:
            raise ValueError(tr("路径至少需要两个点。"))
        self.points, self.variation, self.seed = points, variation, seed
        self.total = route_length(points)
        self.offset = offset
        self.segment = 0
        self.into = 0.0
        self.travelled = 0.0
        rng = random.Random(seed)
        self.phases = [rng.random() * 2 * math.pi for _ in range(4)]
        self.wavelengths = [35 + rng.random() * 35, 12 + rng.random() * 18,
                            35 + rng.random() * 35, 12 + rng.random() * 18]

    @property
    def finished(self) -> bool:
        return self.segment >= len(self.points) - 1

    def advance(self, meters: float) -> Coordinate:
        remaining = max(0, meters)
        while not self.finished:
            a, b = self.points[self.segment:self.segment + 2]
            length = a.distance(b)
            if length < 0.001:
                self.segment += 1
                self.into = 0
                continue
            available = length - self.into
            if remaining < available:
                self.into += remaining
                self.travelled += remaining
                center = a.interpolate(b, self.into / length)
                return self._drift(center)
            remaining -= available
            self.travelled += available
            self.segment += 1
            self.into = 0
        return self.points[-1].offset(*self.offset)

    def _drift(self, center: Coordinate) -> Coordinate:
        if self.variation <= 0 or self.total <= 0:
            return center.offset(*self.offset)
        d = self.travelled
        p, w = self.phases, self.wavelengths
        east = .7 * math.sin(2 * math.pi * d / w[0] + p[0]) + .3 * math.sin(2 * math.pi * d / w[1] + p[1])
        north = .7 * math.sin(2 * math.pi * d / w[2] + p[2]) + .3 * math.sin(2 * math.pi * d / w[3] + p[3])
        envelope = math.sin(math.pi * min(1, d / self.total)) ** 2
        limit = min(self.variation, self.total * .12) * envelope
        scale = limit / max(1, math.hypot(east, north))
        return center.offset(self.offset[0] + east * scale, self.offset[1] + north * scale)


class MotionProfile:
    RANGES = {"standard": ((600, 1000), (18, 35), (1.1, 1.4)),
              "lower_speed": ((400, 700), (25, 40), (.9, 1.2)),
              "long_interval": ((1200, 1800), (15, 25), (1.2, 1.5))}

    def __init__(self, speed: float, enabled: bool, plan: DynamicPlan, seed: int, interval_multiplier=1.0):
        self.speed, self.enabled, self.plan = speed, enabled, plan
        self.rng = random.Random(seed)
        self.interval_multiplier = interval_multiplier
        self.base_meters = 0.0
        self.recovery_left = 0.0
        self.recovery_speed = 0.0
        self.next_recovery = self._interval()

    def _interval(self) -> float:
        if self.plan.mode == "custom":
            return self.plan.intervalKilometers * 1000 * self.interval_multiplier
        return self.rng.uniform(*self.RANGES[self.plan.preset][0])

    def advance(self, seconds: float, multiplier: float = 1.0) -> float:
        if not self.enabled:
            return self.speed * multiplier * seconds
        distance = 0.0
        while seconds > 1e-6:
            if self.recovery_left > 0:
                duration = min(seconds, self.recovery_left)
                distance += self.recovery_speed * duration
                seconds -= duration
                self.recovery_left -= duration
                if self.recovery_left <= 1e-6:
                    self.recovery_left = 0
                    self.base_meters = 0
                    self.next_recovery = self._interval()
            else:
                speed = self.speed * multiplier
                duration = min(seconds, max(0, self.next_recovery - self.base_meters) / speed)
                distance += speed * duration
                self.base_meters += speed * duration
                seconds -= duration
                if self.base_meters >= self.next_recovery - 1e-6:
                    if self.plan.mode == "custom":
                        self.recovery_left = self.plan.recoverySeconds
                        self.recovery_speed = 1000 / self.plan.lowPaceSeconds
                    else:
                        _, duration_range, speed_range = self.RANGES[self.plan.preset]
                        self.recovery_left = self.rng.uniform(*duration_range)
                        self.recovery_speed = max(.25, min(self.speed * .55, self.rng.uniform(*speed_range)))
        return distance


class LiveRoute:
    def __init__(self, config: Configuration, seed: int, index: int, count: int):
        self.config = config
        self.seed = seed
        self.random = random.Random(seed)
        self.separated = count > 1
        self.angle = 2 * math.pi * index / count
        self.interval_multiplier = .96 + .08 * index / (count - 1) if self.separated else 1
        self.lap = 0
        self.speed_offset = 0.0
        self.motion = self._motion(config)
        self.stepper = self._stepper(config)
        self.point = self.stepper.advance(0)
        self.preview_changed = True

    @property
    def finished(self):
        return self.lap >= self.config.passes

    def _motion(self, config):
        return MotionProfile(config.speedMetersPerSecond, config.dynamicSpeed, config.dynamicSpeedPlan,
                             self.seed + self.lap, self.interval_multiplier)

    def _stepper(self, config):
        points = closed(config.route)
        limit = min(config.pathVariationMeters or .5, route_length(points) * .12)
        radius = .4 * limit if self.separated else 0
        return RouteStepper(points, limit - radius, self.seed + self.lap,
                            (radius * math.cos(self.angle), radius * math.sin(self.angle)))

    def update(self, config):
        if config is self.config:
            return
        old = self.config
        if (config.dynamicSpeed, config.dynamicSpeedPlan) != (old.dynamicSpeed, old.dynamicSpeedPlan):
            self.motion = self._motion(config)
        self.motion.speed = config.speedMetersPerSecond
        if config.route != old.route or config.pathVariationMeters != old.pathVariationMeters:
            progress = min(1, self.stepper.travelled / max(.001, self.stepper.total))
            self.stepper = self._stepper(config)
            self.point = self.stepper.advance(progress * self.stepper.total)
            self.preview_changed = True
        self.config = config

    def preview(self):
        self.preview_changed = False
        current = self.stepper
        stepper = RouteStepper(current.points, current.variation, current.seed, current.offset)
        spacing = max(4, stepper.total / 3999)
        samples = [stepper.advance(0)]
        while not stepper.finished and len(samples) < 3999:
            samples.append(stepper.advance(spacing))
        if not stepper.finished:
            samples.append(stepper.advance(stepper.total))
        return samples

    def advance(self, seconds):
        if self.finished:
            return self.point
        jitter = max(.02 if self.separated else 0, self.config.jitterPercent / 100)
        self.speed_offset = .8 * self.speed_offset + .2 * self.random.uniform(-jitter, jitter)
        self.point = self.stepper.advance(self.motion.advance(seconds, 1 + self.speed_offset))
        if self.stepper.finished:
            self.lap += 1
            if not self.finished:
                self.stepper = self._stepper(self.config)
                self.preview_changed = True
        return self.point
