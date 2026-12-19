"""Windows desktop UI. Run with `python -m anyway.app`."""
from __future__ import annotations

from .language import LANGUAGE, tr

from dataclasses import asdict
from functools import partial
import ctypes
import json
from pathlib import Path
import random
import sys
import threading
from time import monotonic as sample_clock
from datetime import datetime, timezone
import time

from PySide6.QtCore import QEvent, QLocale, QTranslator, QLibraryInfo, QObject, QRunnable, Qt, QThreadPool, QTimer, QUrl, Signal, Slot
from PySide6.QtGui import QDesktopServices, QIcon, QTextDocument
from PySide6.QtWidgets import (QApplication, QCheckBox, QComboBox, QDialog, QDoubleSpinBox,
    QFileDialog, QFormLayout, QGroupBox, QHBoxLayout, QInputDialog, QLabel, QLineEdit, QListWidget, QMenu, QToolButton,
    QMainWindow, QMessageBox, QPushButton, QScrollArea, QSpinBox, QSplitter,
    QTabWidget, QTextEdit, QVBoxLayout, QWidget)
from PySide6.QtWebChannel import QWebChannel
from PySide6.QtWebEngineCore import QWebEngineSettings
from PySide6.QtWebEngineWidgets import QWebEngineView

from . import gpx
from .geofence import Journal
from .faults import FaultPlan, WriteLog, MASK, STEP
from .fault_panel import FaultPanel
from .fence_panel import FencePanel
from .share_panel import SharePanel
from .playback import PlaybackClock, Starts, RATES
from .role_panel import RolePanel
from .monitor import FloatingMonitor, NudgePanel
from .core import (PRESET_WIRE, preset_from_wire, Configuration, Coordinate, DynamicPlan, LiveRoute, RouteStepper,
                   closed, generate_track, pace_to_speed, parse_points, route_length, speed_to_pace)
from .ios import PhoneSession, check_ip, connected_devices_with_status, prepare_wireless
from .place_search import DEMO, ENDPOINT, USER_AGENT, SearchRequests, coordinate_query, search_places
from .release_notes import load as load_release_notes
from .update_check import UpdateResult, check_update, current_version
from .android import AndroidBridge, connected_devices as connected_android_devices
from .driver_check import (DriverReport, install_apple_devices,
                           probe as probe_ios_drivers)
from .harmony import (HarmonyBridge, configure_hdc,
                      connected_devices as connected_harmony_devices,
                      harmony_usb_connected)
from .user_data import APP_DIR, DRAFT, SETTINGS, migrate_legacy_data, recent_ip_connections, remember_ip
from .workbench_theme import workbench_theme

ES_CONTINUOUS = 0x80000000
ES_SYSTEM_REQUIRED = 0x00000001

RESEARCH_NOTICE = (tr("模拟位置可能影响本机其他应用。请仅在获授权的设备上进行开发与测试，结束后清除定位并核对实际位置。"))


class TaskSignals(QObject):
    result = Signal(object)
    error = Signal(str)


class Task(QRunnable):
    def __init__(self, fn):
        super().__init__()
        self.fn = fn
        self.signals = TaskSignals()

    def run(self):
        try:
            self.signals.result.emit(self.fn())
        except Exception as exc:
            self.signals.error.emit(str(exc))


class UpdateSettings(QWidget):
    def __init__(self, current, check, ignore):
        super().__init__()
        self.result = None
        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        current_row = QHBoxLayout()
        current_row.addWidget(QLabel(tr("当前版本：{0}", current)), 1)
        self.check_button = QPushButton(tr("检查更新"))
        self.check_button.clicked.connect(check)
        current_row.addWidget(self.check_button)
        layout.addLayout(current_row)

        self.latest_row = QWidget()
        latest_layout = QHBoxLayout(self.latest_row)
        latest_layout.setContentsMargins(0, 0, 0, 0)
        self.toggle = QToolButton()
        self.toggle.setCheckable(True)
        self.toggle.setAutoRaise(True)
        self.toggle.setToolButtonStyle(Qt.ToolButtonStyle.ToolButtonTextBesideIcon)
        self.toggle.toggled.connect(self._expand)
        latest_layout.addWidget(self.toggle)
        latest_layout.addStretch()
        self.ignore_button = QPushButton(tr("忽略本次更新"))
        self.ignore_button.clicked.connect(lambda: ignore(self.result))
        latest_layout.addWidget(self.ignore_button)
        layout.addWidget(self.latest_row)

        self.details = QWidget()
        details_layout = QVBoxLayout(self.details)
        details_layout.setContentsMargins(0, 0, 0, 0)
        self.notes = QTextEdit()
        self.notes.setReadOnly(True)
        self.notes.setFixedHeight(150)
        details_layout.addWidget(self.notes)
        download = QPushButton(tr("打开新版下载页"))
        download.clicked.connect(lambda: QDesktopServices.openUrl(QUrl(self.result.release_url)))
        details_layout.addWidget(download, alignment=Qt.AlignmentFlag.AlignLeft)
        layout.addWidget(self.details)
        self.latest_row.hide()
        self._expand(False)

    def _expand(self, expanded):
        self.toggle.setArrowType(Qt.ArrowType.DownArrow if expanded else Qt.ArrowType.RightArrow)
        self.details.setVisible(expanded and self.result is not None and self.result.available)

    def render(self, result, ignored_through, checking):
        previous = self.result
        self.result = result
        self.check_button.setEnabled(not checking)
        self.check_button.setText(tr("正在检查…") if checking else tr("检查更新"))
        available = bool(result and result.available)
        self.latest_row.setVisible(available)
        if available:
            if previous is None or previous.latest != result.latest:
                self.toggle.setChecked(False)
            self.toggle.setText(tr("最新版本：{0}", result.latest))
            can_ignore = result.should_prompt(ignored_through)
            self.ignore_button.setEnabled(can_ignore)
            self.ignore_button.setText(tr("忽略本次更新") if can_ignore else tr("已忽略此版本"))
            if result.notes:
                self.notes.document().setMarkdown(
                    result.notes, QTextDocument.MarkdownFeature.MarkdownNoHTML)
            else:
                self.notes.setPlainText(tr("发布页暂无更新说明。"))
        self._expand(self.toggle.isChecked())


class _ClickToWheelSpinBox:
    """Let the sidebar scroll until the user clicks this particular spin box."""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._wheel_enabled = False
        self._editor = self.findChild(QLineEdit)
        self._editor.installEventFilter(self)

    def eventFilter(self, watched, event):
        if watched is self._editor:
            if event.type() == QEvent.Type.MouseButtonPress and event.button() == Qt.MouseButton.LeftButton:
                self._wheel_enabled = True
            elif event.type() == QEvent.Type.FocusOut:
                self._wheel_enabled = False
        return super().eventFilter(watched, event)

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self._wheel_enabled = True
        super().mousePressEvent(event)

    def focusOutEvent(self, event):
        self._wheel_enabled = False
        super().focusOutEvent(event)

    def wheelEvent(self, event):
        if self._wheel_enabled and self.hasFocus():
            super().wheelEvent(event)
        else:
            event.ignore()


class ClickToWheelSpinBox(_ClickToWheelSpinBox, QSpinBox):
    pass


class ClickToWheelDoubleSpinBox(_ClickToWheelSpinBox, QDoubleSpinBox):
    pass


class MapBridge(QObject):
    clicked = Signal(float, float)
    point_moved = Signal(int, float, float)

    @Slot(float, float)
    def mapClicked(self, latitude, longitude):
        self.clicked.emit(latitude, longitude)

    @Slot(int, float, float)
    def pointMoved(self, index, latitude, longitude):
        self.point_moved.emit(index, latitude, longitude)


class RouteSignals(QObject):
    sent = Signal(object, object, float, object)
    trace = Signal(object, object)
    progress = Signal(object, float)
    status = Signal(str)
    preview = Signal(object, object)
    finished = Signal(object, str)


class RouteRunner(QRunnable):
    def __init__(self, session, target, config, seed, index, count, plan=None, clock=None):
        super().__init__()
        self.session, self.target = session, target
        self._configuration = config
        self._lock = threading.Lock()
        self.hold = config if isinstance(config, Coordinate) else None
        self.plan = FaultPlan() if self.hold else plan or FaultPlan()
        self.plan.check_backend(target[0])
        self.clock = clock or PlaybackClock(now=0)
        self.seed = seed
        self.route = None if self.hold else LiveRoute(config, seed, index, count)
        self.stop_event = threading.Event()
        self.signals = RouteSignals()

    def update(self, config):
        with self._lock:
            self._configuration = config

    def _write(self, point):
        self.session.set(self.target[1], point)
        self.signals.sent.emit(self.target, point, sample_clock(), datetime.now(timezone.utc))

    def _deliver(self, point, previous, elapsed, finished=False):
        if self.plan.mode == "off":
            self._write(point)
            return True
        decision = self.plan.decide(point, previous, elapsed, self.seed, finished)
        if decision.attempted is None:
            result = "skipped"
        else:
            try:
                self._write(decision.attempted)
            except Exception:
                self.signals.trace.emit(self.target, decision.record(self.seed, "failed"))
                raise
            result = "sent"
        self.signals.trace.emit(self.target, decision.record(self.seed, result))
        return result == "sent"

    def _update_route(self):
        with self._lock:
            self.route.update(self._configuration)

    def run(self):
        route = self.route
        tick = 1 if self.target[0] == "harmony" else .5
        error = ""
        execution_state = None
        previous_state = 0
        controls_awake = getattr(self.session, "set_keep_awake", None)
        wake_available = False
        wake_attempted = False
        try:
            if self.stop_event.is_set():
                return
            if sys.platform == "win32":
                execution_state = ctypes.windll.kernel32.SetThreadExecutionState
                execution_state.argtypes = [ctypes.c_uint32]
                execution_state.restype = ctypes.c_uint32
                # Continuous and system required. Each worker owns its own request.
                previous_state = execution_state(ES_CONTINUOUS | ES_SYSTEM_REQUIRED)
            while self.clock.sample(sample_clock())[2]:
                if self.stop_event.wait(.1):
                    return
            if self.hold:
                self._write(self.hold)
                return
            elapsed = 0.0
            self._deliver(route.point, 0, 0)
            pending_final = False
            if controls_awake and not self.stop_event.is_set():
                wake_attempted = True
                wake_available = self._request_awake(controls_awake, True)
            supports_wake = wake_available
            last = time.monotonic()
            active, scaled, _ = self.clock.sample(last)
            next_wake_renewal = last + 15
            previous_status = ""
            while not self.stop_event.is_set() and (not route.finished or pending_final):
                if not pending_final:
                    self._update_route()
                if route.finished and not pending_final:
                    break
                if route.preview_changed:
                    self.signals.preview.emit(self.target, route.preview())
                recovery = tr(" · 低速段") if route.motion.recovery_left else ""
                wake_status = "" if wake_available else tr(" · 设备端防休眠不可用")
                status = tr("{0} · 第 {1}/{2} 次{3}{4}", self.target[1][-8:], route.lap + 1, route.config.passes, recovery, wake_status)
                if self.plan.mode != "off":
                    status += " · " + (tr("路线已结束，等待恢复发送。") if pending_final else self.plan.title)
                if status != previous_status:
                    self.signals.status.emit(status)
                    previous_status = status
                if self.stop_event.wait(max(0, tick - (time.monotonic() - last))):
                    break
                if supports_wake and time.monotonic() >= next_wake_renewal:
                    wake_available = self._request_awake(controls_awake, True)
                    next_wake_renewal = time.monotonic() + (15 if wake_available else 4)
                if self.stop_event.is_set():
                    break
                now = time.monotonic()
                wall, next_scaled, paused = self.clock.sample(now)
                if paused or wall <= active:
                    last = now
                    continue
                previous = elapsed
                elapsed += wall - active
                rate = (next_scaled - scaled) / (wall - active)
                active, scaled = wall, next_scaled
                if not pending_final:
                    self._update_route()
                    if route.finished:
                        break
                    delta = self.plan.step(previous, elapsed)
                    if delta > 0:
                        route.advance(delta * rate)
                sent = self._deliver(route.point, previous, elapsed, route.finished)
                pending_final = route.finished and not sent
                fraction = route.stepper.travelled / max(.001, route.stepper.total)
                self.signals.progress.emit(self.target, 1.0 if route.finished else
                                           min(1.0, (route.lap + fraction) / route.config.passes))
                last = now
        except Exception as exc:
            error = f"{self.target[1][-8:]} · {exc}"
        finally:
            if wake_attempted:
                self._request_awake(controls_awake, False)
            if previous_state:
                execution_state(previous_state | ES_CONTINUOUS)
            self.signals.finished.emit(self.target, error)

    def _request_awake(self, control, enabled):
        try:
            control(self.target[1], enabled)
            return True
        except (OSError, RuntimeError, ValueError):
            return False


class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("AnyWay · Windows")
        available = QApplication.primaryScreen().availableGeometry()
        self.resize(min(1250, available.width()), min(820, available.height()))
        self.pool = QThreadPool(self)
        self.direct_iphone_addresses = {}
        self.ios_sessions = {}
        self.android_bridge = AndroidBridge()
        self.harmony_bridge = HarmonyBridge()
        self.runners = {}
        self.journal = Journal()
        self.progress = {}
        self.monitor = None
        self.nudge_panel = None
        self.pair = None
        self.clock = PlaybackClock()
        self.starts = Starts()
        self.owned = set()
        self.restore_pending = False
        self.fault_plan = FaultPlan()
        self.write_log = WriteLog()
        self.fence_panel = None
        self._run_errors = []
        self._stopping = False
        self._previews = {}
        self._refreshing = False
        self._pending_device_refresh = None
        self._refresh_ip_choices = set()
        self._usb_iphones = set()
        self._update_result = None
        self._update_check_running = False
        self._manual_update_check = False
        self.update_settings = None
        self._route_scope = None
        self._loading_draft = False
        self._shared_draft = None
        self._device_drafts = {}
        self._editor_baseline = None
        self._last_live_draft = None
        self._device_busy = False
        self.points = []
        self.search_requests = SearchRequests()
        self.places = []
        self.selected_place = None
        self.text_pending = False
        self._cleared_draft_snapshot = None
        self.map_ready = False
        self.settings = self._read_json(SETTINGS, {"restore": True, "auto_refresh": True, "history": []})
        self.recent_ips = recent_ip_connections(self.settings)
        self.device_aliases = self.settings.setdefault("device_aliases", {})
        self._build_ui()
        self._apply_style()
        QApplication.styleHints().colorSchemeChanged.connect(self._system_theme_changed)
        self._load_draft()
        self._update_action_state()
        self.live_timer = QTimer(self)
        self.live_timer.timeout.connect(self._update_live_route)
        self.live_timer.setInterval(250)
        self.draft_timer = QTimer(self)
        self.draft_timer.timeout.connect(self._save_draft)
        self.draft_timer.start(2000)
        QTimer.singleShot(0, self._show_startup_notices)

    @staticmethod
    def _read_json(path, fallback):
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return fallback

    @staticmethod
    def _write_json(path, value):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(value, ensure_ascii=False, indent=2), encoding="utf-8")

    def _button(self, title, callback, row):
        button = QPushButton(title)
        button.setAccessibleName(title)
        button.clicked.connect(callback)
        row.addWidget(button)
        return button

    def _box(self, title, parent):
        box = QGroupBox(title)
        layout = QVBoxLayout(box)
        parent.addWidget(box)
        return layout

    def _build_ui(self):
        root = QWidget()
        root.setObjectName("centralRoot")
        self.setCentralWidget(root)
        outer = QVBoxLayout(root)
        outer.setContentsMargins(18, 16, 18, 12)
        outer.setSpacing(12)
        toolbar = QHBoxLayout()
        title = QLabel("AnyWay")
        title.setObjectName("appTitle")
        toolbar.addWidget(title)
        subtitle = QLabel(tr("位置模拟工作台"))
        subtitle.setObjectName("appSubtitle")
        toolbar.addWidget(subtitle)
        toolbar.addStretch()
        tools = QToolButton()
        tools.setText(tr("测试工具"))
        tools.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        self.tools_menu = QMenu(tools)
        self.tools_menu.addAction(tr("围栏"), self.show_fences)
        self.tools_menu.addAction(tr("异常注入"), self.show_faults)
        self.tools_menu.addAction(tr("局域网分享"), self.show_share)
        self.role_action = self.tools_menu.addAction(tr("多设备协同"), self.show_roles)
        self.nudge_action = self.tools_menu.addAction(tr("键盘微调"), self.show_nudge)
        self.tools_menu.addAction(tr("悬浮窗"), self.show_monitor)
        tools.setMenu(self.tools_menu)
        toolbar.addWidget(tools)
        self._button(tr("设置"), lambda: self.show_settings(), toolbar)
        self.import_button = self._button(tr("导入 JSON / GPX"), self.import_config, toolbar)
        self.save_button = self._button(tr("保存配置 JSON"), self.save_config, toolbar)
        self._button(tr("导出坐标 GPX"), self.export_gpx, toolbar)
        outer.addLayout(toolbar)
        self.update_banner = QWidget()
        banner = QHBoxLayout(self.update_banner)
        banner.setContentsMargins(10, 2, 10, 2)
        self.update_banner.setObjectName("updateBanner")
        self.update_banner_text = QLabel()
        banner.addWidget(self.update_banner_text, 1)
        self._button(tr("查看更新"), self._show_update_details, banner)
        self._button(tr("稍后"), self.update_banner.hide, banner)
        self.update_banner.hide()
        outer.addWidget(self.update_banner)
        splitter = QSplitter(Qt.Horizontal)
        outer.addWidget(splitter, 1)
        left = QWidget()
        left_layout = QVBoxLayout(left)
        search_row = QHBoxLayout()
        self.search_input = QLineEdit()
        self.search_input.setPlaceholderText(tr("城市、地址、地标或 WGS-84 纬度, 经度"))
        self.search_input.setAccessibleName(tr("搜索地点"))
        self.search_input.setClearButtonEnabled(True)
        self.search_input.returnPressed.connect(self.search)
        self.search_input.textChanged.connect(self._reset_search)
        search_row.addWidget(self.search_input, 1)
        self._button(tr("历史"), self.show_history, search_row)
        self._button(tr("搜索"), self.search, search_row)
        left_layout.addLayout(search_row)
        self.results = QListWidget()
        self.results.setMaximumHeight(94)
        self.results.currentRowChanged.connect(self.select_place)
        left_layout.addWidget(self.results)
        result_row = QHBoxLayout()
        self.place_point_button = self._button(tr("设为单点"), self.place_as_point, result_row)
        self.place_route_button = self._button(tr("加入路线"), self.place_to_route, result_row)
        result_row.addStretch()
        left_layout.addLayout(result_row)
        self.map = QWebEngineView()
        self.map.setObjectName("mapCanvas")
        self.map.settings().setAttribute(QWebEngineSettings.WebAttribute.LocalContentCanAccessRemoteUrls, True)
        self.map.page().profile().setHttpUserAgent(USER_AGENT)
        self.bridge = MapBridge()
        self.bridge.clicked.connect(self.map_clicked)
        self.bridge.point_moved.connect(self.map_point_moved)
        channel = QWebChannel(self.map.page())
        channel.registerObject("bridge", self.bridge)
        self.map.page().setWebChannel(channel)
        self.map.loadFinished.connect(self._map_loaded)
        map_dir = Path(__file__).parent
        map_html = (map_dir / "map.html").read_text(encoding="utf-8")
        map_html = map_html.replace("__MAP_TEXT_0__", json.dumps(tr("地图选点功能未就绪，请重新打开程序。")))
        map_html = map_html.replace("__MAP_TEXT_1__", json.dumps(tr("地图组件加载失败，请重新安装程序。")))
        map_html = map_html.replace("__MAP_TEXT_2__", json.dumps(tr("未能加载部分或全部底图，请检查网络是否可访问 OpenStreetMap。")))
        map_html = map_html.replace("__MAP_TEXT_3__", json.dumps(tr("单点定位")))
        for placeholder, asset in (
            ("__LEAFLET_CSS__", map_dir / "vendor" / "leaflet" / "leaflet.css"),
            ("__QWEBCHANNEL_JS__", map_dir / "qwebchannel.js"),
            ("__LEAFLET_JS__", map_dir / "vendor" / "leaflet" / "leaflet.js"),
        ):
            map_html = map_html.replace(placeholder, asset.read_text(encoding="utf-8"))
        self.map.setHtml(map_html, QUrl.fromLocalFile(str(map_dir / "map.html")))
        left_layout.addWidget(self.map, 1)
        map_buttons = QHBoxLayout()
        self.undo_button = self._button(tr("撤销上一点"), self.undo_point, map_buttons)
        self.clear_route_button = self._button(tr("清空路线"), self.clear_route, map_buttons)
        self.fit_button = self._button(tr("适合窗口"), lambda: self.draw_map(True), map_buttons)
        left_layout.addLayout(map_buttons)
        splitter.addWidget(left)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        sidebar = QWidget()
        sidebar.setObjectName("sidebar")
        side = QVBoxLayout(sidebar)
        scroll.setWidget(sidebar)
        scroll.setMinimumWidth(430 if LANGUAGE == "en" else 376)
        scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
        splitter.addWidget(scroll)
        splitter.setSizes([830, 400])

        self._build_device_panel(side)

        single = self._box(tr("单点定位"), side)
        self.pick_point = QCheckBox(tr("在地图上选点"))
        single.addWidget(self.pick_point)
        form = QFormLayout()
        self.latitude, self.longitude = QLineEdit("39.9042"), QLineEdit("116.4074")
        form.addRow(tr("纬度"), self.latitude)
        form.addRow(tr("经度"), self.longitude)
        single.addLayout(form)
        row = QHBoxLayout()
        self.set_button = self._button(tr("设置定位"), self.set_point, row)
        self.clear_button = self._button(tr("清除定位"), self.clear_location, row)
        single.addLayout(row)

        route = self._box(tr("路径编辑"), side)
        self.name = QLineEdit(tr("我的路线"))
        self.route_editor = QComboBox()
        self.route_editor.addItem(tr("共用配置"))
        self.route_editor.currentIndexChanged.connect(self._switch_route_editor)
        route.addWidget(QLabel(tr("编辑路线")))
        route.addWidget(self.route_editor)
        self.restore_shared_button = self._button(tr("恢复使用共用配置"), self._restore_shared_route, route)
        self.restore_shared_button.hide()
        route.addWidget(self.name)
        self.editor_tabs = QTabWidget()
        map_tab = QWidget()
        map_tab_layout = QVBoxLayout(map_tab)
        route_hint = QLabel(tr("在左侧地图单击添加路径点，拖动已有点可调整位置；终点会自动连接起点。"))
        route_hint.setWordWrap(True)
        map_tab_layout.addWidget(route_hint)
        map_tab_layout.addStretch()
        self.editor_tabs.addTab(map_tab, tr("地图绘制"))
        text_tab = QWidget()
        text_layout = QVBoxLayout(text_tab)
        self.route_text = QTextEdit()
        self.route_text.setPlaceholderText(tr("每行：纬度,经度"))
        self.route_text.setMaximumHeight(115)
        self.route_text.textChanged.connect(self._text_changed)
        text_layout.addWidget(self.route_text)
        self.apply_button = self._button(tr("应用到地图"), self.apply_text, text_layout)
        self.editor_tabs.addTab(text_tab, tr("坐标文本"))
        route.addWidget(self.editor_tabs)

        track = self._box(tr("闭合环路生成器"), side)
        track_hint = QLabel(tr("选直边的两个端点，直边须短于目标周长的一半。"))
        track_hint.setWordWrap(True)
        track.addWidget(track_hint)
        self.perimeter = ClickToWheelDoubleSpinBox()
        self.perimeter.setRange(10, 100_000)
        self.perimeter.setValue(400)
        self.perimeter.setSuffix(" m")
        self.perimeter.setAccessibleName(tr("目标周长"))
        row = QFormLayout()
        row.addRow(tr("目标周长"), self.perimeter)
        track.addLayout(row)
        self.track_side = QComboBox()
        self.track_side.addItem(tr("右侧展开"), "right")
        self.track_side.addItem(tr("左侧展开"), "left")
        track.addWidget(self.track_side)
        self.track_button = self._button(tr("由两个端点生成环路"), self.make_track, track)

        params = self._box(tr("移动参数"), side)
        form = QFormLayout()
        self.speed = ClickToWheelDoubleSpinBox()
        self.speed.setRange(.01, 100)
        self.speed.setDecimals(3)
        self.speed.setValue(5)
        self.speed.valueChanged.connect(self._sync_pace)
        form.addRow(tr("速度 m/s"), self.speed)
        self.pace_min, self.pace_sec = ClickToWheelSpinBox(), ClickToWheelSpinBox()
        self.pace_min.setRange(0, 999)
        self.pace_sec.setRange(0, 59)
        self.pace_min.setValue(3)
        self.pace_sec.setValue(20)
        self.pace_min.valueChanged.connect(self._sync_speed)
        self.pace_sec.valueChanged.connect(self._sync_speed)
        form.addRow(tr("耗时 分/公里"), self.pace_min)
        form.addRow(tr("耗时 秒/公里"), self.pace_sec)
        self.jitter = ClickToWheelDoubleSpinBox()
        self.jitter.setRange(0, 100)
        self.jitter.setValue(15)
        form.addRow(tr("速度抖动 ±%"), self.jitter)
        self.passes = ClickToWheelSpinBox()
        self.passes.setRange(1, 1000)
        self.passes.setValue(2)
        form.addRow(tr("重复次数"), self.passes)
        self.variation = ClickToWheelDoubleSpinBox()
        self.variation.setRange(0, 20)
        self.variation.setValue(2)
        self.variation.valueChanged.connect(lambda: self.draw_map(False))
        form.addRow(tr("路线偏移上限 m"), self.variation)
        self.variation.setToolTip(tr("偏移设为 0 时使用 0.5 米上限，短路线按比例缩小。"))
        params.addLayout(form)
        self.dynamic = QCheckBox(tr("动态速度"))
        params.addWidget(self.dynamic)
        self.dynamic_mode = QComboBox()
        self.dynamic_mode.addItem(tr("自动配置"), "automatic")
        self.dynamic_mode.addItem(tr("自定义"), "custom")
        params.addWidget(self.dynamic_mode)
        self.preset = QComboBox()
        for name, key in ((tr("标准波动"), "standard"), (tr("低速波动"), "lower_speed"), (tr("长间隔波动"), "long_interval")):
            self.preset.addItem(name, key)
        params.addWidget(self.preset)
        custom = QFormLayout()
        self.interval = ClickToWheelDoubleSpinBox()
        self.interval.setRange(.1, 20)
        self.interval.setValue(.8)
        custom.addRow(tr("低速间隔 km"), self.interval)
        self.low_min, self.low_sec = ClickToWheelSpinBox(), ClickToWheelSpinBox()
        self.low_min.setRange(1, 60)
        self.low_min.setValue(10)
        self.low_sec.setRange(0, 59)
        custom.addRow(tr("低速段耗时 分/公里"), self.low_min)
        custom.addRow(tr("低速段耗时 秒/公里"), self.low_sec)
        self.recovery = ClickToWheelDoubleSpinBox()
        self.recovery.setRange(5, 300)
        self.recovery.setValue(25)
        custom.addRow(tr("低速持续秒数"), self.recovery)
        params.addLayout(custom)

        controls = self._box(tr("多设备协同"), side)
        role_row = QHBoxLayout()
        self.role_button = self._button(tr("角色") + " A / B", self.show_roles, role_row)
        role_row.addWidget(QLabel(tr("倍速")))
        self.factor = QComboBox()
        self.factor.setAccessibleName(tr("倍速"))
        for rate in RATES:
            self.factor.addItem(f"{rate:g}×", rate)
        self.factor.setCurrentIndex(2)
        self.factor.currentIndexChanged.connect(lambda: self.clock.change(sample_clock(), rate=self.factor.currentData()))
        role_row.addWidget(self.factor)
        controls.addLayout(role_row)
        self.summary = QLabel()
        self.summary.setTextFormat(Qt.PlainText)
        self.summary.setWordWrap(True)
        self.summary.hide()
        controls.addWidget(self.summary)
        control_row = QHBoxLayout()
        self.pause_button = self._button(tr("暂停"), self.toggle_pause, control_row)
        self.restore_button = self._button(tr("全部恢复"), self.restore_all, control_row)
        self.restore_button.setToolTip(tr("停止写入后恢复本窗口操作过的设备。"))
        controls.addLayout(control_row)
        run = QHBoxLayout()
        self.start_button = self._button(tr("开始模拟"), self.start_route, run)
        self.start_button.setObjectName("primaryButton")
        self.stop_button = self._button(tr("停止"), self.stop_route, run)
        self.stop_button.setObjectName("stopButton")
        self.stop_button.setEnabled(False)
        side.addLayout(run)
        side.addStretch()
        self.status = QLabel(tr("连接设备后点击刷新。"))
        self.status.setObjectName("statusLabel")
        self.status.setWordWrap(True)
        outer.addWidget(self.status)
        for widget in (self.speed, self.jitter, self.passes, self.variation, self.interval,
                       self.low_min, self.low_sec, self.recovery, self.pace_min, self.pace_sec):
            widget.valueChanged.connect(self._store_current_device_draft)
        for widget in (self.dynamic_mode, self.preset):
            widget.currentIndexChanged.connect(self._store_current_device_draft)
        self.editor_tabs.currentChanged.connect(self._store_current_device_draft)
        self.dynamic.toggled.connect(self._store_current_device_draft)
        for widget in (self.name, self.latitude, self.longitude):
            widget.textChanged.connect(self._store_current_device_draft)
        self.route_text.textChanged.connect(self._store_current_device_draft)
        notice = QLabel(tr("仅在获授权的设备上测试。结束后请清除模拟定位。"))
        notice.setObjectName("noticeLabel")
        notice.setWordWrap(True)
        outer.addWidget(notice)

    def _build_device_panel(self, side):
        devices = self._box(tr("目标设备"), side)
        self.device_combo = QComboBox()
        self.device_combo.setPlaceholderText(tr("没有可用设备"))
        self.device_combo.currentIndexChanged.connect(lambda _index: self._update_action_state())
        self.device_combo.currentTextChanged.connect(self.device_combo.setToolTip)
        target_row = QHBoxLayout()
        target_row.addWidget(self.device_combo, 1)
        self.rename_device_button = self._button(tr("设备命名"), self.rename_device, target_row)
        devices.addLayout(target_row)

        actions = QHBoxLayout()
        self.route_targets = QToolButton()
        self.route_targets.setText(tr("选择模拟设备"))
        self.route_targets.setMinimumWidth(132)
        self.route_targets.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        self.route_targets.setMenu(QMenu(self.route_targets))
        actions.addWidget(self.route_targets)
        actions.addStretch()
        self.refresh_button = self._button(tr("刷新设备"), self.refresh_devices, actions)
        devices.addLayout(actions)

        wireless = self._box(tr("iPhone 无线连接"), side)
        ip_row = QHBoxLayout()
        self.iphone_ip = QLineEdit(self.recent_ips[0]["address"] if self.recent_ips else "")
        self.iphone_ip.setPlaceholderText(tr("iPhone IPv4 地址"))
        ip_row.addWidget(self.iphone_ip, 1)
        self.ip_button = self._button(tr("通过 IP 连接"), self.connect_ios_ip, ip_row)
        self.ip_button.setObjectName("primaryButton")
        wireless.addLayout(ip_row)
        self.recent_label = QLabel(tr("最近使用"))
        wireless.addWidget(self.recent_label)
        self.recent_combo = QComboBox()
        self.recent_combo.setSizeAdjustPolicy(QComboBox.SizeAdjustPolicy.AdjustToMinimumContentsLengthWithIcon)
        wireless.addWidget(self.recent_combo)
        recent_row = QHBoxLayout()
        self.reconnect_button = self._button(tr("重新连接"), self.reconnect_recent_ip, recent_row)
        self.rename_recent_device_button = self._button(tr("设备命名"), self.rename_recent_device, recent_row)
        self.rename_ip_button = self._button(tr("网络命名"), self.rename_recent_ip, recent_row)
        wireless.addLayout(recent_row)
        self._show_recent_ips()

        setup = QWidget()
        setup_layout = QVBoxLayout(setup)
        setup_layout.setContentsMargins(8, 0, 0, 0)
        hint = QLabel(tr("用 USB 连接并选中 iPhone，再开启无线连接。"))
        hint.setWordWrap(True)
        setup_layout.addWidget(hint)
        setup_actions = QHBoxLayout()
        self.wireless_button = self._button(tr("开启无线连接"), self.prepare_ios_wireless, setup_actions)
        self._button(tr("检查 iOS 驱动"), self.check_ios_drivers, setup_actions)
        setup_layout.addLayout(setup_actions)
        self.driver_guide = QLabel()
        self.driver_guide.setTextFormat(Qt.RichText)
        self.driver_guide.setOpenExternalLinks(True)
        self.driver_guide.setWordWrap(True)
        self.driver_guide.hide()
        setup_layout.addWidget(self.driver_guide)
        self.repair_button = self._button(tr("一键补全 iOS 驱动"), self.repair_ios_drivers, setup_layout)
        self.repair_button.hide()

        disclosure = QToolButton()
        disclosure.setText(tr("首次无线配对"))
        disclosure.setCheckable(True)
        disclosure.setAutoRaise(True)
        disclosure.setArrowType(Qt.ArrowType.RightArrow)
        disclosure.setToolButtonStyle(Qt.ToolButtonStyle.ToolButtonTextBesideIcon)
        disclosure.toggled.connect(setup.setVisible)
        disclosure.toggled.connect(lambda open_: disclosure.setArrowType(
            Qt.ArrowType.DownArrow if open_ else Qt.ArrowType.RightArrow))
        wireless.addWidget(disclosure, alignment=Qt.AlignmentFlag.AlignLeft)
        wireless.addWidget(setup)
        setup.hide()

    def _apply_style(self):
        mode = self.settings.get("appearance", "system")
        dark = mode == "dark" or (mode == "system" and
                QApplication.styleHints().colorScheme() == Qt.ColorScheme.Dark)
        palette, sheet, canvas = workbench_theme(dark)
        self.setPalette(palette)
        self.setStyleSheet(sheet)
        self.map.page().setBackgroundColor(canvas)
        if self.map_ready:
            self._js("setTheme", dark)

    def _system_theme_changed(self, _scheme):
        if self.settings.get("appearance", "system") == "system":
            self._apply_style()

    def _show_research_notice(self):
        QMessageBox.warning(self, tr("使用须知"), RESEARCH_NOTICE, QMessageBox.Ok)
        self.settings["research_notice_acknowledged"] = True
        self._write_json(SETTINGS, self.settings)

    def _show_startup_notices(self):
        version = current_version()
        notes = load_release_notes(version)
        if notes and self.settings.get("last_shown_release_version") != version:
            content = (tr("重大更新\n") + "\n".join(f"• {item}" for item in notes.highlights)
                       + tr("\n\n问题修复\n") + "\n".join(f"• {item}" for item in notes.fixes))
            QMessageBox.information(self, tr("AnyWay {0} 更新内容", version), content, QMessageBox.Ok)
            self.settings["last_shown_release_version"] = version
            self._write_json(SETTINGS, self.settings)
        if not self.settings.get("research_notice_acknowledged", False):
            self._show_research_notice()
        if self.settings.get("auto_refresh", True):
            self.refresh_devices()
        QTimer.singleShot(300, self.check_for_updates)

    def _task(self, fn, done, busy_text, on_error=None):
        self.status.setText(busy_text)
        self._run_task(fn, done, on_error or self.status.setText)

    def _run_task(self, fn, done, failed):
        task = Task(fn)
        signals = task.signals
        # Keep queued callbacks alive after the thread pool deletes the runnable.
        signals.setParent(self)

        def complete(callback, value):
            try:
                callback(value)
            finally:
                signals.deleteLater()

        signals.result.connect(partial(complete, done), Qt.ConnectionType.QueuedConnection)
        signals.error.connect(partial(complete, failed), Qt.ConnectionType.QueuedConnection)
        self.pool.start(task)

    def _map_loaded(self, ok):
        self.map_ready = ok
        if ok:
            self._apply_style()
            self.draw_map(True)
            self.draw_observations()
        else:
            self.status.setText(tr("加载地图失败，请检查网络和 OpenStreetMap 访问情况。"))

    def _js(self, function, *args):
        if self.map_ready:
            self.map.page().runJavaScript(function + "(" + ",".join(json.dumps(a, ensure_ascii=False) for a in args) + ")")

    def draw_map(self, fit=False, preview=None):
        if preview is None:
            preview = self._previews.get(self._preview_target())
        if preview is None:
            preview = closed(self.points)
            if len(preview) >= 2:
                stepper = RouteStepper(preview, self.variation.value(), 42)
                count = min(4000, max(2, int(stepper.total / 4)))
                spacing = max(4, stepper.total / max(1, count - 1))
                path = [preview[0]]
                while not stepper.finished and len(path) < 4000:
                    path.append(stepper.advance(spacing))
                preview = path
        selected = self.selected_place["point"] if self.selected_place else None
        try:
            single = self._single_coordinate()
        except ValueError:
            single = None
        self._js("draw", [asdict(p) for p in self.points], [asdict(p) for p in preview],
                 asdict(single) if single else None, asdict(selected) if selected else None,
                 fit, not self.text_pending)

    def _single_coordinate(self):
        return Coordinate(float(self.latitude.text()), float(self.longitude.text()))

    def map_clicked(self, latitude, longitude):
        point = Coordinate(latitude, longitude)
        if self.pick_point.isChecked():
            self.latitude.setText(str(latitude))
            self.longitude.setText(str(longitude))
            self.status.setText(tr("已选择单点；点击“设置定位”应用到设备。"))
        elif self.text_pending:
            self.status.setText(tr("请先点击“应用到地图”，再继续添加点。"))
            return
        elif len(self.points) < 10_000:
            self.points.append(point)
            self._sync_text()
            self.status.setText(tr("已添加第 {0} 个路径点。", len(self.points)))
        self.draw_map(False)

    def map_point_moved(self, index, latitude, longitude):
        if self.text_pending or not 0 <= index < len(self.points):
            return
        try:
            self.points[index] = Coordinate(latitude, longitude)
        except ValueError as exc:
            self.status.setText(str(exc))
            self.draw_map(False)
            return
        self._sync_text()
        self.draw_map(False)
        self.status.setText(tr("已移动第 {0} 个路径点。", index + 1))

    def _text_changed(self):
        self.text_pending = True
        self._update_action_state()

    def _sync_text(self):
        self.route_text.blockSignals(True)
        self.route_text.setPlainText("\n".join(f"{p.latitude:.8f},{p.longitude:.8f}" for p in self.points))
        self.route_text.blockSignals(False)
        self.text_pending = False
        self._store_current_device_draft()
        self._update_action_state()

    def apply_text(self):
        try:
            self.points = parse_points(self.route_text.toPlainText())
            self.text_pending = False
            self._store_current_device_draft()
            self._update_action_state()
            self.draw_map(True)
            self.status.setText(tr("已应用 {0} 个路径点。", len(self.points)))
        except ValueError as exc:
            self.status.setText(str(exc))

    def undo_point(self):
        if self.points:
            self.points.pop()
            self._sync_text()
            self.draw_map(True)

    def clear_route(self):
        self.points = []
        self._sync_text()
        self.draw_map(False)

    def make_track(self):
        try:
            points = parse_points(self.route_text.toPlainText()) if self.text_pending else self.points
            if len(points) != 2:
                raise ValueError(tr("生成环路需要恰好两个端点。"))
            self.points = generate_track(points[0], points[1], self.track_side.currentData(), self.perimeter.value())
            self._sync_text()
            self.draw_map(True)
            self.status.setText(tr("已生成 {0} 米闭合环路。", f'{route_length(self.points):.1f}'))
        except ValueError as exc:
            self.status.setText(str(exc))

    def _sync_speed(self):
        try:
            speed = pace_to_speed(self.pace_min.value(), self.pace_sec.value())
            self.speed.blockSignals(True)
            self.speed.setValue(speed)
            self.speed.blockSignals(False)
        except ValueError:
            pass

    def _sync_pace(self):
        minutes, seconds = speed_to_pace(self.speed.value())
        for widget, value in ((self.pace_min, minutes), (self.pace_sec, seconds)):
            widget.blockSignals(True)
            widget.setValue(value)
            widget.blockSignals(False)

    def _configuration(self):
        points = parse_points(self.route_text.toPlainText()) if self.text_pending else self.points[:]
        plan = DynamicPlan(self.dynamic_mode.currentData(), self.preset.currentData(),
                           self.interval.value(), self.low_min.value() * 60 + self.low_sec.value(),
                           self.recovery.value())
        config = Configuration(self.name.text(), self._single_coordinate(), points,
                               self.speed.value(), self.jitter.value(), self.passes.value(),
                               self.variation.value(), self.dynamic.isChecked(), plan)
        config.validate()
        return config

    def save_config(self):
        try:
            config = self._configuration()
            path, _ = QFileDialog.getSaveFileName(self, tr("保存配置"), config.name + ".json", "JSON (*.json)")
            if path:
                Path(path).write_text(config.to_json(), encoding="utf-8")
                self.status.setText(tr("配置已保存：") + path)
        except (ValueError, OSError) as exc:
            self.status.setText(str(exc))

    def export_gpx(self):
        try:
            points = parse_points(self.route_text.toPlainText()) if self.text_pending else self.points
            data = gpx.encode([points or [self._single_coordinate()]])
            path, _ = QFileDialog.getSaveFileName(self, tr("导出坐标 GPX"), self.name.text() + ".gpx", "GPX (*.gpx)")
            if path:
                Path(path).write_bytes(data)
                self.status.setText(tr("已导出 GPX 坐标。"))
        except (ValueError, OSError) as exc:
            self.status.setText(str(exc))

    def _import_gpx(self, document):
        segments = document.segments
        index = 0
        if len(segments) > 1:
            choices = [tr("第 {0} 段 · {1} 个点", i, len(s)) for i, s in enumerate(segments, 1)]
            chosen, ok = QInputDialog.getItem(self, tr("选择分段"), tr("只导入所选分段，不连接其他分段。"), choices, 0, False)
            if not ok:
                return
            index = choices.index(chosen)
        points = segments[index]
        detail = [tr("{0} 个点 · WGS-84", len(points))]
        if points[0] != points[-1]:
            detail.append(tr("这是开放轨迹。播放时将从终点直线返回起点。导出 GPX 时仍保留原点序。"))
        elif len(points) == 1:
            detail.append(tr("此分段将作为单点导入。"))
        if document.has_metadata:
            detail.append(tr("仅导入坐标。时间、海拔和其他元数据不会保存或控制速度。"))
        detail.append(tr("是否确认并替换当前编辑的坐标？"))
        if QMessageBox.question(self, tr("导入 GPX"), "\n".join(detail),
                                QMessageBox.Yes | QMessageBox.No, QMessageBox.No) != QMessageBox.Yes:
            return
        selected = document.selected(index, allow_return=True)
        self.latitude.setText(str(selected[0].latitude))
        self.longitude.setText(str(selected[0].longitude))
        self.points = selected if len(selected) > 1 else []
        self.editor_tabs.setCurrentIndex(0)
        self._sync_text()
        self.draw_map(True)
        self.status.setText(tr("已导入 GPX，共 {0} 个点。", len(selected)))

    def import_config(self):
        path, _ = QFileDialog.getOpenFileName(self, tr("导入配置"), "", "JSON / GPX (*.json *.gpx)")
        if not path:
            return
        try:
            data = gpx.read_file(Path(path))
            if Path(path).suffix.lower() == ".gpx":
                self._import_gpx(gpx.decode(data))
                return
            config = Configuration.from_json(data.decode("utf-8"))
            self._apply_config(config)
            self.status.setText(tr("配置已导入：") + path)
        except (ValueError, OSError, KeyError, TypeError) as exc:
            self.status.setText(tr("导入失败：") + str(exc))

    def _apply_config(self, c):
        self.name.setText(c.name)
        self.latitude.setText(str(c.point.latitude))
        self.longitude.setText(str(c.point.longitude))
        self.points = c.route[:]
        self._sync_text()
        self.speed.setValue(c.speedMetersPerSecond)
        self.jitter.setValue(c.jitterPercent)
        self.passes.setValue(c.passes)
        self.variation.setValue(c.pathVariationMeters)
        self.dynamic.setChecked(c.dynamicSpeed)
        self.dynamic_mode.setCurrentIndex(self.dynamic_mode.findData(c.dynamicSpeedPlan.mode))
        self.preset.setCurrentIndex(self.preset.findData(c.dynamicSpeedPlan.preset))
        self.interval.setValue(c.dynamicSpeedPlan.intervalKilometers)
        minutes, seconds = divmod(c.dynamicSpeedPlan.lowPaceSeconds, 60)
        self.low_min.setValue(minutes)
        self.low_sec.setValue(seconds)
        self.recovery.setValue(c.dynamicSpeedPlan.recoverySeconds)
        self.draw_map(True)

    def refresh_devices(self):
        if self.runners or self._device_busy or self._refreshing:
            return
        self._refreshing = True
        self._refresh_ip_choices.clear()
        self._update_action_state()
        scan_status = tr("正在刷新已发现的设备…")
        self.status.setText(scan_status)
        results, errors = {}, {}

        def discover_harmony():
            if configure_hdc():
                return connected_harmony_devices(), False
            return [], harmony_usb_connected()

        def apply_results(complete):
            nonlocal scan_status
            try:
                iphones, required, transports = results.get("ios") or ([], [], {})
                androids = results.get("android") or []
                harmony, harmony_attached = results.get("harmony") or ([], False)
                found = [(platform, udid) for platform, identifiers in
                         (("ios", iphones), ("android", androids), ("harmony", harmony))
                         for udid in identifiers]
                direct = {udid: address for udid, address in self.direct_iphone_addresses.items()
                          if not complete or transports.get(udid) != "USB"
                          or udid in self._refresh_ip_choices}
                for udid in direct:
                    if ("ios", udid) not in found:
                        found.append(("ios", udid))
                show_status = self.status.text() == scan_status
                self._set_devices((found, list(errors.values()), harmony_attached, required,
                                   transports, direct), complete=complete, show_status=show_status)
                if show_status:
                    scan_status = self.status.text()
            except Exception as exc:
                self.status.setText(tr("刷新设备列表失败：{0}", exc))
            finally:
                self._update_action_state()

        def finished(kind, result=None, *, error=None):
            results[kind] = result
            if error:
                errors[kind] = error
            complete = len(results) == len(probes)
            if self.runners or self._device_busy:
                if complete:
                    self._pending_device_refresh = partial(apply_results, True)
                return
            self._refreshing = not complete
            apply_results(complete)

        def failed(kind, message):
            finished(kind, error=message)

        probes = (("ios", connected_devices_with_status), ("android", connected_android_devices),
                  ("harmony", discover_harmony))
        for kind, discover in probes:
            self._run_task(discover, partial(finished, kind), partial(failed, kind))

    def _finish_pending_device_refresh(self):
        if self.runners or self._device_busy or self._pending_device_refresh is None:
            return
        apply_results, self._pending_device_refresh = self._pending_device_refresh, None
        self._refreshing = False
        apply_results()

    def _set_devices(self, result, *, complete=True, show_status=True):
        devices, errors, harmony_attached, developer_mode_required, iphone_transports, direct_addresses = result
        usb_iphones = {udid for udid, transport in iphone_transports.items() if transport == "USB"}
        previous = self.device_combo.currentData()
        if complete:
            self._usb_iphones = usb_iphones
            self.direct_iphone_addresses.clear()
            self.direct_iphone_addresses.update(direct_addresses)
            self.device_combo.clear()
        else:
            self._usb_iphones.update(usb_iphones)
        for kind, identifier in devices:
            transport = direct_addresses.get(identifier) or iphone_transports.get(identifier)
            label = (tr("iOS 设备 · ") + identifier[-8:] +
                     (" · " + transport if transport else "") +
                     (tr(" · 请开启开发者模式") if identifier in developer_mode_required else "") if kind == "ios"
                     else tr("HarmonyOS 设备 · ") + identifier if kind == "harmony"
                     else tr("Android 设备 · ") + identifier)
            target = (kind, identifier)
            index = self._show_device(target, label)
            if target == previous:
                self.device_combo.setCurrentIndex(index)
        if self.device_combo.currentIndex() < 0 and self.device_combo.count():
            self.device_combo.setCurrentIndex(0)
        self._sync_route_devices()
        self._update_action_state()
        if not show_status:
            return
        if not complete:
            self.status.setText(tr("已找到 {0} 台设备，正在继续搜索…", self.device_combo.count())
                                if self.device_combo.count() else tr("正在刷新已发现的设备…"))
            return
        self.status.setText((tr("找到 {0} 台设备。", len(devices)) if devices else tr("未找到设备。"))
                            + (" " + "；".join(errors) if errors and not devices else ""))
        if developer_mode_required:
            self.status.setText(tr("已尝试显示 iPhone 开发者模式开关。请在手机的设置 → 隐私与安全性 → 开发者模式中开启，并按提示重启确认。"))
            guided = set(self.settings.get("developer_mode_guide_shown_udids", []))
            first = next((udid for udid in developer_mode_required if udid not in guided), None)
            if first:
                guided.add(first)
                self.settings["developer_mode_guide_shown_udids"] = sorted(guided)
                self._write_json(SETTINGS, self.settings)
        if harmony_attached:
            self.status.setText(tr("已连接华为 USB 设备，但未找到 hdc。请安装华为官方 Command Line Tools 后重新刷新设备。"))

    def check_ios_drivers(self):
        self._task(probe_ios_drivers, self._show_driver_diagnosis, tr("正在检查 iOS 驱动…"))

    def _show_device(self, target, default_label):
        index = next((i for i in range(self.device_combo.count())
                      if self.device_combo.itemData(i) == target), -1)
        if index < 0:
            index = self.device_combo.count()
            self.device_combo.addItem(default_label, target)
        alias = self.device_aliases.get(":".join(target))
        self.device_combo.setItemText(index, f"{alias} · {default_label}" if alias else default_label)
        self.device_combo.setItemData(index, default_label, Qt.ItemDataRole.ToolTipRole)
        return index

    def rename_device(self):
        target = self.device_combo.currentData()
        if target:
            self._edit_device_name(target)

    def rename_recent_device(self):
        index = self.recent_combo.currentIndex()
        if index >= 0:
            self._edit_device_name(("ios", self.recent_ips[index]["udid"]))

    def _edit_device_name(self, target):
        key = ":".join(target)
        name, ok = QInputDialog.getText(self, tr("设备名称"), tr("设备名称（留空恢复默认显示）"),
                                        text=self.device_aliases.get(key, ""))
        if ok:
            if name.strip():
                self.device_aliases[key] = name.strip()
            else:
                self.device_aliases.pop(key, None)
            self._write_json(SETTINGS, self.settings)
            for index in range(self.device_combo.count()):
                if self.device_combo.itemData(index) == target:
                    self._show_device(target, self.device_combo.itemData(index, Qt.ItemDataRole.ToolTipRole))
                    break
            self._show_recent_ips(self.recent_combo.currentIndex())
            self._sync_route_devices()

    def _show_recent_ips(self, index=0):
        self.recent_combo.clear()
        for row in self.recent_ips:
            phone = self.device_aliases.get("ios:" + row["udid"], "iPhone · " + row["udid"][-8:])
            network = tr("网络：{0} · ", row['name']) if row["name"] else ""
            label = f'{phone} · {network}{row["address"]}'
            self.recent_combo.addItem(label)
            self.recent_combo.setItemData(self.recent_combo.count() - 1, label, Qt.ItemDataRole.ToolTipRole)
        self.recent_combo.setCurrentIndex(index)
        for widget in (self.recent_label, self.recent_combo, self.reconnect_button,
                       self.rename_recent_device_button, self.rename_ip_button):
            widget.setVisible(bool(self.recent_ips))

    def rename_recent_ip(self):
        index = self.recent_combo.currentIndex()
        if index < 0:
            return
        entry = self.recent_ips[index]
        name, ok = QInputDialog.getText(self, tr("网络名称"), tr("网络名称（留空恢复默认显示）"), text=entry["name"])
        if ok:
            entry["name"] = name.strip()
            self.settings["recent_ip_connections"] = self.recent_ips
            self._write_json(SETTINGS, self.settings)
            self._show_recent_ips(index)

    def reconnect_recent_ip(self):
        index = self.recent_combo.currentIndex()
        if index >= 0:
            entry = self.recent_ips[index]
            self.iphone_ip.setText(entry["address"])
            self._connect_ios_address(entry["address"], entry["udid"])

    def connect_ios_ip(self):
        self._connect_ios_address(self.iphone_ip.text().strip(), None)

    def _connect_ios_address(self, address, expected):
        if not address:
            self.status.setText(tr("请输入 iPhone 的 Wi-Fi IPv4 地址。"))
            return

        def connected(udid):
            self.recent_ips = remember_ip(self.recent_ips, address, udid)
            self.settings["recent_ip_connections"] = self.recent_ips
            self._show_recent_ips()
            self._write_json(SETTINGS, self.settings)
            self.direct_iphone_addresses[udid] = address
            if self._refreshing:
                self._refresh_ip_choices.add(udid)
            target = ("ios", udid)
            label = f"iPhone · {udid[-8:]} · {address}"
            index = self._show_device(target, label)
            self.device_combo.setCurrentIndex(index)
            self._sync_route_devices()
            self.status.setText(tr("已连接 {0}，定位服务可用。", address))

        def show_hotspot(message):
            answer = QMessageBox.question(
                self, tr("未能通过 IP 连接 iPhone"),
                message + tr("\n\n要打开 Windows 移动热点设置吗？开启热点后，让 iPhone 加入该网络，再点击“刷新”。"),
                QMessageBox.Yes | QMessageBox.No, QMessageBox.No)
            if answer == QMessageBox.Yes:
                QDesktopServices.openUrl(QUrl("ms-settings:network-mobilehotspot"))

        self._device_task(lambda: check_ip(address, expected), connected, tr("正在验证 iPhone 配对和定位服务…"), show_hotspot)

    def prepare_ios_wireless(self):
        device = self.device_combo.currentData()
        if not device or device[0] != "ios" or device[1] not in self._usb_iphones:
            QMessageBox.information(self, tr("开启 iPhone 无线连接"), tr("请先用 USB 连接并选中 iPhone。"))
            return
        self._device_task(lambda: prepare_wireless(device[1]), self._wireless_prepared,
                          tr("正在为 iPhone 开启无线连接…"))

    def _wireless_prepared(self, _result):
        self.status.setText(tr("无线连接已准备好。拔掉数据线后，保持同一网络并点击刷新。"))
        if self.settings.get("hide_wireless_guide", False):
            return
        dialog = QMessageBox(self)
        dialog.setWindowTitle(tr("iPhone 无线连接已准备好"))
        dialog.setIcon(QMessageBox.Information)
        dialog.setText(tr("拔掉 USB 数据线后，选择以下任一种连接方式：\n\n方案 1：让电脑和 iPhone 连接同一个私人局域网。\n方案 2：在 iPhone 开启个人热点，让电脑连接该热点。\n\n连接后点击“刷新”。局域网搜不到设备时，可在“目标设备”中输入 iPhone 的 Wi-Fi IPv4 地址直连。"))
        skip = QCheckBox(tr("勾选后不再显示此内容"))
        dialog.setCheckBox(skip)
        dialog.setStandardButtons(QMessageBox.Ok)
        dialog.exec()
        if skip.isChecked():
            self.settings["hide_wireless_guide"] = True
            self._write_json(SETTINGS, self.settings)

    def _show_driver_diagnosis(self, report: DriverReport):
        self.driver_guide.setText(report.guide_html())
        self.driver_guide.show()
        self.repair_button.setVisible(report.needs_repair)
        self.status.setText(report.summary())

    def repair_ios_drivers(self):
        def finished(message):
            self.repair_button.setEnabled(True)
            self.status.setText(message)
        def failed(message):
            self.repair_button.setEnabled(True)
            self.status.setText(message)
        self.repair_button.setEnabled(False)
        self._device_task(install_apple_devices, finished,
                          tr("正在通过微软商店安装 Apple Devices…"), failed)

    def _target(self):
        target = self.device_combo.currentData()
        if not target:
            raise ValueError(tr("请先连接并选择设备。"))
        return self._backend(target), target[1]

    def _backend(self, target):
        kind, identifier = target
        if kind == "ios":
            if identifier not in self.ios_sessions:
                session = PhoneSession()
                session.direct_addresses = self.direct_iphone_addresses
                self.ios_sessions[identifier] = session
            return self.ios_sessions[identifier]
        return self.android_bridge if kind == "android" else self.harmony_bridge

    def available_targets(self):
        return {self.device_combo.itemData(i) for i in range(self.device_combo.count())}

    def show_nudge(self):
        target = self.device_combo.currentData()
        if self.runners or self._device_busy or target is None:
            self.status.setText(tr("请停止回放并选择一台设备。"))
            return
        try:
            point = self._single_coordinate()
        except ValueError as exc:
            self.status.setText(str(exc))
            return
        if self.nudge_panel is None:
            self.nudge_panel = NudgePanel(self)
        self.nudge_panel.prepare(target, point)
        self.nudge_panel.exec()

    def show_monitor(self):
        if self.monitor is None:
            self.monitor = FloatingMonitor(self)
        self.monitor.show()
        self.monitor.raise_()

    @Slot(object, float)
    def update_progress(self, target, value):
        self.progress[target] = value

    def show_roles(self):
        if not self.runners and not self._device_busy:
            dialog = RolePanel(self)
            dialog.exec()
            dialog.deleteLater()

    def update_summary(self):
        lines = []
        if self.pair:
            for letter, role in zip("AB", (self.pair.a, self.pair.b)):
                line = f"{letter} · {self._alias(role.target)} · " + tr("静止点" if role.hold else "移动路线")
                position = self.journal.positions.get(role.target)
                if position:
                    line += f"  {position[1].latitude:.6f}, {position[1].longitude:.6f}"
                lines.append(line)
            a = self.journal.positions.get(self.pair.a.target)
            b = self.journal.positions.get(self.pair.b.target)
            if a and b:
                lines.append(tr("A / B 距离 {0} 米", f"{a[1].distance(b[1]):.1f}"))
        if self.starts.skew is not None:
            lines.append(tr("首次写入相差 {0} 毫秒", f"{self.starts.skew:.0f}"))
        if self.runners and self.clock.paused:
            lines.append(tr("已暂停，保留最后写入的位置。"))
        self.summary.setText("\n".join(lines))
        self.summary.setVisible(bool(lines))

    def toggle_pause(self):
        if not self.runners or self._stopping:
            return
        now = sample_clock()
        self.clock.change(now, paused=not self.clock.paused)
        self.journal.pause(self.clock.paused, now)
        self.status.setText(tr("已暂停，保留最后写入的位置。") if self.clock.paused else tr("已继续回放。"))
        self._update_action_state()
        self.update_summary()

    def restore_all(self):
        if self._device_busy:
            return
        if self.runners:
            self.restore_pending = True
            self.stop_route()
            return
        self.restore_pending = False
        targets = [(target, self._backend(target)) for target in sorted(self.owned)]
        if not targets:
            return
        def clear():
            done, errors = [], []
            for target, bridge in targets:
                try:
                    bridge.clear(target[1])
                    done.append(target)
                except Exception as exc:
                    errors.append((target, str(exc)))
            return done, errors
        def completed(result):
            done, errors = result
            for target in done:
                self.journal.clear(target)
                self.progress.pop(target, None)
                self.owned.discard(target)
            self.starts = Starts()
            self.draw_observations()
            self.update_summary()
            self._update_action_state()
            self.status.setText(tr("；").join(self._alias(t) + " · " + error for t, error in errors)
                                if errors else tr("已请求恢复全部定位。"))
        self._device_task(clear, completed, tr("正在恢复全部定位…"))

    def show_share(self):
        try:
            panel = SharePanel(self, self._configuration().to_json().encode("utf-8"))
        except ValueError as exc:
            self.status.setText(str(exc))
            return
        try:
            panel.exec()
        finally:
            panel.cancel()
            panel.deleteLater()

    def show_faults(self):
        panel = FaultPanel(self)
        panel.exec()
        panel.deleteLater()

    @Slot(object, object)
    def _record_trace(self, target, record):
        self.write_log.record(self.journal.sessions[target], record)

    def show_fences(self):
        if self.fence_panel is None:
            self.fence_panel = FencePanel(self)
        self.fence_panel.refresh()
        self.fence_panel.show()
        self.fence_panel.raise_()

    def draw_observations(self):
        self._js("showObservations", [asdict(fence) for fence in self.journal.fences.values()],
                 [{"alias": alias, **asdict(point)} for alias, point in self.journal.positions.values()])

    def _alias(self, target):
        return self.device_aliases.get(":".join(target)) or f"{target[0]} · {target[1][-8:]}"

    @Slot(object, object, float, object)
    def _record_sent(self, target, point, now, wall):
        before = len(self.journal.events) + self.journal.dropped
        self.journal.sent(target, point, now, wall)
        if target in self.runners:
            self.starts.record(target, now)
        self.owned.add(target)
        self.update_summary()
        if self.fence_panel and before != len(self.journal.events) + self.journal.dropped:
            self.fence_panel.refresh()
        self.draw_observations()

    def _point_sent(self, target, point, timestamp):
        self.progress.pop(target, None)
        session = self.journal.sessions.get(target)
        if session is None or session.mode != "manual":
            self.journal.begin(target, self._alias(target), "manual")
        self._record_sent(target, point, *timestamp)
        self.status.setText(tr("已设置定位：{0},{1}", f"{point.latitude:.8f}", f"{point.longitude:.8f}"))

    def _point_cleared(self, target):
        self.progress.pop(target, None)
        self.owned.discard(target)
        self.journal.clear(target)
        self.update_summary()
        self._update_action_state()
        self.draw_observations()
        self.status.setText(tr("已清除模拟定位。"))

    def send_coordinate(self, target, point, done, failure=None):
        backend = self._backend(target)
        def send():
            backend.set(target[1], point)
            return sample_clock(), datetime.now(timezone.utc)
        self.owned.add(target)
        self._device_task(send, done, tr("正在设置定位…"), failure)

    def set_point(self):
        if self.runners or self._device_busy:
            return
        try:
            self._target()
            point = self._single_coordinate()
            target = self.device_combo.currentData()
            self.send_coordinate(target, point, lambda result: self._point_sent(target, point, result))
        except ValueError as exc:
            self.status.setText(str(exc))

    def clear_location(self):
        if self.runners or self._device_busy:
            return
        try:
            backend, identifier = self._target()
            target = self.device_combo.currentData()
            self._device_task(lambda: backend.clear(identifier),
                              lambda _: self._point_cleared(target), tr("正在清除定位…"))
        except ValueError as exc:
            self.status.setText(str(exc))

    def _sync_route_devices(self):
        menu = self.route_targets.menu()
        checked = {action.data() for action in menu.actions() if action.isChecked()}
        menu.clear()
        self.route_editor.blockSignals(True)
        self.route_editor.clear()
        self.route_editor.addItem(tr("共用配置"))
        for index in range(self.device_combo.count()):
            target = self.device_combo.itemData(index)
            label = self.device_combo.itemText(index)
            action = menu.addAction(label)
            action.setData(target)
            action.setCheckable(True)
            action.setChecked(target in checked)
            self.route_editor.addItem(label, target)
            if target == self._route_scope:
                self.route_editor.setCurrentIndex(self.route_editor.count() - 1)
        if self._route_scope and not self.route_editor.currentData():
            self.route_editor.addItem(tr("已断开的设备"), self._route_scope)
            self.route_editor.setCurrentIndex(self.route_editor.count() - 1)
        self.route_editor.blockSignals(False)
        self.route_editor.setToolTip(self.route_editor.currentText())

    def _switch_route_editor(self, _index):
        scope = self.route_editor.currentData()
        if scope == self._route_scope:
            return
        self._update_live_route()
        current = self._draft_data()
        if self._route_scope is None:
            self._shared_draft = current
        elif current != self._editor_baseline:
            self._device_drafts[self._route_scope] = current
        self._route_scope = scope
        draft = self._device_drafts.get(scope, self._shared_draft)
        self._loading_draft = True
        try:
            self._load_editor_draft(draft)
        finally:
            self._loading_draft = False
        self._editor_baseline = self._draft_data()
        self._last_live_draft = self._editor_baseline
        self._show_shared_button()
        self.draw_map(True)

    def _store_current_device_draft(self):
        if self._route_scope is not None and not self._loading_draft:
            self._store_device_draft(self._draft_data())

    def _store_device_draft(self, draft):
        if self._route_scope is not None and draft != self._editor_baseline:
            self._device_drafts[self._route_scope] = draft
            self._show_shared_button()

    def _show_shared_button(self):
        self.restore_shared_button.setVisible(self._route_scope in self._device_drafts)

    def _restore_shared_route(self):
        scope = self._route_scope
        self.route_editor.setCurrentIndex(0)
        self._device_drafts.pop(scope, None)
        if scope in self.runners:
            try:
                self.runners[scope].update(self._run_configuration(self._draft_data()))
            except ValueError:
                pass

    def _run_configuration(self, draft):
        points = [Coordinate(**point) for point in draft["points"]]
        if len(points) < 2 or route_length(points) < .001:
            raise ValueError(tr("每台设备的路线至少需要两个不同的路径点。"))
        plan = DynamicPlan(draft["dynamicMode"], preset_from_wire(draft["dynamicPreset"]), draft["interval"],
                           draft["lowMinutes"] * 60 + draft["lowSeconds"], draft["recovery"])
        config = Configuration(tr("路线"), points[0], points, draft["speed"], draft["jitter"], draft["passes"],
                               draft["pathVariation"], draft["dynamicSpeed"], plan)
        config.validate()
        return config

    def _update_live_route(self):
        draft = self._draft_data()
        if draft == self._last_live_draft:
            return
        self._last_live_draft = draft
        self._store_device_draft(draft)
        if not self.runners:
            return
        try:
            config = self._run_configuration(draft)
        except ValueError:
            return
        for target, runner in self.runners.items():
            if target == self._route_scope or (self._route_scope is None and target not in self._device_drafts):
                runner.update(config)

    def start_route(self):
        if self.runners or self._device_busy:
            return
        try:
            targets = [action.data() for action in self.route_targets.menu().actions() if action.isChecked()]
            roles = self.pair.resolve(self.available_targets()) if self.pair else {}
            if roles:
                targets = list(roles)
            if not targets:
                self._target()
                targets = [self.device_combo.currentData()]
            current = self._draft_data()
            shared = current if self._route_scope is None else self._shared_draft
            configurations = {}
            for target in targets:
                draft = current if target == self._route_scope else self._device_drafts.get(target, shared)
                if roles.get(target, ("", False))[1]:
                    try:
                        configurations[target] = Coordinate(float(draft["latitude"]), float(draft["longitude"]))
                    except ValueError as exc:
                        raise ValueError(tr("单点坐标无效。")) from exc
                    continue
                if draft["textPending"]:
                    raise ValueError(tr("请先在对应路线中点击“应用到地图”，再开始模拟。"))
                configurations[target] = self._run_configuration(draft)
            self._run_errors = []
            self._stopping = False
            for target, config in configurations.items():
                if not isinstance(config, Coordinate):
                    self.fault_plan.check_backend(target[0])
            self.clock = PlaybackClock(rate=self.factor.currentData())
            self.starts = Starts(targets)
            self.pool.setMaxThreadCount(max(self.pool.maxThreadCount(), len(targets) + 4))
            self.restore_pending = False
            seed = self.fault_plan.seed if self.fault_plan.mode != "off" else random.getrandbits(64)
            for index, (target, config) in enumerate(configurations.items()):
                runner = RouteRunner(self._backend(target), target, config,
                                     (seed + index * STEP) & MASK, index, len(targets), self.fault_plan, self.clock)
                prefix = roles[target][0] + " · " if roles else ""
                self.journal.begin(target, prefix + self._alias(target), "hold" if runner.hold else "route")
                self.owned.add(target)
                runner.signals.sent.connect(self._record_sent)
                if runner.hold:
                    self.progress.pop(target, None)
                else:
                    self.progress[target] = 0
                runner.signals.progress.connect(self.update_progress)
                runner.signals.trace.connect(self._record_trace)
                runner.signals.status.connect(self.status.setText)
                runner.signals.preview.connect(self._route_preview)
                runner.signals.finished.connect(self._route_finished)
                self.runners[target] = runner
            self._update_action_state()
            self.live_timer.start()
            self.update_summary()
            for runner in self.runners.values():
                self.pool.start(runner)
        except ValueError as exc:
            self.status.setText(str(exc))

    def _preview_target(self):
        if self._route_scope is not None:
            return self._route_scope
        return next((target for target in self.runners if target not in self._device_drafts), None)

    def _route_preview(self, target, preview):
        self._previews[target] = preview
        if target == (self._preview_target()):
            self._js("updatePreview", [asdict(point) for point in preview])

    def _route_finished(self, target, error):
        self.runners.pop(target, None)
        self._previews.pop(target, None)
        if error:
            self._run_errors.append(error)
        if self.runners:
            self._update_action_state()
            if self._route_scope is None or target == self._route_scope:
                self.draw_map(False)
            return
        self.live_timer.stop()
        self._previews.clear()
        if self._run_errors:
            self.status.setText(tr("；").join(self._run_errors))
        else:
            self.status.setText(tr("路径模拟已停止。") if self._stopping else tr("路径模拟完成。"))
        self._update_action_state()
        self.draw_map(False)
        self.update_summary()
        if self.restore_pending:
            self.restore_all()
        self._finish_pending_device_refresh()

    def _update_action_state(self):
        idle = not self.runners and not self._device_busy
        has_device = self.device_combo.currentData() is not None
        has_place = self.selected_place is not None
        self.device_combo.setEnabled(idle)
        self.route_targets.setEnabled(idle and has_device and not self.pair)
        self.role_action.setEnabled(idle)
        self.nudge_action.setEnabled(idle and has_device)
        self.role_button.setEnabled(idle)
        self.pause_button.setEnabled(bool(self.runners) and not self._stopping)
        self.pause_button.setText(tr("继续") if self.runners and self.clock.paused else tr("暂停"))
        self.pause_button.setAccessibleName(self.pause_button.text())
        self.restore_button.setEnabled(bool(self.owned) and not self._device_busy and not self.restore_pending)
        self.set_button.setEnabled(idle and has_device)
        self.clear_button.setEnabled(idle and has_device)
        self.start_button.setEnabled(idle and has_device)
        self.stop_button.setEnabled(bool(self.runners) and not self._stopping)
        self.rename_device_button.setEnabled(idle and has_device)
        self.recent_combo.setEnabled(idle)
        self.reconnect_button.setEnabled(idle)
        self.rename_recent_device_button.setEnabled(idle)
        self.rename_ip_button.setEnabled(idle)
        self.ip_button.setEnabled(idle)
        self.iphone_ip.setEnabled(idle)
        self.refresh_button.setEnabled(idle and not self._refreshing)
        target = self.device_combo.currentData()
        self.wireless_button.setEnabled(idle and bool(target and target[0] == "ios"
                                                      and target[1] in self._usb_iphones))
        self.place_point_button.setEnabled(has_place)
        self.place_route_button.setEnabled(has_place and not self.text_pending and len(self.points) < 10_000)
        self.undo_button.setEnabled(not self.text_pending and bool(self.points))
        self.clear_route_button.setEnabled(not self.text_pending and bool(self.points))
        self.fit_button.setEnabled(bool(self.points))
        self.apply_button.setEnabled(self.text_pending)

    def _device_task(self, fn, done, busy_text, on_error=None):
        self._device_busy = True
        self._update_action_state()

        def finished(result):
            self._device_busy = False
            self._update_action_state()
            try:
                done(result)
            finally:
                self._finish_pending_device_refresh()

        def failed(message):
            self._device_busy = False
            self._update_action_state()
            self.status.setText(message)
            self._finish_pending_device_refresh()
            if on_error:
                on_error(message)

        self.status.setText(busy_text)
        self._run_task(fn, finished, failed)

    def stop_route(self):
        if self.runners:
            self._stopping = True
            for runner in self.runners.values():
                runner.stop_event.set()
            self._update_action_state()
            self.status.setText(tr("正在停止…"))

    def _reset_search(self):
        self.search_requests.begin()
        self.places = []
        self.results.clear()
        self.selected_place = None
        self._update_action_state()

    def search(self):
        query = self.search_input.text().strip()
        self._reset_search()
        if not query:
            self.status.setText(tr("请输入地点或 WGS-84 纬度, 经度。"))
            return
        try:
            point = coordinate_query(query)
        except ValueError as error:
            self.status.setText(str(error))
            return
        if not point and ENDPOINT == DEMO and not self.settings.get("photon_demo"):
            if QMessageBox.question(self, tr("在线地点搜索"),
                    tr("地名将发送到 Photon 演示服务，仅适合偶尔查询。频繁使用请配置 ANYWAY_PHOTON_URL。坐标始终离线解析。继续吗？"),
                    QMessageBox.Yes | QMessageBox.No, QMessageBox.No) != QMessageBox.Yes:
                return
            self.settings["photon_demo"] = True
        history = self.settings.setdefault("history", [])
        history[:] = [query] + [item for item in history if item.casefold() != query.casefold()][:11]
        self._write_json(SETTINGS, self.settings)
        if point:
            self._search_done(search_places(query))
            return
        number = self.search_requests.begin()
        self._task(lambda: search_places(query),
                   lambda places: self.search_requests.deliver(number, self._search_done, places),
                   tr("正在搜索地点…"),
                   lambda detail: self.search_requests.deliver(number, self.status.setText, tr("搜索失败：{0}", detail)))

    def _search_done(self, places):
        self.places = places
        self.results.clear()
        for place in places:
            self.results.addItem(place["name"] + " · " + place["subtitle"][:70])
        if places:
            self.results.setCurrentRow(0)
        self.status.setText(tr("找到 {0} 个地点。", len(places)) if places else tr("没有找到匹配地点。"))

    def select_place(self, index):
        self.selected_place = self.places[index] if 0 <= index < len(self.places) else None
        self._update_action_state()
        self.draw_map(False)
        if self.selected_place:
            point = self.selected_place["point"]
            self._js("focus", point.latitude, point.longitude)

    def place_as_point(self):
        if self.selected_place:
            point = self.selected_place["point"]
            self.latitude.setText(str(point.latitude))
            self.longitude.setText(str(point.longitude))
            self.draw_map(False)

    def place_to_route(self):
        if self.selected_place and len(self.points) < 10_000 and not self.text_pending:
            self.points.append(self.selected_place["point"])
            self._sync_text()
            self.draw_map(True)

    def show_history(self):
        dialog = QDialog(self)
        dialog.setWindowTitle(tr("搜索历史"))
        layout = QVBoxLayout(dialog)
        listing = QListWidget()
        listing.addItems(self.settings.get("history", []))
        listing.itemActivated.connect(lambda item: (self.search_input.setText(item.text()), dialog.accept(), self.search()))
        layout.addWidget(listing)
        self._button(tr("清除历史"), lambda: (self.settings.update(history=[]), self._write_json(SETTINGS, self.settings), listing.clear()), layout)
        dialog.exec()

    def show_settings(self, expand_update=False):
        dialog = QDialog(self)
        dialog.setWindowTitle(tr("设置"))
        layout = QVBoxLayout(dialog)
        restore = QCheckBox(tr("启动时恢复上次路线"))
        restore.setChecked(self.settings.get("restore", True))
        auto = QCheckBox(tr("启动时自动刷新设备"))
        auto.setChecked(self.settings.get("auto_refresh", True))
        layout.addWidget(restore)
        layout.addWidget(auto)
        appearance = QComboBox()
        for title, key in ((tr("跟随系统"), "system"), (tr("浅色"), "light"), (tr("深色"), "dark")):
            appearance.addItem(title, key)
        appearance.setCurrentIndex(max(0, appearance.findData(self.settings.get("appearance", "system"))))
        appearance.currentIndexChanged.connect(lambda: self._set_appearance(appearance.currentData()))
        language = QComboBox()
        language.setAccessibleName(tr("语言"))
        for title, key in ((tr("跟随系统"), "system"), ("English", "en"), ("简体中文", "zh")):
            language.addItem(title, key)
        language.setCurrentIndex(max(0, language.findData(self.settings.get("language", "system"))))
        layout.addWidget(QLabel(tr("语言") + "  ·  " + tr("重启应用后生效")))
        layout.addWidget(language)
        layout.addWidget(QLabel(tr("外观")))
        layout.addWidget(appearance)
        self.update_settings = UpdateSettings(current_version(), lambda: self.check_for_updates(manual=True),
                                              self._ignore_update)
        layout.addWidget(self.update_settings)
        self._refresh_update_settings()
        if expand_update:
            self.update_settings.toggle.setChecked(True)
        self._button(tr("清除搜索历史"), lambda: self.settings.update(history=[]), layout)
        self._button(tr("清除路线记忆"), self._clear_draft, layout)
        self._button(tr("完成"), dialog.accept, layout)
        dialog.exec()
        self.update_settings = None
        self.settings.update(language=language.currentData(), restore=restore.isChecked(), auto_refresh=auto.isChecked())
        self._write_json(SETTINGS, self.settings)

    def _set_appearance(self, mode):
        self.settings["appearance"] = mode
        self._write_json(SETTINGS, self.settings)
        self._apply_style()

    def _show_update_details(self):
        self.update_banner.hide()
        self.show_settings(expand_update=True)

    def _refresh_update_settings(self):
        if self.update_settings:
            self.update_settings.render(self._update_result, self.settings.get("ignored_update_version", ""),
                                        self._update_check_running)

    def _ignore_update(self, result):
        if result and result.should_prompt(self.settings.get("ignored_update_version", "")):
            self.settings["ignored_update_version"] = result.latest
            self._write_json(SETTINGS, self.settings)
            self.update_banner.hide()
            self._refresh_update_settings()

    def check_for_updates(self, manual=False):
        if self._update_check_running:
            return
        self._update_check_running = True
        self._manual_update_check = manual
        self._refresh_update_settings()
        task = Task(check_update)
        task.signals.result.connect(self._update_checked)
        task.signals.error.connect(self._update_check_failed)
        self.pool.start(task)

    @Slot(object)
    def _update_checked(self, result: UpdateResult):
        manual = self._manual_update_check
        self._update_check_running = False
        if not result.error:
            if self._update_result and self._update_result.latest != result.latest:
                self.update_banner.hide()
            self._update_result = result
            if not manual and result.should_prompt(self.settings.get("ignored_update_version", "")):
                self.update_banner_text.setText(tr("AnyWay {0} 已发布", result.latest))
                self.update_banner.show()
        self._refresh_update_settings()
        if manual and (result.error or not result.available):
            message = tr("无法连接 GitHub：{0}", result.error) if result.error else tr("当前已是最新版本（{0}）。", result.current)
            QMessageBox.information(self, tr("检查更新"), message)

    def _update_check_failed(self, message):
        self._update_check_running = False
        self._refresh_update_settings()
        self.status.setText(tr("检查更新失败：{0}", message))

    def _clear_draft(self):
        self._cleared_draft_snapshot = self._draft_data() if self._route_scope is None else self._shared_draft
        DRAFT.unlink(missing_ok=True)

    def _draft_data(self):
        return {"name": self.name.text(), "latitude": self.latitude.text(),
                    "longitude": self.longitude.text(), "points": [asdict(p) for p in self.points],
                    "routeText": self.route_text.toPlainText(), "textPending": self.text_pending,
                    "speed": self.speed.value(), "jitter": self.jitter.value(),
                    "passes": self.passes.value(), "pathVariation": self.variation.value(),
                    "dynamicSpeed": self.dynamic.isChecked(), "dynamicMode": self.dynamic_mode.currentData(),
                    "dynamicPreset": PRESET_WIRE[self.preset.currentData()], "interval": self.interval.value(),
                    "lowMinutes": self.low_min.value(), "lowSeconds": self.low_sec.value(),
                    "recovery": self.recovery.value(), "editorMode": self.editor_tabs.currentIndex()}

    def _save_draft(self):
        try:
            data = self._draft_data() if self._route_scope is None else self._shared_draft
            if not data or data == self._cleared_draft_snapshot or data == getattr(self, "_invalid_saved_draft", None):
                return
            self._cleared_draft_snapshot = None
            self._write_json(DRAFT, data)
        except OSError:
            pass

    def _load_draft(self):
        if not self.settings.get("restore", True):
            return
        data = self._read_json(DRAFT, {})
        if data:
            self._load_editor_draft(data)

    def _load_editor_draft(self, data):
        try:
            preset = preset_from_wire(data["dynamicPreset"])
            if data["dynamicMode"] not in ("automatic", "custom"):
                raise ValueError(tr("动态速度方案无效。"))
        except (ValueError, KeyError, TypeError):
            self.status.setText(tr("无法识别草稿中的速度方案。原草稿已保留。"))
            self._invalid_saved_draft = self._draft_data()
            return
        try:
            self.name.setText(data["name"])
            self.latitude.setText(data["latitude"])
            self.longitude.setText(data["longitude"])
            self.points = [Coordinate(**point) for point in data["points"]][:10000]
            self._sync_text()
            if data.get("textPending"):
                self.route_text.setPlainText(data["routeText"][:1_000_000])
                self.text_pending = True
            self.speed.setValue(data["speed"])
            self.jitter.setValue(data["jitter"])
            self.passes.setValue(data["passes"])
            self.variation.setValue(data["pathVariation"])
            self.dynamic.setChecked(data["dynamicSpeed"])
            self.dynamic_mode.setCurrentIndex(max(0, self.dynamic_mode.findData(data["dynamicMode"])))
            self.preset.setCurrentIndex(self.preset.findData(preset))
            self.interval.setValue(data["interval"])
            self.low_min.setValue(data["lowMinutes"])
            self.low_sec.setValue(data["lowSeconds"])
            self.recovery.setValue(data["recovery"])
            self.editor_tabs.setCurrentIndex(data["editorMode"])
        except (KeyError, TypeError, ValueError):
            pass

    def closeEvent(self, event):
        if self.runners:
            self._stopping = True
            for runner in self.runners.values():
                runner.stop_event.set()
            self.status.setText(tr("正在停止路线并清除定位…"))
        # Finish in-flight set/clear operations before clearing active mock providers.
        if not self.pool.waitForDone(5000):
            event.ignore()
            QMessageBox.information(self, tr("请稍候"), tr("设备定位操作仍在进行，请稍后再关闭。"))
            return
        self._save_draft()
        for session in self.ios_sessions.values():
            session.close()
        self.android_bridge.close()
        self.harmony_bridge.close()
        event.accept()


def main():
    migrate_legacy_data()
    app = QApplication(sys.argv)
    app.setStyle("Fusion")
    locale = QLocale("zh_CN" if LANGUAGE == "zh" else "en_US")
    locale.setNumberOptions(QLocale.NumberOption.OmitGroupSeparator)
    QLocale.setDefault(locale)
    translator = QTranslator(app)
    if LANGUAGE == "zh" and translator.load("qtbase_zh_CN", QLibraryInfo.path(QLibraryInfo.TranslationsPath)):
        app.installTranslator(translator)
    resource_root = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[2]))
    app.setWindowIcon(QIcon(str(resource_root / "assets" / "app-icon.png")))
    window = MainWindow()
    window.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())

