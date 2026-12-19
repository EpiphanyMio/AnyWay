"""Exercise the actual codecs in both directions, including the iPhone options model."""
from pathlib import Path
import json
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "windows"))
from anyway import gpx
from anyway.core import Configuration


def check():
    examples = json.loads((ROOT / "tests/fixtures/schema1.json").read_text(encoding="utf8"))
    with tempfile.TemporaryDirectory() as name:
        directory = Path(name)
        swift = ROOT / "mac/Sources/AnyWay"
        files = [swift / (n + ".swift") for n in
                 ("Language", "GPX", "Route", "MotionProfile", "RouteConfiguration", "LocalPreferences")]
        binary = directory / "interop"
        subprocess.run(["swiftc", *files, ROOT / "ios/AnyWay/RouteOptions.swift", ROOT / "tests/Interop.swift",
                        "-o", binary], check=True)
        for i, example in enumerate(examples):
            config = Configuration.from_json(json.dumps(example))
            encoded = config.to_json() if i else json.dumps(example)
            (directory / f"from-python-{i}.json").write_text(encoded, encoding="utf8")
        doc = gpx.decode((ROOT / "tests/fixtures/segments.gpx").read_bytes())
        (directory / "from-python.gpx").write_bytes(gpx.encode(doc.segments))
        subprocess.run([binary, directory], check=True)
        assert gpx.decode((directory / "from-swift.gpx").read_bytes()).segments == doc.segments
        print("PASS: four GPX segments round-trip in order through both codecs")
        for i, example in enumerate(examples):
            encoded = (directory / f"from-swift-{i}.json").read_text(encoding="utf8")
            assert Configuration.from_json(encoded) == Configuration.from_json(json.dumps(example))
            assert json.loads(encoded)["dynamicSpeedPlan"]["preset"] == example.get("dynamicSpeedPlan", {}).get("preset", "campus")
        print("PASS: 4 schema 1 fixtures, Python -> Swift -> defaults -> iPhone editor -> Python")


if __name__ == "__main__":
    check()
