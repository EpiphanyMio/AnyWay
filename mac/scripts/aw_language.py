"""Messages from the bundled iPhone helper follow the parent application's language."""
import json
import os
from pathlib import Path

_file = Path(__file__).with_name("Localizations.json")
if not _file.is_file():
    _file = Path(__file__).resolve().parents[1] / "Sources/AnyWay/Resources/Localizations.json"
_english = json.loads(_file.read_text(encoding="utf-8"))


def tr(key, *args):
    text = _english.get(key, key) if os.environ.get("ANYWAY_LANGUAGE") == "en" else key
    return text.format(*args) if args else text
