"""Exercise the actual codecs in both directions, including the iPhone options model."""
from pathlib import Path
import json
import subprocess
import sys
import tempfile
import ipaddress
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "windows"))
from anyway import gpx, lan_share
from anyway.core import Configuration


def check():
    examples = json.loads((ROOT / "tests/fixtures/schema1.json").read_text(encoding="utf8"))
    with tempfile.TemporaryDirectory() as name:
        directory = Path(name)
        swift = ROOT / "mac/Sources/AnyWay"
        files = [swift / (n + ".swift") for n in
                 ("Language", "LocalTransfer", "GPX", "Route", "MotionProfile", "RouteConfiguration", "LocalPreferences")]
        binary = directory / "interop"
        subprocess.run(["swiftc", "-DDEBUG", *files, ROOT / "ios/AnyWay/RouteOptions.swift", ROOT / "tests/Interop.swift",
                        "-o", binary], check=True)
        for i, example in enumerate(examples):
            config = Configuration.from_json(json.dumps(example))
            encoded = config.to_json() if i else json.dumps(example)
            (directory / f"from-python-{i}.json").write_text(encoded, encoding="utf8")
        doc = gpx.decode((ROOT / "tests/fixtures/segments.gpx").read_bytes())
        (directory / "from-python.gpx").write_bytes(gpx.encode(doc.segments))
        interface = ipaddress.ip_interface("127.0.0.1/8")
        with patch.object(lan_share, "allowed", return_value=True), \
             patch.object(lan_share, "interfaces", return_value=[("test", interface)]):
            snapshot = lan_share.Snapshot(interface, (directory / "from-python-2.json").read_bytes())
        try:
            # The public parser rejects loopback. Test the same QR shape using a private
            # example address and direct only the debug transport to loopback.
            (directory / "share.txt").write_text(snapshot.code.replace("127.0.0.1", "192.168.0.2"), encoding="ascii")
            subprocess.run([binary, directory], check=True, timeout=30)
            snapshot.thread.join(timeout=2)
            assert snapshot.status == "complete"
            print("PASS: Swift downloaded, retried, decoded and acknowledged a Python snapshot")
        finally:
            snapshot.close()
        assert gpx.decode((directory / "from-swift.gpx").read_bytes()).segments == doc.segments
        print("PASS: four GPX segments round-trip in order through both codecs")
        for i, example in enumerate(examples):
            encoded = (directory / f"from-swift-{i}.json").read_text(encoding="utf8")
            assert Configuration.from_json(encoded) == Configuration.from_json(json.dumps(example))
            assert json.loads(encoded)["dynamicSpeedPlan"]["preset"] == example.get("dynamicSpeedPlan", {}).get("preset", "campus")
        print("PASS: 4 schema 1 fixtures, Python -> Swift -> defaults -> iPhone editor -> Python")


if __name__ == "__main__":
    check()
