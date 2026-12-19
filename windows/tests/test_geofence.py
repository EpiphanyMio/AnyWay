import csv
import io
import json
import unittest
from unittest.mock import Mock
from datetime import datetime, timezone

from anyway.core import Coordinate, Configuration
from anyway.geofence import Fence, Journal, Visit, sheet_cell


class FenceTests(unittest.TestCase):
    def setUp(self):
        self.origin = Coordinate(0, 179.99995)
        self.book = Journal()
        self.key = self.book.save(self.origin, 10, 5, 2)
        self.book.begin("a", ' =bad,"test"', "route")
        self.book.begin("b", "Device B", "route")

    def test_edge_equals_and_no_flapping(self):
        fence = self.book.fences[self.key]
        state = Visit()
        samples = [11, 10, 11, 12, 10, 11, 12, 12.001, 11, 10, 13]
        self.assertEqual([state.sample(fence, d, i) for i, d in enumerate(samples)],
            [None, "ENTER", None, None, None, None, "DWELL", "EXIT", None, "ENTER", "EXIT"])
        for radius, dwell, margin in [(0, 2, 0), (10, 0, 1), (1, 2, 2), (float("nan"), 3, 1)]:
            with self.assertRaises(ValueError):
                Fence("F", self.origin, radius, dwell, margin)

    def test_pause_dateline_devices_and_export(self):
        across = self.origin.moved(8, 0)
        self.assertLess(across.longitude, -179)
        self.book.sent("a", across, 0, datetime(2026, 1, 1, tzinfo=timezone.utc))
        self.book.sent("b", self.origin.moved(20, 0), 1)
        self.book.pause(True, 2)
        self.book.pause(False, 100)
        self.book.sent("a", across, 102)
        self.book.sent("b", self.origin, 102)
        self.book.sent("a", across, 103)
        self.book.sent("a", across, 113)
        self.book.sent("b", self.origin.moved(13, 0), 103)
        self.assertEqual([r.event for r in self.book.events], ["ENTER", "ENTER", "DWELL", "EXIT"])
        events = json.loads(self.book.export())["events"]
        self.assertEqual(events[0]["timestamp"], "2026-01-01T00:00:00.000+00:00")
        self.assertNotEqual(events[0]["session"], events[1]["session"])
        self.assertEqual(events[0]["session"], events[2]["session"])
        self.assertEqual(events[0]["source"], "local-reference/bridge-set")
        rows = list(csv.DictReader(io.StringIO(self.book.export(True))))
        self.assertEqual(rows[0]["device"], "'" + events[0]["device"])
        self.assertAlmostEqual(float(rows[0]["longitude"]), across.longitude)
        for text in ["\t12", "=NOW()", " @abc", "＋42", "\rX", " -ABC"]:
            self.assertTrue(sheet_cell(text).startswith("'"))

    def test_edit_clear_restart(self):
        self.book.save(self.origin, 20, 3, 0)
        self.book.sent("a", self.origin, 1)
        self.book.save(self.origin, 5, 4, 1, self.key)
        self.book.sent("a", self.origin, 5)
        self.book.remove(self.key)
        self.book.sent("a", self.origin, 12)
        self.assertEqual([e.event for e in self.book.events], ["ENTER", "ENTER", "ENTER", "DWELL"])
        self.book.clear("a")
        self.assertNotIn("a", self.book.positions)
        self.book.begin("a", "new", "route")
        self.book.sent("a", self.origin, 13)
        self.assertEqual(self.book.events[-1].event, "ENTER")

    def test_failed_writes_emit_no_sample(self):
        try:
            from anyway.app import RouteRunner
        except ModuleNotFoundError as exc:
            if exc.name != "PySide6":
                raise
            self.skipTest("Qt runtime required")
        session = Mock()
        session.set.side_effect = [RuntimeError("link down"), None]
        route = Configuration(route=[self.origin, self.origin.moved(100, 0)])
        runner = RouteRunner(session, ("ios", "a"), route, 0, 0, 1)
        runner.signals.sent.connect(lambda target, point, now, wall: self.book.sent("a", point, now, wall))
        with self.assertRaises(RuntimeError):
            runner._write(self.origin)
        self.assertFalse(self.book.events)
        runner._write(self.origin)
        self.assertEqual(len(self.book.events), 1)
