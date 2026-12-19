"""Check the latest published AnyWay release without blocking startup on network errors."""
from __future__ import annotations

from .language import tr

from dataclasses import dataclass
import json
from pathlib import Path
import re
import sys
from urllib.request import Request, urlopen

RELEASE_API = "https://api.github.com/repos/EpiphanyMio/AnyWay/releases/latest"
RELEASES_URL = "https://github.com/EpiphanyMio/AnyWay/releases"
_VERSION = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")
_INSTALLER = re.compile(r"AnyWay-(\d+\.\d+\.\d+)-Windows-Setup\.exe")


@dataclass(frozen=True)
class UpdateResult:
    current: str
    latest: str | None
    release_url: str
    error: str | None = None
    notes: str = ""

    @property
    def available(self) -> bool:
        current = parse_version(self.current)
        latest = parse_version(self.latest or "")
        return current is not None and latest is not None and latest > current


    def should_prompt(self, ignored_through: str = "") -> bool:
        ignored = parse_version(ignored_through)
        return self.available and (ignored is None or parse_version(self.latest or "") > ignored)


def parse_version(value: str) -> tuple[int, int, int] | None:
    match = _VERSION.fullmatch(value) if isinstance(value, str) else None
    return tuple(map(int, match.groups())) if match else None


def current_version() -> str:
    root = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[2]))
    return (root / "VERSION").read_text(encoding="utf-8").strip()


def check_update(version: str | None = None) -> UpdateResult:
    current = version or current_version()
    try:
        request = Request(RELEASE_API, headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "AnyWay-update-checker/0.1",
        })
        with urlopen(request, timeout=10) as response:
            release = json.load(response)
        tag = release["tag_name"]
        tag_version = parse_version(tag)
        if tag_version is None:
            raise ValueError(tr("发布版本号格式无效"))
        latest = tag.removeprefix("v")
        if (assets := release.get("assets")) is not None:
            versions = []
            for asset in assets:
                match = _INSTALLER.fullmatch(asset["name"])
                if match and (version_parts := parse_version(match[1])) is not None and version_parts <= tag_version:
                    versions.append((version_parts, match[1]))
            latest = max(versions)[1] if versions else None
        notes = release.get("body")
        return UpdateResult(current, latest, f"{RELEASES_URL}/tag/{tag}",
                            notes=notes.strip() if isinstance(notes, str) else "")
    except (OSError, ValueError, KeyError, TypeError) as exc:
        return UpdateResult(current, None, RELEASES_URL, str(exc))
