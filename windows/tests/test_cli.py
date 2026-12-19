import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch

from anyway import cli, cli_sessions
from anyway.core import Configuration, Coordinate

HERE = Path(__file__).resolve().parents[1]


class CliTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        env = patch.dict(os.environ, LOCALAPPDATA=tmp.name)
        env.start()
        self.addCleanup(env.stop)
        self.provider = Mock()
        self.provider.inventory.return_value = ["ios:example"]
        self.device = self.provider.connect.return_value
        self.route = self.root / "route.json"
        self.route.write_text(Configuration(route=[Coordinate(0, 0), Coordinate(.00003, 0)],
                                            speedMetersPerSecond=3).to_json(), encoding="utf-8")

    def invoke(self, *args, expected=0, **kwargs):
        buf = io.StringIO()
        with contextlib.redirect_stderr(io.StringIO()):
            code = cli.main([*map(str, args), "--json"], provider=self.provider, stream=buf, **kwargs)
        self.assertEqual(code, expected, buf.getvalue())
        records = [json.loads(line) for line in buf.getvalue().splitlines()]
        self.assertTrue(all(row["formatVersion"] == 1 for row in records))
        return records

    def test_explicit_selection_and_validation(self):
        self.provider.inventory.return_value = ["android:a", "ios:b"]
        self.invoke("set", "-2", "42", "--duration", 0, expected=3)
        self.device.set.assert_not_called()
        self.invoke("set", "-2", "42", "--duration", 0, "--device", "ios:b")
        self.device.set.assert_called_once_with("b", Coordinate(-2, 42))
        self.device.clear.assert_called_once_with("b")
        self.invoke("set", "nan", 0, expected=2)
        self.invoke("play", self.route, "--speed", -1, expected=2)
        self.invoke("play", self.route, "--timeout", "nan", expected=2)
        self.invoke("stop", "--session", "..", expected=3)
        self.invoke("stop", expected=2)
        self.invoke("clear", "--session", "", expected=3)

    def test_failure_cleanup_interrupt_and_keep(self):
        self.device.set.side_effect = RuntimeError("bridge failed")
        self.invoke("set", 0, 0, expected=4)
        self.device.clear.assert_called_once()
        self.device.reset_mock()
        self.device.set.side_effect = KeyboardInterrupt
        self.invoke("set", 0, 0, expected=130)
        self.device.clear.assert_called_once()
        self.device.reset_mock()
        self.device.set.side_effect = None
        self.invoke("set", 0, 0, "--keep", "--duration", 0)
        self.device.clear.assert_not_called()
        self.device.detach.assert_called_once()
        self.device.clear.side_effect = RuntimeError("offline")
        result = self.invoke("set", 0, 0, "--duration", 0, expected=5)
        self.assertIn("clear --device", result[-1]["message"])
        self.assertFalse(list(cli_sessions.directory().glob("*.json")))

    def test_dry_run_seed_gpx_and_timeouts(self):
        def samples(seed):
            return [x for x in self.invoke("play", self.route, "--seed", seed, "--passes", 2, "--dry-run")
                    if x["event"] == "sample"]
        self.assertEqual(samples(3), samples(3))
        self.assertNotEqual(samples(3), samples(4))
        self.provider.inventory.assert_not_called()
        path = HERE.parent / "tests/fixtures/segments.gpx"
        self.invoke("play", path, "--dry-run", expected=2)
        self.invoke("play", path, "--dry-run", "--segment", 2, "--ignore-metadata", expected=2)
        self.invoke("set", "--file", path, "--dry-run", "--segment", 1, "--ignore-metadata")
        self.invoke("play", self.route, "--timeout", .04, expected=4)
        self.device.clear.assert_called_once()

    def test_play_with_injected_faults_returns_to_route(self):
        def run(fault):
            events = self.invoke("play", self.route, "--dry-run", "--seed", "42", "--fault", fault,
                                 "--fault-start", 1, "--fault-duration", 2, "--passes", 5)
            return [e for e in events if e["event"] == "write"]
        skip, freeze, spike = run("skip"), run("freeze"), run("spike")
        for timeline in [skip, freeze]:
            self.assertEqual([e["elapsed"] for e in timeline if e["result"] == "skipped"], [1, 1.5, 2, 2.5])
            self.assertEqual(timeline[-1]["result"], "sent")
        self.assertGreater(freeze[-1]["elapsed"], skip[-1]["elapsed"])
        self.assertEqual(freeze[2]["theoretical"], freeze[4]["theoretical"])
        self.assertNotEqual(skip[2]["theoretical"], skip[4]["theoretical"])
        self.assertNotEqual(spike[2]["attempted"], spike[2]["theoretical"])
        self.assertEqual(spike[6]["attempted"], spike[6]["theoretical"])
        self.invoke("play", self.route, "--dry-run", "--fault", "spike", "--fault-count", 300, expected=2)

    def test_exclusive_lock_and_two_process_control(self):
        with cli_sessions.device_lock("ios:example"):
            self.invoke("clear", expected=3)
        self.invoke("clear")
        for verb in ("stop", "clear"):
            proc = subprocess.Popen([sys.executable, "-B", "-m", "anyway.cli", "play", str(self.route),
                                     "--dry-run", "--realtime", "--json", "--passes", "100", "--timeout", "20"],
                                    cwd=HERE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                header = json.loads(proc.stdout.readline())
                session = header["session"]
                self.assertEqual(json.loads(proc.stdout.readline())["event"], "sample")
                self.invoke("clear", "--dry-run", expected=3)
                self.invoke(verb, "--session", session, expected=3)
                ack = self.invoke(verb, "--session", session, "--timeout", "5", "--dry-run")
                self.assertEqual(ack[-1]["event"], "acknowledged")
                output, errors = proc.communicate(timeout=5)
                self.assertEqual(proc.returncode, 0, errors)
                events = [json.loads(line) for line in output.splitlines()]
                self.assertEqual(events[-1]["event"], "finished")
                self.assertEqual(events[-1]["location"], "retained" if verb == "stop" else "cleared")
                self.invoke(verb, "--session", session, "--dry-run", expected=3)
                self.assertFalse(any(p.suffix != ".lock" for p in cli_sessions.directory().iterdir()))
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    proc.wait(5)

    def test_crashed_session_removed_when_lock_is_reacquired(self):
        with cli_sessions.device_lock("ios:example") as key:
            abandoned = cli_sessions.Session(key, False)
            abandoned.__enter__()
            abandoned.mailbox.write_text("{}", encoding="utf-8")
        self.invoke("clear")
        self.assertFalse(abandoned.active.exists())
        self.assertFalse(abandoned.mailbox.exists())
        self.invoke("stop", "--session", abandoned.id, expected=3)

    def test_no_qt_import(self):
        output = subprocess.check_output([sys.executable, "-B", "-c",
            "import sys; from anyway import cli; assert 'PySide6' not in sys.modules; "
            "raise SystemExit(cli.main(['devices','--dry-run','--json']))"], cwd=HERE)
        self.assertEqual(json.loads(output)["devices"], ["virtual:local"])
