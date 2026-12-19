import importlib.util
import os
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import Mock, patch

from anyway.core import Coordinate
from anyway.playback import Pair, PlaybackClock, Role, Starts

if importlib.util.find_spec("PySide6"):
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    from PySide6.QtCore import QThreadPool, Qt
    from anyway.monitor import NudgePanel, vector
    from PySide6.QtTest import QTest
    from PySide6.QtWidgets import QApplication, QWidget
    from anyway import app

    class MapView(QWidget):
        page = Mock()
        settings = Mock()
        loadFinished = Mock()
        setHtml = Mock()
else:
    app = None


class ClockTests(unittest.TestCase):
    def test_wall_and_playback_time(self):
        clock = PlaybackClock(100)
        clock.change(102, paused=True)
        clock.change(120, rate=4)
        self.assertEqual(clock.sample(130), (2, 2, True))
        clock.change(131, paused=False)
        clock.change(132, rate=.5)
        self.assertEqual(clock.sample(134), (5, 7, False))
        with self.assertRaises(ValueError):
            clock.change(135, rate=10)

    def test_roles_and_spread(self):
        a, b = ("ios", "A"), ("android", "B")
        with self.assertRaises(ValueError):
            Pair(Role(a, True), Role(a, True)).resolve([a, b])
        with self.assertRaises(ValueError):
            Pair(Role(a, False), Role(b, True)).resolve([a])
        starts = Starts([a, b])
        starts.record(a, 10)
        starts.record(a, 12)
        self.assertIsNone(starts.skew)
        starts.record(b, 10.125)
        self.assertEqual(starts.skew, 125)


@unittest.skipUnless(app, "Qt runtime required")
class PlaybackTests(unittest.TestCase):
    def setUp(self):
        self.qt = QApplication.instance() or QApplication([])
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        for replace in [patch.object(app, "SETTINGS", Path(directory.name) / "preferences"),
                        patch.object(app, "DRAFT", Path(directory.name) / "draft"),
                        patch.object(app, "QWebEngineView", MapView), patch.object(app, "QWebChannel"),
                        patch.object(app.MainWindow, "_show_startup_notices", lambda self: None)]:
            replace.start()
            self.addCleanup(replace.stop)
        w = self.window = app.MainWindow()
        w.pool = QThreadPool(w)
        w.pool.setMaxThreadCount(4)
        self.a, self.b = ("ios", "A"), ("android", "B")
        self.bridges = {self.a: Mock(), self.b: Mock()}
        w._backend = self.bridges.__getitem__
        w._set_devices(([self.a, self.b], [], False, [], {}, {}))
        w.pair = Pair(Role(self.a, False), Role(self.b, True))
        w.points = [Coordinate(0, 0), Coordinate(0, .03)]
        w._sync_text()
        w._device_drafts[self.b] = dict(w._draft_data(), latitude="1", longitude="2", points=[])

    def wait_for(self, predicate, timeout=4):
        end = time.monotonic() + timeout
        while not predicate() and time.monotonic() < end:
            QTest.qWait(10)
        self.assertTrue(predicate(), self.window.status.text())

    def tearDown(self):
        w = self.window
        w.stop_route()
        self.wait_for(lambda: not w.runners)
        w.close()
        w.deleteLater()
        self.qt.processEvents()

    def test_pause_resume_edit_and_recovery(self):
        w = self.window
        w.start_route()
        self.wait_for(lambda: w.starts.skew is not None)
        self.assertEqual(w.journal.positions[self.b][1], Coordinate(1, 2))
        self.assertIn("B ·", w.journal.positions[self.b][0])
        w.toggle_pause()
        QTest.qWait(150)
        n = self.bridges[self.a].set.call_count
        QTest.qWait(650)
        self.assertEqual(self.bridges[self.a].set.call_count, n)
        self.assertEqual(self.bridges[self.b].set.call_count, 1)
        w.speed.setValue(7)
        w._update_live_route()
        self.assertEqual(w.runners[self.a]._configuration.speedMetersPerSecond, 7)
        w.factor.setCurrentIndex(4)
        self.assertEqual(w.clock.rate, 4)
        w.toggle_pause()
        self.wait_for(lambda: self.bridges[self.a].set.call_count > n)
        self.bridges[self.a].clear.side_effect = RuntimeError("offline")
        w.restore_all()
        self.wait_for(lambda: not w.runners and not w._device_busy)
        self.assertEqual(w.owned, {self.a})
        self.assertIn("offline", w.status.text())
        self.bridges[self.a].clear.side_effect = None
        w.restore_all()
        self.wait_for(lambda: not w.owned)
        self.assertFalse(w.journal.positions)
        self.assertEqual(self.bridges[self.b].clear.call_count, 1)
        self.assertEqual(self.bridges[self.a].clear.call_count, 2)

    def test_nudge_throttle_focus_and_disconnect(self):
        w = self.window
        self.assertIsNone(vector([Qt.Key_W, Qt.Key_Down], 1, False))
        x, y = vector([Qt.Key_W, Qt.Key_D, Qt.Key_Up], 2, True)
        self.assertAlmostEqual(x ** 2 + y ** 2, 100)
        pad = NudgePanel(w)
        pad.prepare(self.a, Coordinate(0, 0))
        pad.show()
        pad.activateWindow()
        QTest.qWait(50)
        self.assertFalse(pad.enabled.isChecked())
        pad.enabled.setChecked(True)
        pad.pad.setFocus()
        self.wait_for(pad.pad.hasFocus)
        QTest.keyPress(pad.pad, Qt.Key_Right, Qt.ShiftModifier)
        self.wait_for(lambda: not w._device_busy)
        self.assertAlmostEqual(Coordinate(0, 0).distance(pad.point), 5, places=3)
        self.assertEqual(self.bridges[self.a].set.call_count, 1)
        pad.step.setFocus()
        self.wait_for(lambda: not pad.pad.held)
        QTest.qWait(260)
        self.assertEqual(self.bridges[self.a].set.call_count, 1)
        pad.pad.setFocus()
        self.wait_for(pad.pad.hasFocus)
        QTest.keyClick(pad.pad, Qt.Key_W)
        self.wait_for(lambda: not w._device_busy)
        self.assertFalse(pad.pad.held)
        self.assertEqual(self.bridges[self.a].set.call_count, 2)
        self.bridges[self.a].set.side_effect = RuntimeError("offline")
        QTest.qWait(230)
        QTest.keyClick(pad.pad, Qt.Key_A)
        self.wait_for(lambda: not w._device_busy)
        self.assertFalse(pad.enabled.isChecked())
        self.assertIn("offline", pad.error.text())
        pad.close()

    def test_resizable_monitor_reuses_workers(self):
        w = self.window
        w.start_route()
        self.wait_for(lambda: w.starts.skew is not None)
        original = w.runners[self.a]
        w.show_monitor()
        w.monitor.resize(495, 345)
        self.qt.processEvents()
        self.assertTrue(w.monitor.windowFlags() & Qt.WindowStaysOnTopHint)
        self.assertIn("B ·", w.monitor.detail.text())
        self.assertGreaterEqual(w.monitor.width(), 490)
        w.monitor.pause.click()
        self.assertTrue(w.clock.paused)
        w.monitor.close()
        self.assertIs(w.runners[self.a], original)
        self.assertFalse(w.monitor.timer.isActive())
        w.show_monitor()
        self.assertIs(w.runners[self.a], original)
        w.monitor.restore.click()
        self.wait_for(lambda: not w.runners and not w.owned)
        w.monitor.close()

    def test_failed_role_does_not_stop_peer(self):
        w = self.window
        self.bridges[self.b].set.side_effect = RuntimeError("disconnected")
        w.start_route()
        self.wait_for(lambda: self.bridges[self.a].set.call_count >= 2 and self.b not in w.runners)
        self.assertIn(self.a, w.runners)
        self.assertNotIn(self.b, w.journal.positions)
        w.stop_route()
        self.wait_for(lambda: not w.runners)
        self.assertIn("disconnected", w.status.text())
        self.assertIn(self.a, w.journal.positions)
        self.bridges[self.a].clear.assert_not_called()
