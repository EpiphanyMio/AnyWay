"""Bounded spatial GPX 1.1 interchange. Independent from the testhelper transport."""
from __future__ import annotations

from .language import tr

from dataclasses import dataclass
from pathlib import Path
from xml.parsers import expat
import re

from .core import Coordinate

NS = "http://www.topografix.com/GPX/1/1"
MAX_BYTES = 8 * 1024 * 1024
MAX_POINTS = 10_000
MAX_SEGMENTS = 256
_DECIMAL = re.compile(r"[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)")


@dataclass(frozen=True)
class SpatialGPX:
    segments: tuple[tuple[Coordinate, ...], ...]
    has_metadata: bool

    def selected(self, index: int, *, allow_return: bool = False) -> list[Coordinate]:
        if not 0 <= index < len(self.segments):
            raise ValueError(tr("请选择一个有效的 GPX 分段。"))
        points = self.segments[index]
        if len(points) > 1 and points[0] != points[-1] and not allow_return:
            raise ValueError(tr("开放轨迹需要确认播放时从终点返回起点。"))
        return list(points)


def read_file(path: Path) -> bytes:
    with path.open("rb") as stream:
        data = stream.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise ValueError(tr("文件不能超过 8 MiB。"))
    return data


def decode(data: bytes) -> SpatialGPX:
    if not 0 < len(data) <= MAX_BYTES:
        raise ValueError(tr("GPX 文件须非空且不超过 8 MiB。"))
    if b"\0" in data or re.search(br"<!\s*(DOCTYPE|ENTITY)\b", data, re.I):
        raise ValueError(tr("仅支持不含 DTD 和实体声明的 UTF-8 GPX。"))
    parser = expat.ParserCreate(encoding="UTF-8", namespace_separator="|")
    stack = []
    segments = []
    extra = False
    total = 0
    namespace = None

    def forbidden(*_):
        raise ValueError(tr("GPX 禁止使用外部资源或实体。"))

    def start(tag, attrs):
        nonlocal namespace, total, extra
        uri, _, name = tag.rpartition("|")
        if len(stack) >= 32:
            raise ValueError(tr("GPX 嵌套层次过多。"))
        if not stack:
            if name != "gpx" or uri not in ("", NS) or attrs.get("version", "1.1") != "1.1":
                raise ValueError(tr("请选择 GPX 1.1 文件。"))
            namespace = uri
        stack.append(name if uri == namespace else "?")
        path = tuple(stack)
        if path in (("gpx", "rte"), ("gpx", "trk", "trkseg")):
            if len(segments) >= MAX_SEGMENTS:
                raise ValueError(tr("GPX 最多支持 256 个分段。"))
            segments.append([])
        elif path in (("gpx", "rte", "rtept"), ("gpx", "trk", "trkseg", "trkpt")):
            total += 1
            if total > MAX_POINTS:
                raise ValueError(tr("GPX 最多支持 10000 个坐标点。"))
            values = [attrs.get(key, "").strip() for key in ("lat", "lon")]
            if not all(_DECIMAL.fullmatch(value) for value in values):
                raise ValueError(tr("GPX 坐标缺失或格式无效。"))
            segments[-1].append(Coordinate(*map(float, values)))
        elif name in ("trkpt", "rtept", "wpt"):
            raise ValueError(tr("仅支持标准 GPX 轨迹段或路线中的坐标点。"))
        elif len(stack) > 1 and path != ("gpx", "trk"):
            extra = True

    def end(_):
        stack.pop()

    parser.StartElementHandler, parser.EndElementHandler = start, end
    parser.StartDoctypeDeclHandler = parser.EntityDeclHandler = parser.ExternalEntityRefHandler = forbidden
    try:
        parser.Parse(data, True)
    except expat.ExpatError as exc:
        raise ValueError(tr("GPX 文件无法解析。")) from exc
    if not total or not all(segments):
        raise ValueError(tr("GPX 缺少轨迹点或包含空分段。"))
    return SpatialGPX(tuple(tuple(segment) for segment in segments), extra)


def encode(segments) -> bytes:
    if not segments or len(segments) > MAX_SEGMENTS or not all(segments) or sum(map(len, segments)) > MAX_POINTS:
        raise ValueError(tr("GPX 需要 1～256 个非空分段，总计不超过 10000 个点。"))
    lines = ['<?xml version="1.0" encoding="UTF-8"?>', f'<gpx xmlns="{NS}" version="1.1" creator="AnyWay">', '<trk>']
    for segment in segments:
        lines.append("<trkseg>")
        for p in segment:
            Coordinate(p.latitude, p.longitude)
            lines.append(f'<trkpt lat="{p.latitude:.10f}" lon="{p.longitude:.10f}"/>')
        lines.append("</trkseg>")
    return ("\n".join(lines) + "\n</trk>\n</gpx>\n").encode("utf-8")
