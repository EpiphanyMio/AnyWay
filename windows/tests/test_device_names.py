import importlib.util
import json
import os
import tempfile
import unittest
from pathlib import Path
from threading import Event
from time import monotonic
from unittest.mock import Mock, patch

if importlib.util.find_spec("PySide6") is not None:
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    from PySide6.QtCore import QPoint, Qt, QThreadPool
    from PySide6.QtTest import QTest
    from PySide6.QtWidgets import QApplication, QComboBox, QLabel, QMainWindow, QToolButton, QVBoxLayout, QWidget
    from anyway import app
    from anyway.user_data import recent_ip_connections
else:
    QApplication = None


@unittest.skipUnless(QApplication, "PySide6 is required for device panel tests")
class DevicePanelTests(unittest.TestCase):
    def test_categories_preserve_route_and_point_and_filter_speed_options(self):
        qt = QApplication.instance() or QApplication([])

        class MapView(QWidget):
            page = Mock()
            settings = Mock()
            loadFinished = Mock()
            setHtml = Mock()

        with tempfile.TemporaryDirectory() as tmp, patch.object(app, "SETTINGS", Path(tmp) / "settings.json"), \
             patch.object(app, "DRAFT", Path(tmp) / "draft.json"), patch.object(app, "QWebEngineView", MapView), \
             patch.object(app, "QWebChannel"), patch.object(app.MainWindow, "_show_startup_notices"):
            window = app.MainWindow()
            try:
                tabs = window.categories
                self.assertEqual([tabs.tabText(i) for i in range(tabs.count())], ["设备", "单点", "路线", "参数"])
                self.assertEqual(tabs.currentIndex(), 0)
                window._search_done([dict(name="校园", subtitle="", point=app.Coordinate(39, 116), school=False)])
                window.place_to_route()
                self.assertEqual(tabs.currentIndex(), 2)
                window.map_clicked(39.1, 116)
                window.place_as_point()
                self.assertEqual(tabs.currentIndex(), 1)
                window.map_clicked(39.2, 116)
                tabs.setCurrentIndex(3)
                self.assertTrue(window.interval.isHidden())
                window.dynamic.setChecked(True)
                self.assertFalse(window.preset.isHidden())
                window.dynamic_mode.setCurrentIndex(1)
                self.assertFalse(window.interval.isHidden())
                self.assertTrue(window.preset.isHidden())
                window.interval.setValue(1.5)
                tabs.setCurrentIndex(0)
                tabs.setCurrentIndex(2)
                self.assertEqual(window.category_pages.currentIndex(), 2)
                self.assertEqual(window.interval.value(), 1.5)
                self.assertEqual(window.latitude.text(), "39.2")
                self.assertEqual(len(window.points), 2)
            finally:
                window.close()
                qt.processEvents()

    def test_history_reconnect_uses_saved_identity_and_device_rename_survives_refresh(self):
        qt = QApplication.instance() or QApplication([])
        with tempfile.TemporaryDirectory() as tmp, patch.object(app, "SETTINGS", Path(tmp) / "settings.json"), \
             patch.object(app.MainWindow, "_update_action_state"):
            window = app.MainWindow.__new__(app.MainWindow)
            QMainWindow.__init__(window)
            window.settings = {"direct_iphone": {"address": "192.0.2.1", "udid": "A"}}
            window.device_aliases = window.settings.setdefault("device_aliases", {})
            window.recent_ips = recent_ip_connections(window.settings)
            window.route_editor = QComboBox(window)
            window._route_scope = None
            window.direct_iphone_addresses = {}
            window._refreshing = False
            panel = QWidget(window)
            window._build_device_panel(QVBoxLayout(panel))
            window.status = QLabel(window)
            window._device_task = lambda work, done, *args: done(work())
            with patch.object(app.QInputDialog, "getText", return_value=("校园网", True)):
                window.rename_ip_button.click()
            window.iphone_ip.setText("192.0.2.2")
            with patch.object(app, "check_ip", side_effect=RuntimeError("连接失败")), \
                 self.assertRaises(RuntimeError):
                window.connect_ios_ip()
            self.assertEqual(window.recent_combo.count(), 1)
            with patch.object(app, "check_ip", return_value="A") as check:
                window.reconnect_button.click()
                check.assert_called_once_with("192.0.2.1", "A")
            with patch.object(app.QInputDialog, "getText", return_value=("我的手机", True)):
                window.rename_device_button.click()
            self.assertEqual(window.device_combo.count(), 1)
            self.assertIn("我的手机", window.device_combo.currentText())
            window._set_devices(([("ios", "A")], [], False, [], {"A": "USB"}, {}))
            self.assertIn("我的手机", window.device_combo.currentText())
            self.assertIn("USB", window.device_combo.currentText())
            self.assertIn("校园网", window.recent_combo.currentText())
            self.assertTrue(window.recent_combo.currentText().startswith("我的手机"))
            self.assertIn("网络：校园网", window.recent_combo.currentText())
            with patch.object(app.QInputDialog, "getText", return_value=("新名称", True)):
                window.rename_recent_device_button.click()
            self.assertTrue(window.device_combo.currentText().startswith("新名称"))
            self.assertTrue(window.recent_combo.currentText().startswith("新名称"))

            window.setCentralWidget(panel)
            window.show()
            qt.processEvents()
            disclosure = next(button for button in panel.findChildren(QToolButton)
                              if button.text() == "首次无线配对")
            self.assertFalse(window.wireless_button.isVisible())
            QTest.mouseClick(disclosure, Qt.MouseButton.LeftButton,
                             pos=QPoint(disclosure.width() - 20, disclosure.height() // 2))
            self.assertTrue(window.wireless_button.isVisible())
            QTest.mouseClick(disclosure, Qt.MouseButton.LeftButton,
                             pos=QPoint(disclosure.width() - 20, disclosure.height() // 2))
            self.assertFalse(window.wireless_button.isVisible())
            prefs = json.loads(app.SETTINGS.read_text(encoding="utf-8"))
            self.assertEqual(recent_ip_connections(prefs)[0]["name"], "校园网")
            self.assertEqual(prefs["device_aliases"]["ios:A"], "新名称")
            self.assertEqual(window.device_combo.count(), 1)
            window.deleteLater()
            qt.processEvents()

    def test_fast_devices_and_ip_connect_are_available_during_a_slow_scan(self):
        qt = QApplication.instance() or QApplication([])
        release_iphone_probe = Event()
        release_ip_check = Event()

        class MapView(QWidget):
            page = Mock()
            settings = Mock()
            loadFinished = Mock()
            setHtml = Mock()

        def slow_iphone_probe():
            release_iphone_probe.wait(5)
            return ["PHONE"], [], {"PHONE": "USB"}

        def wait_for(predicate):
            deadline = monotonic() + 2
            while not predicate() and monotonic() < deadline:
                QTest.qWait(10)
            self.assertTrue(predicate())

        with tempfile.TemporaryDirectory() as tmp, patch.object(app, "SETTINGS", Path(tmp) / "settings.json"), \
             patch.object(app, "DRAFT", Path(tmp) / "draft.json"), \
             patch.object(app, "QWebEngineView", MapView), patch.object(app, "QWebChannel"), \
             patch.object(app.MainWindow, "_show_startup_notices", lambda self: self.refresh_devices()), \
             patch.object(app, "connected_devices_with_status", slow_iphone_probe), \
             patch.object(app, "connected_android_devices", return_value=["ANDROID"]), \
             patch.object(app, "configure_hdc", return_value=None), \
             patch.object(app, "harmony_usb_connected", return_value=False), \
             patch.object(app, "check_ip", return_value="PHONE"):
            window = app.MainWindow()
            window.pool = QThreadPool(window)
            window.pool.setMaxThreadCount(3)
            try:
                wait_for(lambda: window.device_combo.currentData() == ("android", "ANDROID"))
                self.assertTrue(window._refreshing)
                self.assertFalse(window.refresh_button.isEnabled())
                self.assertEqual(window.refresh_button.text(), "刷新中…")
                self.assertTrue(window.ip_button.isEnabled())

                window.iphone_ip.setText("192.0.2.1")
                window.ip_button.click()
                wait_for(lambda: window.device_combo.currentData() == ("ios", "PHONE"))
                release_iphone_probe.set()
                wait_for(lambda: not window._refreshing)

                self.assertEqual(window.device_combo.currentData(), ("ios", "PHONE"))
                self.assertIn("192.0.2.1", window.device_combo.currentText())
                self.assertEqual(window.direct_iphone_addresses, {"PHONE": "192.0.2.1"})
                self.assertTrue(window.refresh_button.isEnabled())
                self.assertEqual(window.refresh_button.text(), "刷新设备")
                self.assertTrue(window.search_results.isHidden())
                place = dict(name="校园", subtitle="运动场", point=app.Coordinate(39, 116), school=False)
                window._search_done([place])
                self.assertFalse(window.search_results.isHidden())
                window.results_toggle.click()
                self.assertTrue(window.search_results.isHidden())
                window.results_toggle.click()
                self.assertFalse(window.search_results.isHidden())
                self.assertEqual(window.selected_place, place)
                window._search_done([])
                self.assertTrue(window.search_results.isHidden())
                self.assertTrue(window.results_toggle.isHidden())

                def slow_ip_check(address, expected):
                    release_ip_check.wait(5)
                    return "PHONE"

                release_iphone_probe.clear()
                with patch.object(app, "check_ip", slow_ip_check):
                    window.refresh_devices()
                    window.iphone_ip.setText("192.0.2.2")
                    window.ip_button.click()
                    release_iphone_probe.set()
                    wait_for(lambda: window._pending_device_refresh is not None)
                    release_ip_check.set()
                    wait_for(lambda: not window._refreshing)
                self.assertIn("192.0.2.2", window.device_combo.currentText())
                self.assertEqual(window.direct_iphone_addresses, {"PHONE": "192.0.2.2"})
            finally:
                release_iphone_probe.set()
                release_ip_check.set()
                window.pool.waitForDone(5000)
                qt.processEvents()
                window.close()
