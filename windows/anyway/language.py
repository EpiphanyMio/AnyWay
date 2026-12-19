"""One application locale for Qt, helpers and formatting, fixed at startup."""
import json
import locale
import os
from pathlib import Path
import re
import sys

from .user_data import SETTINGS


def resolve(choice, system):
    if choice in ("en", "zh"):
        return choice
    return "zh" if (system or "").lower().startswith(("zh", "chinese")) else "en"


def _language():
    try:
        choice = json.loads(SETTINGS.read_text("utf-8")).get("language")
    except (OSError, ValueError, AttributeError):
        choice = None
    if sys.platform == "win32":
        import ctypes
        system = locale.windows_locale.get(ctypes.windll.kernel32.GetUserDefaultUILanguage(), "en")
    else:
        system = locale.getlocale()[0]
    return resolve(choice, system)


LANGUAGE = _language()
_FILE = Path(__file__).with_name("Localizations.json")
if not _FILE.exists():
    _FILE = Path(__file__).resolve().parents[2] / "mac/Sources/AnyWay/Resources/Localizations.json"
ENGLISH = json.loads(_FILE.read_text(encoding="utf-8"))
_TOKEN = re.compile(r"\{(\d+)\}|\[(\d+)\|([^|\]]+)\|([^\]]+)\]")


def tr(key, *values, language=None):
    text = ENGLISH.get(key, key) if (language or LANGUAGE) == "en" else key

    def render(match):
        if match[1] is not None:
            return str(values[int(match[1])])
        return match[3] if str(values[int(match[2])]) == "1" else match[4]

    return _TOKEN.sub(render, text) if values else text
