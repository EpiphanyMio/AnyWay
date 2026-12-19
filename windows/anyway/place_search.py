"""Offline WGS-84 input and on-demand GeoJSON search. No implicit map queries."""
from __future__ import annotations

from .language import tr

from collections import OrderedDict
import json
import os
import re
import threading
import time
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen

from .core import Coordinate

USER_AGENT = "AnyWay (https://github.com/EpiphanyMio/AnyWay)"
DEMO = "https://photon.komoot.io/api/"
ENDPOINT = os.environ.get("ANYWAY_PHOTON_URL", DEMO)
_NUMBER = r"[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][-+]?[0-9]+)?"
_PAIR = re.compile(rf"({_NUMBER})\s*,\s*({_NUMBER})")
_COMPONENT = re.compile(rf"(?:{_NUMBER}|[-+]?(?:nan|inf(?:inity)?))", re.I)
_ERROR = tr("请输入有效的 WGS-84 坐标，格式为纬度, 经度。")


def coordinate_query(query: str) -> Coordinate | None:
    text = query.strip().replace("，", ",")
    if match := _PAIR.fullmatch(text):
        return Coordinate(*map(float, match.groups()))
    parts = [item.strip() for item in text.split(",")]
    if ("," in text and (any(_COMPONENT.fullmatch(item) for item in parts) or not any(parts))
            or re.fullmatch(r"[-+.,;；°0-9eE\s]+", text) and any(c.isdigit() for c in text)
            or re.match(r"(?i)^(?:lat(?:itude)?|纬度)\s*[:=]", text)):
        raise ValueError(_ERROR)
    return None


class SearchRequests:
    """The editor invalidates previous results on every edit, including clearing the field."""
    def __init__(self):
        self.number = 0

    def begin(self):
        self.number += 1
        return self.number

    def deliver(self, number, callback, value):
        if number == self.number:
            callback(value)


class PlaceService:
    def __init__(self, endpoint=ENDPOINT, fetch=urlopen, clock=time.monotonic):
        self.endpoint, self.fetch, self.clock = endpoint, fetch, clock
        self._next = 0
        self._lock = threading.Lock()
        self._cache = OrderedDict()

    def search(self, query: str) -> list[dict]:
        text = query.strip()
        if not text:
            return []
        if point := coordinate_query(text):
            return [{"name": text, "subtitle": "WGS-84", "point": point}]
        if len(text) > 256:
            raise ValueError(tr("搜索内容不能超过 256 个字符。"))
        url = urlsplit(self.endpoint)
        if (not url.hostname or url.username or url.password or url.query or url.fragment
                or not (url.scheme == "https" or url.scheme == "http" and url.hostname in {"127.0.0.1", "::1", "localhost"})):
            raise ValueError(tr("请配置有效的 HTTPS 地点搜索地址。"))
        if not self._lock.acquire(blocking=False):
            raise ValueError(tr("搜索请求正在进行，请稍后再试。"))
        try:
            key = text.casefold()
            now = self.clock()
            if key in self._cache and self._cache[key][0] > now:
                self._cache.move_to_end(key)
                return list(self._cache[key][1])
            if now < self._next:
                raise ValueError(tr("搜索过于频繁，请稍后再试。"))
            self._next = now + 2
            request = Request(self.endpoint + "?" + urlencode({"q": text, "limit": 8}),
                              headers={"User-Agent": USER_AGENT, "Accept": "application/geo+json, application/json"})
            with self.fetch(request, timeout=8) as response:
                raw = response.read(512 * 1024 + 1)
            if len(raw) > 512 * 1024:
                raise ValueError(tr("地点搜索响应过大。"))
            try:
                records = json.loads(raw)["features"]
                if not isinstance(records, list):
                    raise TypeError()
                results = []
                for item in records[:8]:
                    lon, lat = item["geometry"]["coordinates"]
                    point = Coordinate(float(lat), float(lon))
                    props = item["properties"]
                    name = props.get("name") or props.get("street") or text
                    info = dict.fromkeys(props.get(field) for field in
                                         ("osm_value", "district", "city", "state", "country"))
                    subtitle = " · ".join(v for v in info if v and v != name)
                    results.append({"name": str(name), "subtitle": subtitle, "point": point})
            except (KeyError, IndexError, TypeError, ValueError, OverflowError, AttributeError) as error:
                raise ValueError(tr("地点搜索服务返回了无效数据。")) from error
            self._cache[key] = (now + 300, results)
            if len(self._cache) > 64:
                self._cache.popitem(last=False)
            return list(results)
        finally:
            self._lock.release()


search_places = PlaceService().search
