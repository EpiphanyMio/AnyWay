import json
from pathlib import Path
import unittest

from anyway.core import Configuration


class SchemaTests(unittest.TestCase):
    def test_unknown_preset_never_silently_falls_back(self):
        raw = json.loads(Configuration().to_json())
        for value in ("future-preset", None, "standard"):
            raw["dynamicSpeedPlan"]["preset"] = value
            with self.assertRaises(ValueError):
                Configuration.from_json(json.dumps(raw))

    def test_old_files_and_wire_keys(self):
        fixtures = Path(__file__).resolve().parents[2] / "tests/fixtures/schema1.json"
        for raw in json.loads(fixtures.read_text(encoding="utf8")):
            with self.subTest(raw=raw):
                config = Configuration.from_json(json.dumps(raw))
                new = json.loads(config.to_json())
                for key, value in raw.items():
                    self.assertEqual(new[key], value)
                self.assertEqual(new["schemaVersion"], 1)
                self.assertEqual(new["pathVariationMeters"], raw.get("pathVariationMeters", 2))
                self.assertEqual(new["dynamicSpeedPlan"]["preset"], raw.get("dynamicSpeedPlan", {}).get("preset", "campus"))
